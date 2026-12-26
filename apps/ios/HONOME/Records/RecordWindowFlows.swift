import Foundation
import HONOMEStore
import Observation

/// Owns the account's window contributions and any unwritten exposure interrupted by window closure.
@MainActor @Observable
final class RecordWindowFlows {
  struct ForegroundRecovery: Equatable {
    let flow: ObjectIdentifier?
    let canRecover: Bool

    /// Restarts recovery when this active window gets its own camera back.
    init(flow: RecordFlow?, presenter: RecordFlow?, active: Bool) {
      self.flow = flow.map(ObjectIdentifier.init)
      canRecover = active && flow != nil && presenter === flow
    }
  }

  private struct Window {
    let flow: RecordFlow
    var foreground = false
    var photos: Set<UUID> = []
  }

  private var windows: [ObjectIdentifier: Window] = [:]
  private var closing: [ObjectIdentifier: RecordFlow] = [:]
  @ObservationIgnored private var drains: [ObjectIdentifier: Task<Void, Never>] = [:]
  private var rescueOwners: [ObjectIdentifier: ObjectIdentifier] = [:]
  private var waitingForRescue: Set<ObjectIdentifier> = []
  @ObservationIgnored private var holdingCaptures = false
  @ObservationIgnored private var preparing = false
  @ObservationIgnored private var recoveredStorage: RecordStorage?
  @ObservationIgnored private var recovery: Task<[RecordDraft], any Error>?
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
    windows.values.contains {
      $0.foreground && cameraPresenter(for: $0.flow)?.awaitsCaptureDecision == true
    }
  }

  /// Registers a window before its finder can accept input.
  func attach(_ flow: RecordFlow) {
    windows[ObjectIdentifier(flow)] = Window(flow: flow)
    if holdingCaptures { flow.holdNewCaptures(true) }
    flow.captureDecisionFinished = { [weak self, weak flow] in
      if let flow { self?.captureDecisionFinished(in: flow) }
    }
    didChange?()
  }

  /// Scans once and leaves the result unclaimed until a foreground recorder accepts it.
  func recoverDrafts(in storage: RecordStorage, for band: RecordBandModel) async throws
    -> [RecordDraft]
  {
    if recoveredStorage !== storage {
      recoveredStorage = storage
      unclaimedDrafts = []
      recoveryRequest = UUID()
      recovery = Task { try await storage.recoverOnLaunch().drafts }
    }
    if let recovery, let request = recoveryRequest {
      do {
        let drafts = try await recovery.value
        guard recoveredStorage === storage else { throw CancellationError() }
        if recoveryRequest == request {
          self.recovery = nil
          recoveryRequest = nil
          unclaimedDrafts = drafts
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

  /// Removes a window's contribution immediately and drains any camera that outlives it.
  func detach(_ flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    guard windows.removeValue(forKey: id) != nil else { return }
    unhostRescue(in: id)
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
    window.foreground = foreground
    window.photos = photos
    windows[id] = window
    if !foreground { unhostRescue(in: id) }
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
    closing.removeAll()
    rescueOwners.removeAll()
    waitingForRescue.removeAll()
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
    drains[id] = Task { [weak self] in
      flow.showingCamera = false
      flow.cameraDismissed()
      let ready = await flow.prepareForReplacement()
      guard let self else { return }
      if ready {
        closing[id] = nil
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
        flow.releaseForAccountExit()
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

  /// Dismisses the borrowed cover after save or retake and leaves the owning window usable.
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
      } else if windows[id]?.foreground == true, rescueOwners[id] == nil {
        if flow.showingCamera || flow.showRetainedProtectionFailure() {
          waitingForRescue.remove(id)
        }
      } else if let host = windows.first(where: { key, window in
        window.foreground && rescueOwners[key] == nil && !rescueOwners.values.contains(key)
          && !window.flow.awaitsCaptureDecision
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
      }
    }
  }
}
