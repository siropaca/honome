import Foundation
import HONOMEStore
import Observation

/// Owns the account's window contributions and any unwritten exposure interrupted by window closure.
@MainActor @Observable
final class RecordWindowFlows {
  private struct Window {
    let flow: RecordFlow
    var foreground = false
    var photos: Set<UUID> = []
  }

  private var windows: [ObjectIdentifier: Window] = [:]
  private var closing: [ObjectIdentifier: RecordFlow] = [:]
  @ObservationIgnored private var drains: [ObjectIdentifier: Task<Void, Never>] = [:]
  private var rescueOwners: [ObjectIdentifier: ObjectIdentifier] = [:]
  @ObservationIgnored private var holdingCaptures = false
  @ObservationIgnored private var preparing = false
  @ObservationIgnored private var recoveredStorage: RecordStorage?
  @ObservationIgnored private var recovery: Task<[RecordDraft], any Error>?
  @ObservationIgnored var didChange: (() -> Void)?

  var visiblePhotos: Set<UUID> {
    windows.values.reduce(into: []) { photos, window in
      if window.foreground { photos.formUnion(window.photos) }
    }
  }

  var hasForeground: Bool { windows.values.contains(where: \.foreground) }
  var hasFlows: Bool { !windows.isEmpty || !closing.isEmpty }
  var awaitsCaptureDecision: Bool {
    windows.values.contains { $0.flow.awaitsCaptureDecision }
      || rescueOwners.values.contains { closing[$0]?.awaitsCaptureDecision == true }
  }

  /// Registers a window before its finder can accept input.
  func attach(_ flow: RecordFlow) {
    windows[ObjectIdentifier(flow)] = Window(flow: flow)
    if holdingCaptures { flow.holdNewCaptures(true) }
    flow.captureDecisionFinished = { [weak self, weak flow] in
      if let flow, self?.closing[ObjectIdentifier(flow)] != nil, !flow.awaitsCaptureDecision {
        self?.drain(flow)
      }
      self?.didChange?()
    }
    didChange?()
  }

  /// Recover disk drafts once per account storage so two finders cannot resume the same draft.
  func recoverDrafts(in storage: RecordStorage) async throws -> [RecordDraft] {
    if recoveredStorage === storage {
      _ = try await recovery?.value
      return []
    }
    recoveredStorage = storage
    let task = Task { try await storage.recoverOnLaunch().drafts }
    recovery = task
    do {
      let drafts = try await task.value
      if recoveredStorage === storage { recovery = nil }
      return drafts
    } catch {
      if recoveredStorage === storage {
        recoveredStorage = nil
        recovery = nil
      }
      throw error
    }
  }

  /// Removes a window's contribution immediately and drains any camera that outlives it.
  func detach(_ flow: RecordFlow) {
    let id = ObjectIdentifier(flow)
    guard windows.removeValue(forKey: id) != nil else { return }
    let rescue = rescueOwners.removeValue(forKey: id).flatMap { closing[$0] }
    closing[id] = flow
    drain(flow)
    if let rescue { drain(rescue) }
    offerDetachedFailures()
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
    offerDetachedFailures()
    didChange?()
  }

  /// Supplies a closed window's retained exposure to a remaining window.
  func rescue(for flow: RecordFlow) -> RecordFlow? {
    rescueOwners[ObjectIdentifier(flow)].flatMap { closing[$0] }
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
      flow.holdNewCaptures(keepHolding || closing[ObjectIdentifier(flow)] != nil)
      flow.cancelReplacement()
    }
    for flow in failures where windows[ObjectIdentifier(flow)] != nil {
      await flow.resumeAfterReplacementFailure()
    }
    offerDetachedFailures()
    if !keepHolding {
      for window in Array(windows.values) where !window.flow.recoveryReady {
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
    recovery = nil
    recoveredStorage = nil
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
        rescueOwners = rescueOwners.filter { $0.value != id }
        if let recipient = windows.values.first {
          flow.handOffParkedDrafts(to: recipient.flow)
        } else if closing.isEmpty {
          recoveredStorage = nil
          recovery = nil
        }
        flow.releaseForAccountExit()
      }
      drains[id] = nil
      offerDetachedFailures()
      didChange?()
    }
  }

  /// Moves a retained failure's existing preview to an available foreground window.
  private func offerDetachedFailures() {
    guard !preparing else { return }
    let assigned = Set(rescueOwners.values)
    var available = windows.filter { id, window in
      window.foreground && rescueOwners[id] == nil && !window.flow.showingCamera
    }.map(\.key)
    for (id, flow) in closing where drains[id] == nil && !assigned.contains(id) {
      guard let window = available.popLast() else { return }
      if flow.showingCamera || flow.showRetainedProtectionFailure() {
        rescueOwners[window] = id
      }
    }
  }
}
