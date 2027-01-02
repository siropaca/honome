import Foundation
import HONOMEAccount
import HONOMEStore
import Observation

/// Owns the account's window contributions and any unwritten exposure interrupted by window closure.
@MainActor @Observable
final class RecordWindowFlows {
  struct Editing {
    let busy: () -> Bool
    let checkpoint: () async -> Void
    let park: () async -> Bool
    let parkForRescue: () async -> Bool
  }

  struct ForegroundRecovery: Equatable {
    let flow: ObjectIdentifier?
    let canRecover: Bool

    /// Restarts recovery when this active window gets its own camera back.
    init(flow: RecordFlow?, presenter: RecordFlow?, active: Bool) {
      self.flow = flow.map(ObjectIdentifier.init)
      canRecover = active && flow != nil && presenter === flow
    }
  }

  enum WriteClaim: Equatable { case acquired, editingElsewhere, unavailable }

  private struct Window {
    let flow: RecordFlow
    var foreground = false
    var photos: Set<UUID> = []
  }

  private var windows: [ObjectIdentifier: Window] = [:]
  private var editors: [ObjectIdentifier: Editing] = [:]
  private var cardOwners: [UUID: ObjectIdentifier] = [:]
  private var cardTransfers: Set<UUID> = []
  private var draftRecoveryOwner: ObjectIdentifier?
  private var writeOwner: ObjectIdentifier?
  @ObservationIgnored private var deferredWriteRevision: Int64?
  @ObservationIgnored private var deferredDrafts: [UUID: Int64] = [:]
  private var rescueParking: Set<ObjectIdentifier> = []
  private(set) var editRecoveryGeneration = 0
  @ObservationIgnored private var parkingEditors: Set<ObjectIdentifier> = []
  private var closing: [ObjectIdentifier: RecordFlow] = [:]
  @ObservationIgnored private var drains: [ObjectIdentifier: Task<Void, Never>] = [:]
  private var rescueOwners: [ObjectIdentifier: ObjectIdentifier] = [:]
  private var waitingForRescue: Set<ObjectIdentifier> = []
  private var holdingCaptures = false
  @ObservationIgnored private var preparing = false
  @ObservationIgnored private var recoveredStorage: RecordStorage?
  private struct RecoveryRead {
    let drafts: [RecordDraft]
    let damaged: [UUID]
  }

  @ObservationIgnored private var recovery: Task<RecoveryRead, any Error>?
  private var damagedPhotos: [UUID] = []
  private var deferredDamagedPhotos: Set<UUID> = []
  private var damagedPhotoOwner: ObjectIdentifier?
  private var acknowledgingDamage: UUID?
  @ObservationIgnored private var recoveryRequest: UUID?
  @ObservationIgnored private var unclaimedDrafts: [RecordDraft] = []
  @ObservationIgnored var didChange: (() -> Void)?

  var visiblePhotos: Set<UUID> {
    windows.values.reduce(into: []) { photos, window in
      if window.foreground { photos.formUnion(window.photos) }
    }
  }

  var hasForeground: Bool { windows.values.contains(where: \.foreground) }
  var hasFlows: Bool { !windows.isEmpty || !closing.isEmpty }
  #if INTERNAL && targetEnvironment(simulator)
    var fixtureRecorderCounts: (open: Int, closing: Int) { (windows.count, closing.count) }
  #endif
  var awaitsCaptureDecision: Bool {
    windows.contains { id, window in
      window.foreground
        && (cameraPresenter(for: window.flow)?.awaitsCaptureDecision == true
          || editors[id]?.busy() == true)
    }
  }

  /// Registers a window before its finder can accept input.
  func attach(_ flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    windows[id] = Window(flow: flow)
    if holdingCaptures { flow.holdNewCaptures(true) }
    flow.canOpenCamera = { [weak self] in self?.writeOwner != id }
    flow.captureDecisionFinished = { [weak self, weak flow] in
      if let flow { self?.captureDecisionFinished(in: flow) }
    }
    didChange?()
  }

