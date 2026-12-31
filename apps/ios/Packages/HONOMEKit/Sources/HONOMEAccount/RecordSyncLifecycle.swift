import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

/// Reasons a record screen or scene should request another synchronization pass.
public enum RecordSyncWake: Sendable {
  case launch, reauthenticated, foreground, connectivityRestored, committed, sheetOpened, timer

  /// The device finished saving a new record and its original.
  case saved
  case manual
}

extension SessionManager {
  /// Supplies the storage and synchronization ports for this signed-in generation.
  public func recordSync(
    version: String, expected: SessionTicket? = nil, collectDevelopmentUsage: Bool = false,
    originalBudget: Int64? = nil
  ) -> (storage: RecordStorage, worker: RecordSync)? {
    guard let ticket = sessionTicket, syncSessionIsActive(ticket),
      let storage = recordStorage(version: version, expected: expected), let remote = recordRemote
    else { return nil }
    let usage =
      collectDevelopmentUsage
      ? UsageRecorder(
        storage: storage, ticket: ticket, clock: clock, build: build,
        send: { [weak self] request in
          guard let self else { throw AccountOperationError.stale }
          return try await self.sendUsage(request, ticket: ticket)
        },
        isActive: { [weak self] in await self?.usageIsActive(ticket) == true }) : nil
    return (
      storage,
      RecordSync(
        storage: storage, ticket: ticket, sessions: self, remote: remote, clock: clock,
        usage: usage,
        originalBudget: originalBudget
      )
    )
  }

  /// Rejects traffic after sign-out, reauthentication or an old-build verdict.
  func syncSessionIsActive(_ ticket: SessionTicket) -> Bool {
    guard sessionTicket == ticket, case .tabs = state.phase else { return false }
    return true
  }
}

extension RecordSync {
  /// Starts the single session observer and requests the first foreground pass.
  public func start(
    online: Bool, foreground: Bool = true, localRecoveryComplete: Bool = false,
    networkInterface: RecordSyncNetworkInterface? = nil, path: RecordSyncNetworkPath? = nil
  ) {
    guard sessionObserver == nil, !stopped else { return }
    setActivityPath(
      path ?? (online ? (networkInterface == nil ? .unreported : .available) : .offline))
    self.online = online || path == .requiresConnection
    self.foreground = foreground
    if localRecoveryComplete { recoveredLocal = true }
    if online, let networkInterface { setNetworkInterface(networkInterface) }
    sessionObserver = Task { [weak self, sessions, ticket, usage] in
      var previousConsent = UsageConsent.unknown
      let events = await sessions.updates()
      for await state in events {
        if Task.isCancelled { break }
        guard case .tabs = state.phase, state.account?.ticket == ticket else {
          await self?.stop()
          return
        }
        if let usage, previousConsent != state.usageConsent {
          previousConsent = state.usageConsent
          await usage.setConsent(state.usageConsent)
          if !Task.isCancelled, state.usageConsent.permitsCollection,
            await sessions.claimUsageOpening(ticket)
          {
            await usage.appOpen()
          }
        }
      }
    }
    wake(.launch)
  }

  /// Applies one path report, using the interface before admitting work on a reconnect.
  public func updateNetwork(
    online: Bool, interface: RecordSyncNetworkInterface?, path: RecordSyncNetworkPath? = nil
  ) {
    if online, let interface { setNetworkInterface(interface) }
    setActivityPath(path ?? (online ? .available : .offline))
    applyConnectivity(online || path == .requiresConnection)
  }

  /// Sets reachability when only a binary path report is available.
  public func setOnline(_ connected: Bool) {
    setActivityPath(connected ? .available : .offline)
    applyConnectivity(connected)
  }

  private func applyConnectivity(_ connected: Bool) {
    guard connected != online else { return }
    online = connected
    if connected {
      wake(.connectivityRestored)
      if foreground { startQuestionExchange() }
    }
    if !online {
      pendingBackgroundSave = false
      cancelQuestionExchange()
      interruptRunningUploads()
      retentionProbe?.cancel()
      if let usage { Task { await usage.pauseUpload() } }
      timer?.cancel()
      timer = nil
    }
  }

  /// Seeds the current interface on the first report; duplicate reports do nothing.
  public func setNetworkInterface(_ interface: RecordSyncNetworkInterface) {
    guard interface != networkInterface else { return }
    let hadInterface = networkInterface != nil
    networkInterface = interface
    if hadInterface {
      uploadLimit = 2
      interruptPuts()
    }
  }

