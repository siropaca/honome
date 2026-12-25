import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

/// Runs record synchronization for exactly one authenticated account and generation.
public actor RecordSync {
  let storage: RecordStorage
  public nonisolated let usage: UsageRecorder?
  let ticket: SessionTicket
  let sessions: SessionManager
  let remote: any RecordWriteAPI
  let clock: any AccountClock
  var running = false
  private var clearedAbandonedPhotoWork = false
  var stopped = false
  var online = false
  var foreground = false
  var pendingWake = false
  var releaseWait = false
  var readFailures = SyncFailureCounts()
  var preferred: Set<UUID> = []
  var runner: Task<Void, Never>?
  var runID: UUID?
  var sessionObserver: Task<Void, Never>?
  var timer: Task<Void, Never>?
  var recoveredLocal = false
  var readWaitUntil: Int64?
  var readWaitWindow: Int64?
  let downloadCapacity: @Sendable () async throws -> Int64?
  var photoWaits: [String: PhotoWait] = [:]
  var retentionWaits: [String: PhotoWait] = [:]
  var retentionProbe: Task<Bool, any Error>?
  var activeUploads: [UUID: ActiveUpload] = [:]
  var protectedUpload: ProtectedUpload?
  var protectedSaves: Set<String> = []
  var priorityDeferredSaves: Set<String> = []
  var urgentUploadWork = false
  var uploadYieldTimer: Task<Void, Never>?
  var uploadYieldInterval: Duration = .seconds(30)
  var retentionBudget: Int64 = 1 << 30
  var retentionReserve: Int64 = 512 << 20

  struct PhotoWait: Sendable {
    let failures: SyncFailureCounts
    let window: Int64
    let until: Int64
    let serverDirected: Bool
  }

  struct SyncFailureCounts: Sendable {
    var transient = 0
    var rejected = 0

    /// Advances the schedule for this failure category only.
    mutating func advance(_ error: any Error) -> Int {
      if RecordSyncRetry.isRejection(error) {
        rejected = min(rejected + 1, 1_000)
        return rejected
      }
      transient = min(transient + 1, 1_000)
      return transient
    }
  }

  /// Binds synchronization to the session that owns the supplied local storage.
  public init(
    storage: RecordStorage, ticket: SessionTicket, sessions: SessionManager,
    remote: any RecordWriteAPI, clock: any AccountClock = SystemAccountClock(),
    downloadCapacity: (@Sendable () async throws -> Int64?)? = nil,
    usage: UsageRecorder? = nil
  ) {
    self.storage = storage
    self.usage = usage
    self.ticket = ticket
    self.sessions = sessions
    self.remote = remote
    self.clock = clock
    self.downloadCapacity = downloadCapacity ?? { try await storage.syncDownloadCapacity() }
  }

  deinit {
    runner?.cancel()
    timer?.cancel()
    sessionObserver?.cancel()
    uploadYieldTimer?.cancel()
    protectedUpload?.task.cancel()
  }

  var nowMs: Int64 { Int64((clock.now().timeIntervalSince1970 * 1000).rounded()) }

  /// Checks and refreshes authorization using the account layer's single-refresh policy.
  func authorized<Value: Sendable>(
    _ request: @escaping @Sendable (String) async throws -> Value
  ) async throws -> Value {
    try Task.checkCancellation()
    guard !stopped, await sessions.syncSessionIsActive(ticket) else {
      throw AccountOperationError.stale
    }
    let value = try await sessions.authorized(ticket: ticket, request: request)
    try Task.checkCancellation()
    guard !stopped, await sessions.syncSessionIsActive(ticket) else {
      throw AccountOperationError.stale
    }
    return value
  }

  /// Runs a bounded exchange. A reset restarts comparison against the newly observed epoch.
  public func synchronize(preferredPhotos: Set<UUID> = []) async throws {
    guard !running else { return }
    running = true
    let deferred = priorityDeferredSaves
    defer {
      running = false
      if !deferred.isEmpty {
        priorityDeferredSaves.subtract(deferred)
        pendingWake = true
      }
    }
    if !clearedAbandonedPhotoWork {
      try await storage.clearAbandonedPhotoWork()
      clearedAbandonedPhotoWork = true
    }
    var remainingRetentionChecks = 2
    for _ in 0..<3 {
      do {
        try await exchange(
          preferredPhotos: preferredPhotos, retentionChecks: &remainingRetentionChecks)
        return
      } catch let failure as HTTPFailure where failure.syncReset != nil {
        cancelProtectedUpload()
        priorityDeferredSaves.removeAll()
        if let epoch = failure.syncReset?.epoch { try await storage.resetSync(epoch: epoch) }
      } catch RecordSyncError.reset(let epoch) {
        cancelProtectedUpload()
        priorityDeferredSaves.removeAll()
        try await storage.resetSync(epoch: epoch)
      } catch {
        _ = try? await storage.trimConfirmedOriginals(
          budget: retentionBudget, reserve: retentionReserve)
        throw error
      }
    }
    throw RecordSyncError.invalidReply
  }

  /// Reads before sending whenever possible, allowing safe outbound work during read failures.
  private func exchange(preferredPhotos: Set<UUID>, retentionChecks: inout Int) async throws {
    if let deadline = readWaitUntil, let window = readWaitWindow {
      readWaitUntil = min(deadline, nowMs + window)
    }
    if let blocked = readWaitUntil, blocked > nowMs {
      let position = try await storage.syncPosition()
      if position.mode == .normal, let epoch = position.epoch {
        _ = try await drain(epoch: epoch, onlyRemovals: false, uploadPriority: true)
      }
      return
    }
    readWaitUntil = nil
    readWaitWindow = nil
    let isolated = try await storage.recoveryBatches()
    var readFailure: (any Error)?
    do {
      let missingCheck = try await storage.beginSyncMissingPhotoCheck()
      var head = try await fetchHead()
      var position = try await storage.syncPosition()
      for batch in isolated { try await storage.stageSyncRecoveryRemovals(batch, atMs: nowMs) }
      if position.mode == .compare || !isolated.isEmpty {
        _ = try await drain(epoch: head.epoch, onlyRemovals: true)
        guard try await !storage.syncHasDueRemovals(atMs: nowMs) else { return }
        head = try await fetchHead()
        position = try await storage.syncPosition()
      }
      try await pull(head: head, from: position)
      try await storage.retryUpdatedSyncDecoder()
      for batch in isolated {
        do {
          _ = try await storage.reconcile(batch)
        } catch RecordStoreError.recoveryNotReady {
          // A delayed deletion keeps the isolated batch, while unrelated records can still sync.
        }
      }
      try await checkMissingPhotos(head, check: missingCheck)
      try await storage.restoreSyncPlaces(atMs: nowMs)
    } catch {
      try propagateSyncStop(error)
      if !isolated.isEmpty { throw error }
      readFailure = error
    }
    let position = try await storage.syncPosition()
    guard let epoch = position.epoch, position.mode != .compare else {
      if let readFailure { throw readFailure }
      return
    }
    let sent = try await drain(
      epoch: epoch, onlyRemovals: false, uploadPriority: position.mode == .normal)
    if let readFailure { throw readFailure }
    if sent {
      let missingCheck = try await storage.beginSyncMissingPhotoCheck()
      let head = try await fetchHead()
      try await pull(head: head, from: storage.syncPosition())
      try await checkMissingPhotos(head, check: missingCheck)
      try await storage.finishSyncEmptyMeals()
      try await storage.restoreSyncPlaces(atMs: nowMs)
    }
    _ = try? await storage.trimConfirmedOriginals(
      budget: retentionBudget, reserve: retentionReserve)
    let yielding = !priorityDeferredSaves.isEmpty
    let wanted = yielding ? preferredPhotos.union(preferred) : preferredPhotos
    try await download(preferredPhotos: wanted, visibleOnly: yielding)
    try await verifyRetentionCandidates(epoch: epoch, limit: &retentionChecks)
    _ = try? await storage.trimConfirmedOriginals(
      budget: retentionBudget, reserve: retentionReserve)
  }

  /// Probes only the space deficit after record traffic and visible downloads have finished.
  private func verifyRetentionCandidates(epoch: String, limit: inout Int) async throws {
    guard !pendingWake, limit > 0 else { return }
    for (id, wait) in retentionWaits where wait.until > nowMs + wait.window {
      retentionWaits[id] = .init(
        failures: wait.failures, window: wait.window, until: nowMs + wait.window,
        serverDirected: wait.serverDirected)
    }
    let waiting = Set(retentionWaits.filter { $0.value.until > nowMs }.keys)
    guard
      let photos = try? await storage.retentionChecks(
        budget: retentionBudget, reserve: retentionReserve, limit: limit, waiting: waiting)
    else { return }
    for photo in photos {
      try Task.checkCancellation()
      guard !pendingWake, limit > 0 else { return }
      guard let work = try? await storage.beginRetentionCheck(photo, epoch: epoch, atMs: nowMs)
      else { continue }
      limit -= 1
      do {
        let needsRepair = try await runRetentionProbe(work)
        if needsRepair {
          let queued = try await storage.markSyncOriginalsMissing([photo.id], atMs: nowMs)
          guard queued.contains(photo.id) else { throw RecordStoreError.invalidOriginal }
        }
        try await storage.endSyncPhotoWork(work)
        retentionWaits[photo.id] = nil
      } catch {
        if !(error is CancellationError), !Task.isCancelled {
          try? await storage.noteRetentionFailure(work)
        }
        try? await storage.endSyncPhotoWork(work)
        if error is CancellationError {
          try Task.checkCancellation()
          return
        }
        if case RecordSyncError.sessionChanged = error { continue }
        try propagateSyncStop(error)
        var failures = retentionWaits[photo.id]?.failures ?? .init()
        let attempt = failures.advance(error)
        let delay = RecordSyncRetry.schedule(
          attempt: attempt, error: error, now: clock.now(), jitter: 0)
        retentionWaits[photo.id] = .init(
          failures: failures, window: syncInterval(delay.seconds),
          until: syncDeadline(after: delay.seconds), serverDirected: delay.serverDirected)
      }
    }
  }

  /// Lets incoming record work interrupt the optional reread without cancelling the whole pass.
  private func runRetentionProbe(_ work: RecordSyncPhotoWork) async throws -> Bool {
    let task = Task(priority: .utility) { try await self.verifyRetentionCandidate(work) }
    retentionProbe = task
    defer { retentionProbe = nil }
    return try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
  }

  /// Trusts a ready response only when it attests that a linked live object was fully read.
  private func verifyRetentionCandidate(_ work: RecordSyncPhotoWork) async throws -> Bool {
    let photo = work.photo
    let input = PhotosPrepareRequest(
      owner: ticket.accountId, epoch: work.epoch, photoId: photo.id, saveId: photo.saveID,
      itemId: photo.itemID, sha256: photo.original.sha256, byteCount: photo.original.byteCount,
      mediaType: .init(rawValue: photo.original.mediaType))
    let reply = try await authorized { [remote] token in
      try await remote.prepareRecordPhoto(input, accessToken: token, purpose: .retention)
    }
    guard reply.owner == input.owner, reply.epoch == input.epoch,
      (0...9_007_199_254_740_991).contains(reply.high)
    else { throw RecordSyncError.invalidReply }
    if reply.high < (try await storage.syncPosition()).cursor {
      throw RecordSyncError.reset(reply.epoch)
    }
    switch reply.state {
    case .ready where reply.verifiedLive == true:
      try await storage.acceptRetentionProof(work)
      return false
    case .upload:
      try await storage.checkSyncPhotoWork(work)
      return true
    default:
      throw RecordSyncError.invalidReply
    }
  }

  /// Binds a head to the authenticated owner and the cursor used to request it.
  private func fetchHead(afterPhoto: String? = nil) async throws -> RecordsHeadResponse {
    let position = try await storage.syncPosition()
    let input = RecordsHeadRequest(
      owner: ticket.accountId, epoch: position.epoch, cursor: position.cursor,
      anchor: position.anchor,
      afterPhotoId: afterPhoto)
    let request = await storage.beginSyncHeadRequest()
    do {
      let head = try await authorizedRead { [remote] token in
        try await remote.recordsHead(input, accessToken: token)
      }
      try await storage.acceptSyncHead(head)
      await storage.endSyncHeadRequest(request)
      return head
    } catch {
      await storage.endSyncHeadRequest(request, reset: (error as? HTTPFailure)?.syncReset != nil)
      throw error
    }
  }

  /// Honors a read endpoint's deadline even when a foreground or sheet wakeup arrives meanwhile.
  private func authorizedRead<Value: Sendable>(
    _ request: @escaping @Sendable (String) async throws -> Value
  ) async throws -> Value {
    do { return try await authorized(request) } catch {
      let wait = RecordSyncRetry.schedule(attempt: 1, error: error, now: clock.now(), jitter: 0)
      if wait.serverDirected {
        let window = syncInterval(wait.seconds)
        readWaitUntil = nowMs + window
        readWaitWindow = window
      }
      throw error
    }
  }

  /// Reads exactly through the high-water mark captured by the head.
  private func pull(head: RecordsHeadResponse, from initial: RecordSyncPosition) async throws {
    var position = initial
    while position.cursor < head.high {
      let input = RecordsChangesRequest(
        owner: ticket.accountId, epoch: head.epoch, after: position.cursor, anchor: position.anchor,
        through: head.high)
      let page = try await authorizedRead { [remote] token in
        try await remote.recordsChanges(input, accessToken: token)
      }
      try await storage.receiveSyncPage(page, through: head.high)
      position = try await storage.syncPosition()
    }
    while let input = try await storage.nextSyncCorrectionRead() {
      let page = try await authorizedRead { [remote] token in
        try await remote.recordsChanges(input, accessToken: token)
      }
      try await storage.applySyncCorrectionRead(page, request: input)
    }
    try await storage.finishSyncRead(through: head.high, atMs: nowMs)
  }

  /// Reads missing photos even when the change cursor has not advanced.
  private func checkMissingPhotos(_ initial: RecordsHeadResponse, check: UUID) async throws {
    var head = initial
    var after: String?
    while true {
      let ids = head.needPhotoIds
      guard ids.count <= RecordLimits.photosPerHead,
        ids == Array(Set(ids)).sorted(),
        after.map({ prior in ids.allSatisfy { $0 > prior } }) != false,
        !head.more || ids.count == RecordLimits.photosPerHead
      else { throw RecordSyncError.invalidReply }
      try await storage.markSyncOriginalsMissing(ids, atMs: nowMs)
      guard head.more, let last = ids.last else {
        try await storage.finishSyncMissingPhotoCheck(check, epoch: initial.epoch)
        return
      }
      after = last
      head = try await fetchHead(afterPhoto: last)
    }
  }

  struct Prepared: Sendable {
    let batch: RecordSyncBatch
    let request: RecordsCommitRequest
    let work: RecordSyncPhotoWork?
    let transferError: (any Error)?
  }

  /// Reserves and uploads at most two originals before committing in the queue's sequence.
  private func drain(epoch: String, onlyRemovals: Bool, uploadPriority: Bool = false)
    async throws -> Bool
  {
    var attempted: Set<String> = []
    var sent = false
    while true {
      try Task.checkCancellation()
      if sessionObserver != nil && !online { return sent }
      if !onlyRemovals, let completed = protectedUpload?.result {
        protectedUpload = nil
        attempted.formUnion(completed.batch.operations.map(\.op))
        let committed = try await finishUploads([completed])
        sent = committed || sent
      }
      var excluded = attempted.union(priorityDeferredSaves)
      if let active = protectedUpload {
        excluded.formUnion(protectedSaves)
        excluded.formUnion(active.draft.batch.operations.map(\.op))
      }
      let batches = try await storage.syncOutbound(atMs: nowMs, excluding: excluded)
      guard let first = batches.first, !onlyRemovals || first.operations[0].kind == .remove else {
        return sent
      }
      if uploadPriority, let input = first.prepare, protectedSaves.contains(input.saveId),
        protectedUpload == nil, sessionObserver != nil, foreground
      {
        attempted.formUnion(first.operations.map(\.op))
        do {
          let request = try await storage.beginSyncCommit(first, epoch: epoch, atMs: nowMs)
          launchProtectedUpload(
            .init(batch: first, request: request, work: nil, transferError: nil))
        } catch RecordSyncError.sessionChanged {}
        continue
      }
      var going = [first]
      if first.prepare != nil, protectedUpload == nil {
        let unavailable = uploadPriority ? protectedSaves : []
        let afterFirst = excluded.union(first.operations.map(\.op)).union(unavailable)
        if let second = try await storage.syncOutbound(atMs: nowMs, excluding: afterFirst).first,
          second.prepare != nil
        {
          going.append(second)
        }
      }
      var prepared: [Prepared] = []
      for batch in going {
        attempted.formUnion(batch.operations.map(\.op))
        do {
          let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: nowMs)
          prepared.append(.init(batch: batch, request: request, work: nil, transferError: nil))
        } catch RecordSyncError.sessionChanged { continue }
      }
      let ordered = await withTaskGroup(of: (Int, Prepared).self) { group in
        for (index, work) in prepared.enumerated() {
          group.addTask { (index, await self.prepare(work, mayYieldUpload: uploadPriority)) }
        }
        var finished: [(Int, Prepared)] = []
        for await result in group { finished.append(result) }
        return finished.sorted { $0.0 < $1.0 }.map(\.1)
      }
      let committed = try await finishUploads(ordered)
      sent = committed || sent
      // A stream of new saves must not extend this priority pass indefinitely.
      if first.prepare != nil, !priorityDeferredSaves.isEmpty { return sent }
    }
  }

  /// Cleans all leases on every commit exit, including cancellation.
  private func finishUploads(_ ordered: [Prepared]) async throws -> Bool {
    do {
      let committed = try await commitPrepared(ordered)
      await endUploadWork(ordered)
      return committed
    } catch {
      await endUploadWork(ordered)
      throw error
    }
  }

  /// Applies receipts in queue order after the parallel uploads finish.
  private func commitPrepared(_ ordered: [Prepared]) async throws -> Bool {
    var sent = false
    for work in ordered {
      do {
        try Task.checkCancellation()
        if let error = work.transferError {
          if error is UploadInterruption { continue }
          try propagateSyncStop(error)
        }
        try await storage.checkSyncCommit(work.request)
        let response = try await authorized { [remote] token in
          try await remote.commitRecords(work.request, accessToken: token)
        }
        try await storage.acceptSyncCommit(response, request: work.request, atMs: nowMs)
        if response.results.contains(where: { $0.result == .needPhoto }) {
          try await deferSync(work, for: work.transferError, fallback: "needPhoto")
        }
        sent = true
      } catch RecordSyncError.sessionChanged {
        // A local removal can invalidate a selected batch while its original is in flight.
      } catch {
        try propagateSyncStop(error)
        try await deferSync(work, for: error, fallback: "network")
      }
    }
    return sent
  }

  /// Releases every upload lease, including work whose commit was never reached.
  func endUploadWork(_ ordered: [Prepared]) async {
    for work in ordered.compactMap(\.work) {
      try? await storage.endSyncPhotoWork(work)
    }
  }

  /// Gives the commit a chance to reconcile an interrupted PUT or a competing save.
  func prepare(_ work: Prepared, mayYieldUpload: Bool = false) async -> Prepared {
    guard let input = work.batch.prepare else { return work }
    var lease: RecordSyncPhotoWork?
    do {
      guard let (registered, url) = try await storage.beginSyncUpload(input, atMs: nowMs) else {
        throw RecordSyncError.sessionChanged
      }
      lease = registered
      let reply = try await authorized { [remote] token in
        try await remote.prepareRecordPhoto(input, accessToken: token, purpose: .record)
      }
      guard reply.owner == input.owner, reply.epoch == input.epoch, reply.high >= 0 else {
        throw RecordSyncError.invalidReply
      }
      switch reply.state {
      case .ready:
        protectedSaves.remove(input.saveId)
      case .upload:
        guard let url else { throw RecordStoreError.invalidOriginal }
        try await storage.checkSyncPhotoWork(registered)
        try await putOriginal(input, file: url, lease: registered, mayYield: mayYieldUpload)
      case .unknown:
        throw RecordSyncError.invalidReply
      }
      return .init(batch: work.batch, request: work.request, work: lease, transferError: nil)
    } catch {
      return .init(batch: work.batch, request: work.request, work: lease, transferError: error)
    }
  }

  /// Retrieves the most visible missing originals first, with a two-photo limit.
  private func download(preferredPhotos: Set<UUID>, visibleOnly: Bool) async throws {
    let position = try await storage.syncPosition()
    guard let epoch = position.epoch else { return }
    let waiting = try await storage.syncDownloadCandidates(preferred: preferredPhotos)
    let wanted = Set(waiting.map(\.id))
    photoWaits = photoWaits.filter { wanted.contains($0.key) }
    for (id, wait) in photoWaits where wait.until > nowMs + wait.window {
      photoWaits[id] = .init(
        failures: wait.failures, window: wait.window, until: nowMs + wait.window,
        serverDirected: wait.serverDirected)
    }
    let visibleKeys = Set(preferredPhotos.map { $0.uuidString.lowercased() })
    let candidates = waiting.filter {
      (!visibleOnly || visibleKeys.contains($0.id)) && (photoWaits[$0.id]?.until ?? 0) <= nowMs
    }
    let reserve = Int64(512 * 1024 * 1024)
    let slots = protectedUpload == nil ? 2 : 1
    for index in stride(from: 0, to: candidates.count, by: slots) {
      try Task.checkCancellation()
      if pendingWake, !visibleOnly {
        preferred.formUnion(preferredPhotos)
        return
      }
      let chunk = candidates[index..<min(index + slots, candidates.count)]
      let required = chunk.reduce(reserve) { $0 + Int64($1.original.byteCount) }
      guard let available = try await downloadCapacity(), available >= required else { return }
      try await withThrowingTaskGroup(of: Void.self) { group in
        for photo in chunk {
          group.addTask { try await self.download(photo, epoch: epoch) }
        }
        try await group.waitForAll()
      }
    }
  }

  /// A stale download cannot republish an original after removal or sign-out.
  private func download(_ photo: RecordSyncPhoto, epoch: String) async throws {
    guard let work = try await storage.beginSyncDownload(photo, epoch: epoch, atMs: nowMs) else {
      return
    }
    do {
      let input = PhotosReadRequest(owner: ticket.accountId, epoch: epoch, photoId: photo.id)
      let received = try await authorized { [remote] token in
        try await remote.readRecordPhoto(input, accessToken: token)
      }
      try await storage.finishSyncDownload(work, photo: received)
      photoWaits[photo.id] = nil
    } catch {
      try? await storage.endSyncPhotoWork(work)
      try propagateSyncStop(error)
      var failures = photoWaits[photo.id]?.failures ?? .init()
      let attempt = failures.advance(error)
      let delay = RecordSyncRetry.schedule(
        attempt: attempt, error: error, now: clock.now(), jitter: Double.random(in: -0.2...0.2))
      photoWaits[photo.id] = .init(
        failures: failures, window: syncInterval(delay.seconds),
        until: syncDeadline(after: delay.seconds),
        serverDirected: delay.serverDirected)
      if let error = error as? RecordStoreError, error == .invalidOriginal {
        let input = PhotosPrepareRequest(
          owner: ticket.accountId, epoch: epoch, photoId: photo.id, saveId: photo.saveID,
          itemId: photo.itemID, sha256: photo.original.sha256, byteCount: photo.original.byteCount,
          mediaType: .init(rawValue: photo.original.mediaType))
        do {
          _ = try await authorized { [remote] token in
            try await remote.prepareRecordPhoto(input, accessToken: token, purpose: .record)
          }
        } catch { try propagateSyncStop(error) }
      }
    }
  }

  /// Escalates authentication changes and restore responses instead of resending in the old generation.
  private func propagateSyncStop(_ error: any Error) throws {
    if error is CancellationError || error is AccountOperationError { throw error }
    if case RecordSyncError.reset = error { throw error }
    if let failure = error as? HTTPFailure,
      failure.syncReset != nil || failure.update != nil || failure.status == 401
        || failure.problem?.code == .ownerMismatch
    {
      throw failure
    }
    if let error = error as? RecordStoreError,
      [.wrongSession, .databaseQuarantined].contains(error)
    {
      throw error
    }
  }

  /// Persists a retry boundary without changing the original operation.
  private func deferSync(_ attempt: Prepared, for error: (any Error)?, fallback: String)
    async throws
  {
    let failure = error as? HTTPFailure
    let rejected = RecordSyncRetry.isRejection(error)
    let failures = rejected ? attempt.batch.rejectionFailures : attempt.batch.transientFailures
    let wait = RecordSyncRetry.schedule(
      attempt: failures + 1, error: error, now: clock.now(),
      jitter: Double.random(in: -0.2...0.2))
    let code = wait.serverDirected ? "retryAfter" : failure.map { "http\($0.status)" } ?? fallback
    try await storage.deferSyncCommit(
      attempt.request, until: syncDeadline(after: wait.seconds), code: code,
      rejected: rejected, retryWindowMs: wait.serverDirected ? syncInterval(wait.seconds) : nil)
  }
}
