import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

/// Reasons a record screen or scene should request another synchronization pass.
public enum RecordSyncWake: Sendable {
  case launch, reauthenticated, foreground, connectivityRestored, committed, sheetOpened, timer

  /// The device finished saving a new record and its original.
  case saved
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
        isActive: { [weak self] in await self?.syncSessionIsActive(ticket) == true }) : nil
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
    networkInterface: RecordSyncNetworkInterface? = nil
  ) {
    guard sessionObserver == nil, !stopped else { return }
    self.online = online
    self.foreground = foreground
    if localRecoveryComplete { recoveredLocal = true }
    if online, let networkInterface { setNetworkInterface(networkInterface) }
    sessionObserver = Task { [weak self, sessions, ticket] in
      let events = await sessions.updates()
      for await state in events {
        if Task.isCancelled { break }
        guard case .tabs = state.phase, state.account?.ticket == ticket else {
          await self?.stop()
          return
        }
      }
    }
    wake(.launch)
  }

  /// Applies one path report, using the interface before admitting work on a reconnect.
  public func updateNetwork(online: Bool, interface: RecordSyncNetworkInterface?) {
    if online, let interface { setNetworkInterface(interface) }
    if online != self.online { setOnline(online) }
  }

  /// Sets reachability when it changes and resumes work once the network is usable.
  public func setOnline(_ connected: Bool) {
    guard connected != online else { return }
    online = connected
    if connected { wake(.connectivityRestored) }
    if !online {
      pendingBackgroundSave = false
      releaseSaveHandoffs()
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
      pendingBackgroundSave = false
      uploadExecutionExpired = false
      wake(.foreground)
    }
    if !foreground {
      retentionProbe?.cancel()
      if let usage { Task { await usage.pauseUpload() } }
      timer?.cancel()
      timer = nil
    }
  }

  /// Coalesces wakeups and prioritizes the originals visible in a newly presented sheet.
  public func wake(_ reason: RecordSyncWake, preferredPhotos: Set<UUID> = []) {
    guard !stopped else { return }
    switch reason {
    case .saved:
      if online, !uploadExecutionExpired { pendingBackgroundSave = true }
    case .connectivityRestored, .reauthenticated:
      releaseWait = true
      photoWaits = photoWaits.filter { $0.value.serverDirected }
    default: break
    }
    preferred.formUnion(preferredPhotos)
    pendingWake = true
    retentionProbe?.cancel()
    launchPendingPass()
  }

  /// Holds the save assertion through the pass's assertion decision, without waiting for the pass.
  public func wakeAfterSave(using execution: RecordSyncExecution) {
    if online, !stopped, foreground || !uploadExecutionExpired,
      runner == nil || awaitingPassExecution
    {
      saveHandoffs.append(execution)
    } else {
      Task { @MainActor in execution.end() }
    }
    wake(.saved)
  }

  /// Returns save assertions after an admission decision, without affecting upload handoffs.
  private func releaseSaveHandoffs() {
    guard !saveHandoffs.isEmpty else { return }
    let handoffs = saveHandoffs
    saveHandoffs.removeAll()
    Task { @MainActor in
      for execution in handoffs { execution.end() }
    }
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
    if discardRemovedUploads(workIDs) { runner?.cancel() }
    wake(.committed)
  }

  /// Stops all session-scoped work and drops any UI-driven photo priorities.
  public func stop() {
    stopped = true
    releaseSaveHandoffs()
    discardUploads()
    retentionProbe?.cancel()
    if let usage { Task { await usage.stop() } }
    runner?.cancel()
    timer?.cancel()
    sessionObserver?.cancel()
    timer = nil
    sessionObserver = nil
    preferred = []
    photoWaits = [:]
    retentionWaits = [:]
    readWaitUntil = nil
    readWaitWindow = nil
    pendingWake = false
    pendingBackgroundSave = false
  }

  /// Starts only a single pass and leaves additional triggers pending until it returns.
  private func launchPendingPass() {
    guard runner == nil, pendingWake, online, !stopped else { return }
    guard foreground || hasUploadHandoff || (pendingBackgroundSave && !uploadExecutionExpired)
    else { return }
    pendingBackgroundSave = false
    timer?.cancel()
    timer = nil
    let id = UUID()
    runID = id
    awaitingPassExecution = true
    runner = Task { [weak self] in await self?.runScheduledPass(id) }
  }

  /// Grants execution time and installs a new wakeup after a complete or interrupted pass.
  private func runScheduledPass(_ id: UUID) async {
    let execution = await beginPassExecution { [weak self] in
      Task { await self?.expirePass(id) }
    }
    let granted = await execution?.isActive == true
    awaitingPassExecution = false
    releaseSaveHandoffs()
    let cannotRunInBackground = !foreground && (!granted || uploadExecutionExpired)
    if stopped || !online || Task.isCancelled || cannotRunInBackground {
      if cannotRunInBackground {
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
    if pendingWake {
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
    let photo = (Array(photoWaits.values) + Array(retentionWaits.values))
      .map(\.until).filter { $0 > nowMs }.min()
    let next = min(wakeAt ?? .max, read ?? .max, outgoing ?? .max, photo ?? .max, nowMs + 60_000)
    schedulePass(at: next)
  }

  /// Leaves interrupted transfer marks intact and prevents another start until a foreground event.
  func expirePass(_ id: UUID) {
    guard id == runID, !foreground else { return }
    releaseSaveHandoffs()
    pendingBackgroundSave = false
    uploadExecutionExpired = true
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