  /// Pauses idle work while the OS can still grant time to finish sending records.
  public func setForeground(_ active: Bool) {
    let resumed = active && (!foreground || uploadExecutionExpired)
    foreground = active
    if resumed {
      if questionContextBeforeResume {
        questionContextBeforeResume = false
        releaseQuestionRetry()
      } else {
        advanceQuestionForeground()
      }
      Task { await storage.requestPreviewBackfill() }
      pendingBackgroundSave = false
      uploadExecutionExpired = false
      wake(.foreground)
      if online { startQuestionExchange() }
    }
    if !foreground {
      questionContextBeforeResume = false
      cancelQuestionExchange()
      retentionProbe?.cancel()
      if let usage { Task { await usage.pauseUpload() } }
      timer?.cancel()
      timer = nil
    }
  }

  /// Coalesces wakeups and prioritizes the originals visible in a newly presented sheet.
  public func wake(_ reason: RecordSyncWake, preferredPhotos: Set<UUID> = []) {
    if case .manual = reason {
      Task { _ = await retryNow() }
      return
    }
    recordWake(reason, preferredPhotos: preferredPhotos)
    launchPendingPass()
  }

  /// Holds the save assertion only when this request launches a pass.
  public func wakeAfterSave(using execution: RecordSyncExecution) async {
    recordWake(.saved, preferredPhotos: [])
    if !launchPendingPass(saving: execution) { await execution.end() }
  }

  /// Preserves the work requested by a wake even when a pass cannot start immediately.
  func recordWake(_ reason: RecordSyncWake, preferredPhotos: Set<UUID>) {
    guard !stopped else { return }
    switch reason {
    case .saved:
      if online, !uploadExecutionExpired { pendingBackgroundSave = true }
    case .connectivityRestored, .reauthenticated, .manual:
      releaseWait = true
      if reason == .connectivityRestored || reason == .reauthenticated { releaseQuestionRetry() }
      photoWaits = photoWaits.filter { $0.value.serverDirected }
      previewWaits = previewWaits.filter { $0.value.serverDirected }
    default: break
    }
    preferred.formUnion(preferredPhotos)
    pendingWake = true
    retentionProbe?.cancel()
  }

  /// Updates the durable-worker view of visible originals and wakes demand-only downloads.
  public func setVisiblePhotos(_ photos: Set<UUID>) async {
    guard !stopped, visiblePhotos != photos else { return }
    visiblePhotos = photos
    try? await storage.setVisibleOriginals(photos)
    if !photos.isEmpty { wake(.sheetOpened) }
  }

  /// Cancels in-flight network work after removal has invalidated any of its photo leases.
  public func cancelTransfers(_ workIDs: [UUID]) {
    guard !workIDs.isEmpty else { return }
    cancelQuestionExchange()
    if discardRemovedUploads(workIDs) { runner?.cancel() }
    wake(.committed)
  }

  /// Closes a feeling round before waking the sender for its final answer.
  public func finishUnderPhotoFeeling(
    _ round: RecordUnderPhotoFeelingRound, usage: RecordEditUsageConsent? = nil
  ) async {
    await storage.finishUnderPhotoFeeling(round, usage: usage)
    wake(.committed)
  }

  /// Closes the active round when the screen no longer has its round handle.
  public func finishUnderPhotoFeeling(
    itemID: UUID, usage: RecordEditUsageConsent? = nil
  ) async {
    await storage.finishUnderPhotoFeeling(itemID: itemID, usage: usage)
    wake(.committed)
  }

  /// Stops all session-scoped work and drops any UI-driven photo priorities.
  public func stop() {
    stopped = true
    discardUploads()
    retentionProbe?.cancel()
    if let usage { Task { await usage.stop() } }
    Task { await storage.stopPreviewWork() }
    runner?.cancel()
    cancelQuestionExchange()
    timer?.cancel()
    sessionObserver?.cancel()
    timer = nil
    sessionObserver = nil
    preferred = []
    photoWaits = [:]
    previewWaits = [:]
    previewRateWait = nil
    originalRateWait = nil
    photoPriorities.removeAll()
    photoWindowOrder.removeAll()
    retentionWaits = [:]
    readWaitUntil = nil
    readWaitWindow = nil
    pendingWake = false
    previewContinuationNeeded = false
    pendingBackgroundSave = false
    resetActivityEvidence()
  }

  /// Admits a single pass and gives it the save assertion only if it starts here.
  @discardableResult
  func launchPendingPass(saving: RecordSyncExecution? = nil) -> Bool {
    guard runner == nil, !running, online, !stopped, pendingWake || previewContinuationNeeded
    else { return false }
    guard foreground || hasUploadHandoff || (pendingBackgroundSave && !uploadExecutionExpired)
    else { return false }
    pendingBackgroundSave = false
    timer?.cancel()
    timer = nil
    let id = UUID()
    runID = id
    runner = Task { [weak self] in
      if let self {
        await self.runScheduledPass(id, saving: saving)
      } else {
        await saving?.end()
      }
    }
    return true
  }