  func attachEditing(_ editing: Editing, to flow: RecordFlow) {
    editors[ObjectIdentifier(flow)] = editing
  }

  func admitsEditing(in flow: RecordFlow) -> Bool {
    !holdingCaptures && windows[ObjectIdentifier(flow)]?.foreground == true
  }

  func canRestoreEditing(in flow: RecordFlow) -> Bool {
    let id = ObjectIdentifier(flow)
    return !holdingCaptures && windows[id]?.foreground == true && !rescueParking.contains(id)
      && rescueOwners[id] == nil && writeOwner == nil
      && (draftRecoveryOwner == nil || draftRecoveryOwner == id)
  }

  func claimDraftRecovery(in flow: RecordFlow) -> Bool {
    guard canRestoreEditing(in: flow) else { return false }
    draftRecoveryOwner = ObjectIdentifier(flow)
    return true
  }

  func releaseDraftRecovery(in flow: RecordFlow) {
    if draftRecoveryOwner == ObjectIdentifier(flow) { draftRecoveryOwner = nil }
  }

  /// Holds the account’s single writing slot through both the cover and its last write.
  func claimWrite(in flow: RecordFlow) -> WriteClaim {
    let id = ObjectIdentifier(flow)
    guard admitsEditing(in: flow), rescueOwners[id] == nil,
      cameraPresenter(for: flow)?.blocksWriting != true
    else { return .unavailable }
    guard writeOwner == nil else { return .editingElsewhere }
    writeOwner = id
    return .acquired
  }

  func canRestoreWrite(revision: Int64, in flow: RecordFlow) -> Bool {
    deferredWriteRevision != revision && canRestoreEditing(in: flow)
  }

  func deferWriteRecovery(revision: Int64) {
    deferredWriteRevision = revision
  }

  func releaseWrite(in flow: RecordFlow) {
    guard writeOwner == ObjectIdentifier(flow) else { return }
    writeOwner = nil
    retryDraftRecovery()
    didChange?()
  }

  func defersDraft(_ item: UUID, revision: Int64) -> Bool {
    deferredDrafts[item] == revision
  }

  func retryDraftRecovery() { editRecoveryGeneration += 1 }

  func deferDraft(_ item: UUID, revision: Int64?) {
    deferredDrafts[item] = revision
  }

  func cardOwns(_ item: UUID) -> Bool {
    cardOwners[item] != nil || cardTransfers.contains(item)
  }

  /// Transfers ownership only after the previous window has made its live input durable.
  func claimCard(_ item: UUID, for flow: RecordFlow, handOff: Bool) async -> Bool {
    let id = ObjectIdentifier(flow)
    guard admitsEditing(in: flow), !cardTransfers.contains(item) else { return false }
    if let other = cardOwners[item], other != id {
      guard handOff else { return false }
      cardTransfers.insert(item)
      defer { cardTransfers.remove(item) }
      guard await parkEditor(other), admitsEditing(in: flow), cardOwners[item] == nil else {
        return false
      }
    }
    cardOwners[item] = id
    return true
  }

  func releaseCard(_ item: UUID, from flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    if cardOwners[item] == id { cardOwners[item] = nil }
  }

  func prepareEditing() async -> Bool {
    var ready = true
    for id in Array(editors.keys) {
      if await !parkEditor(id) { ready = false }
    }
    return ready
  }

  func retryDetachedEdits() async {
    for id in Array(editors.keys) where windows[id] == nil {
      guard await parkEditor(id) else { continue }
      if let flow = closing[id], drains[id] == nil { drain(flow) }
    }
  }

  private enum EditorAction { case checkpoint, park, rescue }