  /// Decides on the pass's execution assertion before doing recovery, retry or network work.
  private func runScheduledPass(_ id: UUID, saving: RecordSyncExecution?) async {
    defer {
      completedPasses &+= 1
      signalActivityChange()
    }
    let mayStart = !stopped && online && !Task.isCancelled
    let execution =
      mayStart
      ? await beginPassExecution { [weak self] in Task { await self?.expirePass(id) } }
      : nil
    let granted = await execution?.isActive == true
    await saving?.end()
    let cannotRunInBackground = !foreground && (!granted || uploadExecutionExpired)
    if !mayStart || stopped || !online || Task.isCancelled || cannotRunInBackground {
      if mayStart, !stopped, online, cannotRunInBackground {
        pendingBackgroundSave = false
        uploadExecutionExpired = true
      }
      await execution?.end()
      runner = nil
      runID = nil
      launchPendingPass()
      return
    }
    passHasExecution = granted
    pendingWake = false
    previewContinuationNeeded = false
    pendingBackgroundSave = false
    let photos = preferred
    preferred = []
    let release = releaseWait
    releaseWait = false
    if granted { await endUploadHandoffs() }
    var wakeAt: Int64?
    await usage?.pauseUpload()
    do {
      try Task.checkCancellation()
      if !recoveredLocal {
        _ = try await storage.recoverOnLaunch()
        recoveredLocal = true
      }
      try await storage.adjustSyncRetry(atMs: nowMs, release: release)
      try await synchronize(preferredPhotos: photos)
      readFailures = .init()
    } catch is CancellationError {
      // SQLite state and original bytes are available for the next pass.
    } catch {
      if let storeError = error as? RecordStoreError,
        [.databaseQuarantined, .wrongSession].contains(storeError)
      {
        stop()
      } else if await !sessions.syncSessionIsActive(ticket) {
        stop()
      } else if let failure = error as? HTTPFailure, failure.problem?.code == .ownerMismatch {
        stop()
      } else {
        let attempt = readFailures.advance(error)
        let delay = RecordSyncRetry.schedule(
          attempt: attempt, error: error, now: clock.now(),
          jitter: Double.random(in: -0.2...0.2))
        wakeAt = syncDeadline(after: delay.seconds)
      }
    }
    passHasExecution = false
    await execution?.end()
    guard runID == id else { return }
    runner = nil
    runID = nil
    guard !stopped, online else { return }
    if pendingWake || previewContinuationNeeded {
      launchPendingPass()
      return
    }
    guard foreground else { return }
    let outgoing = try? await storage.nextSyncRetry(after: nowMs)
    if uploads.isEmpty, wakeAt == nil, (outgoing ?? .max) > nowMs,
      runner == nil, !pendingWake, foreground, online
    {
      await usage?.scheduleIdleUpload()
    }
    let read = readWaitUntil.flatMap { $0 > nowMs ? $0 : nil }
    let questions = questionRetryDeadline()
    let transferWaits = [previewRateWait, originalRateWait].compactMap { $0 }
    let photo =
      (Array(photoWaits.values) + Array(retentionWaits.values)
      + Array(previewWaits.values) + transferWaits)
      .map(\.until).filter { $0 > nowMs }.min()
    let next = min(
      wakeAt ?? .max, read ?? .max, questions ?? .max, outgoing ?? .max, photo ?? .max,
      nowMs + 60_000)
    schedulePass(at: next)
  }

  /// Leaves interrupted transfer marks intact and prevents another start until a foreground event.
  func expirePass(_ id: UUID) {
    guard id == runID, !foreground else { return }
    pendingBackgroundSave = false
    uploadExecutionExpired = true
    cancelQuestionExchange()
    runner?.cancel()
  }

  /// Wakes for an earlier retry or the foreground poll, whichever is first.
  private func schedulePass(at time: Int64) {
    guard runner == nil, timer == nil, !stopped, foreground, online else { return }
    let delay = max(1, time - nowMs)
    timer = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(delay))
        await self?.timerFired()
      } catch {}
    }
  }

  /// Disarms this timer before requesting the next pass.
  private func timerFired() {
    timer = nil
    wake(.timer)
  }

  /// Avoids overflow when converting an otherwise valid server delay to a durable deadline.
  func syncDeadline(after seconds: Double) -> Int64 {
    nowMs + syncInterval(seconds)
  }

  /// Bounds a duration in milliseconds before adding it to the current wall clock.
  func syncInterval(_ seconds: Double) -> Int64 {
    Int64(min(Double(Int64.max / 2), (seconds * 1000).rounded(.up)))
  }
}