  private func parkEditor(_ id: ObjectIdentifier, action: EditorAction = .park) async -> Bool {
    while parkingEditors.contains(id), !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(16))
    }
    guard !Task.isCancelled else { return false }
    guard let editor = editors[id], editor.busy() else { return true }
    parkingEditors.insert(id)
    defer { parkingEditors.remove(id) }
    switch action {
    case .checkpoint:
      await editor.checkpoint()
      return true
    case .park: return await editor.park()
    case .rescue: return await editor.parkForRescue()
    }
  }

  /// Scans once and leaves the result unclaimed until a foreground recorder accepts it.
  func recoverDrafts(in storage: RecordStorage, for band: RecordBandModel) async throws
    -> [RecordDraft]
  {
    if recoveredStorage !== storage {
      recoveredStorage = storage
      unclaimedDrafts = []
      damagedPhotos = []
      deferredDamagedPhotos.removeAll()
      damagedPhotoOwner = nil
      acknowledgingDamage = nil
      recoveryRequest = UUID()
      recovery = Task {
        let scanned = try await storage.recoverDraftsForPresentation()
        let damaged =
          (try? await storage.unnotifiedDamagedDraftPhotos(scanned.damagedPhotoIDs)) ?? []
        return RecoveryRead(drafts: scanned.drafts, damaged: damaged)
      }
    }
    if let recovery, let request = recoveryRequest {
      do {
        let recovered = try await recovery.value
        guard recoveredStorage === storage else { throw CancellationError() }
        if recoveryRequest == request {
          self.recovery = nil
          recoveryRequest = nil
          unclaimedDrafts = recovered.drafts
          damagedPhotos = recovered.damaged
        }
      } catch {
        if recoveryRequest == request {
          recoveredStorage = nil
          self.recovery = nil
          recoveryRequest = nil
        }
        throw error
      }
    }
    guard
      windows.values.contains(where: { $0.foreground && $0.flow.active && $0.flow.band === band })
    else { throw CancellationError() }
    let drafts = unclaimedDrafts
    unclaimedDrafts = []
    return drafts
  }

  var nextDamagedPhoto: UUID? {
    damagedPhotos.first { !deferredDamagedPhotos.contains($0) }
  }

  var canClaimDamagedPhoto: Bool {
    damagedPhotoOwner == nil && acknowledgingDamage == nil && nextDamagedPhoto != nil
  }

  func claimDamagedPhoto(for flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    guard canClaimDamagedPhoto,
      windows[id]?.foreground == true, flow.active
    else { return }
    damagedPhotoOwner = id
  }

  func damagedPhoto(for flow: RecordFlow) -> UUID? {
    damagedPhotoOwner == ObjectIdentifier(flow) ? nextDamagedPhoto : nil
  }

  func releaseDamagedPhoto(for flow: RecordFlow) {
    if damagedPhotoOwner == ObjectIdentifier(flow) { damagedPhotoOwner = nil }
  }

  func acknowledgeDamagedPhoto(_ photo: UUID, for flow: RecordFlow) async {
    guard damagedPhoto(for: flow) == photo, acknowledgingDamage == nil else { return }
    acknowledgingDamage = photo
    let storage = flow.band.storage
    defer {
      if recoveredStorage === storage, acknowledgingDamage == photo {
        acknowledgingDamage = nil
        releaseDamagedPhoto(for: flow)
      }
    }
    do {
      _ = try await storage.acknowledgeDamagedDraftPhoto(photo, atMs: RecordClock.milliseconds())
      guard recoveredStorage === storage else { return }
      damagedPhotos.removeAll { $0 == photo }
    } catch {
      if recoveredStorage === storage { deferredDamagedPhotos.insert(photo) }
    }
  }

  /// Removes a window's contribution immediately and drains any camera that outlives it.
  func detach(_ flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    guard windows.removeValue(forKey: id) != nil else { return }
    releaseDamagedPhoto(for: flow)
    unhostRescue(in: id)
    releaseDraftRecovery(in: flow)
    closing[id] = flow
    if !rescueOwners.values.contains(id) { drain(flow) }
    offerFailures()
    didChange?()
  }

  /// Publishes a window's current contribution while it is still registered.
  func update(_ flow: RecordFlow, foreground: Bool, photos: Set<UUID>) {
    let id = ObjectIdentifier(flow)
    guard var window = windows[id],
      window.foreground != foreground || window.photos != photos
    else { return }
    let enteredForeground = !window.foreground && foreground
    let becameInactive = window.foreground && !foreground
    window.foreground = foreground
    window.photos = photos
    windows[id] = window
    if enteredForeground {
      deferredDamagedPhotos.removeAll()
      deferredWriteRevision = nil
    }
    if becameInactive {
      releaseDamagedPhoto(for: flow)
      releaseDraftRecovery(in: flow)
      unhostRescue(in: id)
      if editors[id]?.busy() == true {
        let execution = RecordSyncExecution(onExpiration: {})
        Task {
          defer { execution.end() }
          _ = await parkEditor(id, action: .checkpoint)
          offerFailures()
          didChange?()
        }
      }
    }
    offerFailures()
    didChange?()
  }

  /// Supplies another window's retained exposure to the window displaying the failure.
  func rescue(for flow: RecordFlow) -> RecordFlow? {
    rescueOwners[ObjectIdentifier(flow)].flatMap { recorder($0) }
  }

  /// Prevents an exposure borrowed by a foreground window from appearing in two covers.
  func cameraPresenter(for flow: RecordFlow) -> RecordFlow? {
    if let rescue = rescue(for: flow) { return rescue }
    return rescueOwners.values.contains(ObjectIdentifier(flow)) ? nil : flow
  }

  /// Prevents new exposures everywhere while leaving existing previews available for a decision.
  func pauseNewCaptures() {
    holdingCaptures = true
    for flow in allFlows { flow.holdNewCaptures(true) }
  }

  /// Waits for all accepted work. Each unwritten original is retried at most once on logout.
  func prepare(retryUnwritten: Bool) async -> [RecordFlow] {
    pauseNewCaptures()
    preparing = true
    defer { preparing = false }
    for task in Array(drains.values) { await task.value }
    var failures: [RecordFlow] = []
    for flow in allFlows {
      if await !flow.prepareForReplacement(retryUnwritten: retryUnwritten) {
        failures.append(flow)
      }
    }
    return failures
  }

  /// Gives the current account its finders back and displays each remaining failure.
  func resume(failures: [RecordFlow] = [], keepHolding: Bool = false) async {
    holdingCaptures = keepHolding
    for flow in allFlows {
      let id = ObjectIdentifier(flow)
      flow.holdNewCaptures(keepHolding || closing[id] != nil)
      // A closed window still needs its replacement barrier until accepted writes finish.
      if drains[id] == nil { flow.cancelReplacement() }
    }
    waitingForRescue.formUnion(failures.map(ObjectIdentifier.init))
    offerFailures()
    if !keepHolding {
      for window in Array(windows.values)
      where window.flow.active && !window.flow.recoveryReady
        && cameraPresenter(for: window.flow) === window.flow
      {
        await window.flow.recover()
      }
    }
  }

  /// Releases the previous account after every accepted exposure has been made durable.
  func release() {
    let flows = allFlows
    windows.removeAll()
    damagedPhotos = []
    deferredDamagedPhotos.removeAll()
    damagedPhotoOwner = nil
    acknowledgingDamage = nil
    closing.removeAll()
    rescueOwners.removeAll()
    waitingForRescue.removeAll()
    editors.removeAll()
    cardOwners.removeAll()
    cardTransfers.removeAll()
    rescueParking.removeAll()
    draftRecoveryOwner = nil
    writeOwner = nil
    deferredWriteRevision = nil
    deferredDrafts.removeAll()
    recovery = nil
    recoveryRequest = nil
    recoveredStorage = nil
    unclaimedDrafts = []
    holdingCaptures = false
    for flow in flows { flow.releaseForAccountExit() }
    didChange?()
  }

  private var allFlows: [RecordFlow] { windows.values.map(\.flow) + Array(closing.values) }

  /// Keeps only a genuine unwritten failure after a window disappears.
  private func drain(_ flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    guard drains[id] == nil else { return }
    flow.holdNewCaptures(true)
    let hadEdit = editors[id]?.busy() == true
    drains[id] = Task { [weak self] in
      flow.showingCamera = false
      flow.cameraDismissed()
      let editingReady = await self?.parkEditor(id) == true
      let ready = await flow.prepareForReplacement()
      guard let self else { return }
      if ready {
        if editingReady {
          closing[id] = nil
          editors[id] = nil
          cardOwners = cardOwners.filter { $0.value != id }
          if hadEdit { editRecoveryGeneration += 1 }
        }
        waitingForRescue.remove(id)
        rescueOwners = rescueOwners.filter { $0.value != id }
        if let recipient = windows.values.first {
          flow.handOffParkedDrafts(to: recipient.flow)
        } else if closing.isEmpty {
          recoveredStorage = nil
          recovery = nil
          recoveryRequest = nil
          unclaimedDrafts = []
        }
        if editingReady { flow.releaseForAccountExit() }
      } else {
        waitingForRescue.insert(id)
      }
      drains[id] = nil
      offerFailures()
      didChange?()
    }
  }

  /// Finds the recorder whether its original window is still open or draining.
  private func recorder(_ id: ObjectIdentifier) -> RecordFlow? {
    windows[id]?.flow ?? closing[id]
  }

  /// Ends or relocates a rescue whose host is no longer foreground.
  private func unhostRescue(in host: ObjectIdentifier) {
    guard let id = rescueOwners.removeValue(forKey: host), let flow = recorder(id) else { return }
    flow.holdNewCaptures(holdingCaptures || closing[id] != nil)
    if flow.hasProtectionFailure {
      waitingForRescue.insert(id)
    } else if closing[id] != nil {
      drain(flow)
    }
  }

  /// Dismisses the borrowed cover after saving or discarding the photo.
  private func captureDecisionFinished(in flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    if !flow.awaitsCaptureDecision {
      if let host = rescueOwners.first(where: { $0.value == id })?.key {
        if flow.showingCamera {
          flow.showingCamera = false
        } else if flow.camera == nil {
          unhostRescue(in: host)
        }
      }
      if closing[id] != nil, !flow.showingCamera { drain(flow) }
    }
    offerFailures()
    didChange?()
  }

  /// Presents failures locally when possible, otherwise loans the existing preview to a front window.
  private func offerFailures() {
    guard !preparing else { return }
    for id in Array(waitingForRescue) where drains[id] == nil {
      guard let flow = recorder(id), flow.hasProtectionFailure else {
        waitingForRescue.remove(id)
        continue
      }
      if rescueOwners.values.contains(id) {
        waitingForRescue.remove(id)
      } else if windows[id]?.foreground == true, rescueOwners[id] == nil,
        editors[id]?.busy() != true
      {
        if flow.showingCamera || flow.showRetainedProtectionFailure() {
          waitingForRescue.remove(id)
        }
      } else if let host = windows.first(where: { key, window in
        window.foreground && rescueOwners[key] == nil && !rescueOwners.values.contains(key)
          && !window.flow.awaitsCaptureDecision && editors[key]?.busy() != true
      }) {
        if host.value.flow.camera != nil {
          host.value.flow.showingCamera = false
          continue
        }
        if flow.showingCamera || flow.showRetainedProtectionFailure() {
          flow.holdNewCaptures(true)
          rescueOwners[host.key] = id
          waitingForRescue.remove(id)
        }
      } else if let host = windows.first(where: { key, window in
        window.foreground && rescueOwners[key] == nil && !rescueOwners.values.contains(key)
          && !window.flow.awaitsCaptureDecision && editors[key]?.busy() == true
          && !rescueParking.contains(key)
      }) {
        let key = host.key
        rescueParking.insert(key)
        Task {
          let parked = await parkEditor(key, action: .rescue)
          if parked, let host = windows[key], host.foreground, recorder(id) === flow,
            flow.hasProtectionFailure, waitingForRescue.contains(id), rescueOwners[key] == nil
          {
            if flow.showingCamera || flow.showRetainedProtectionFailure() {
              flow.holdNewCaptures(true)
              rescueOwners[key] = id
              waitingForRescue.remove(id)
            }
          }
          rescueParking.remove(key)
          didChange?()
        }
      }
    }
  }
}
