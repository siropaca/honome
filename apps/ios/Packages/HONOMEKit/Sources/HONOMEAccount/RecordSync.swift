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
  var photoPriorities: [UUID: RecordPhotoPriority] = [:]
  var photoWindowOrder: [UUID] = []
  var previewWaits: [String: PhotoWait] = [:]
  var previewRateWait: PhotoWait?
  var previewUnsupported = false
  var previewContinuationNeeded = false
  var previewTransferBytes: Int64 = 0
  var originalRateWait: PhotoWait?
  var lastPreviewPrefetch: ContinuousClock.Instant?
  let clock: any AccountClock
  var running = false
  private var clearedAbandonedPhotoWork = false
  private var editScan: (epoch: String, cursor: RecordSyncEditCursor)?
  var stopped = false
  var online = false
  var networkPath: RecordSyncNetworkPath = .unreported
  var activeRecordRequests = 0
  var sendingRecordsInPass = false
  var completedPasses: UInt64 = 0
  var outgoingReceipts: UInt64 = 0
  var lastRecordRequest: UInt64 = 0
  var readReason: RecordSyncFailureReason?
  var readProgress: RecordSyncReadProgress?
  var outgoingReasons: [String: DeferredReason] = [:]
  var originalReasons: [UUID: RecordSyncFailureReason] = [:]
  var previewReasons: [UUID: RecordSyncFailureReason] = [:]
  var admittingManualRetry = false
  var activityObservers: [UUID: AsyncStream<RecordSyncActivity>.Continuation] = [:]
  var activitySignal: AsyncStream<Void>.Continuation?
  var activityObservation: Task<Void, Never>?
  var lastActivity: RecordSyncActivity?
  var foreground = false
  var pendingWake = false
  var pendingBackgroundSave = false
  var releaseWait = false
  var readFailures = SyncFailureCounts()
  var preferred: Set<UUID> = []
  var visiblePhotos: Set<UUID>?
  var runner: Task<Void, Never>?
  var runID: UUID?
  var passHasExecution = false
  var beginPassExecution:
    @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) -> RecordSyncExecution? = {
      RecordSyncExecution(onExpiration: $0)
    }
  var sessionObserver: Task<Void, Never>?
  var timer: Task<Void, Never>?
  var recoveredLocal = false
  var readWaitUntil: Int64?
  var readWaitWindow: Int64?
  var questionFlight: Task<Void, Never>?
  var questionFlightID: UUID?
  var questionNeedsAnotherBatch = false
  var questionForegroundID: UInt64?
  var questionContextBeforeResume = false
  var questionResetEpoch: (from: String, to: String)?
  var lastQuestionLookup: RecordQuestionLookup?
  var questionForegroundCycle: UInt64 = 0
  var questionWait: RecordQuestionWait?
  var questionFailures = SyncFailureCounts()
  let downloadCapacity: @Sendable () async throws -> Int64?
  var photoWaits: [String: PhotoWait] = [:]
  var retentionWaits: [String: PhotoWait] = [:]
  var retentionProbe: Task<Bool, any Error>?
  var uploads: [String: UploadJob] = [:]
  var uploadExecutionExpired = false
  var uploadLimit = 2
  var networkInterface: RecordSyncNetworkInterface?
  var retentionBudget: Int64
  var retentionReserve: Int64 = 512 << 20

  struct PhotoWait: Sendable {
    let failures: SyncFailureCounts
    let window: Int64
    var until: Int64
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
    usage: UsageRecorder? = nil, originalBudget: Int64? = nil
  ) {
    self.storage = storage
    self.usage = usage
    self.retentionBudget = max(0, originalBudget ?? (1 << 30))
    self.ticket = ticket
    self.sessions = sessions
    self.remote = remote
    self.clock = clock
    self.downloadCapacity = downloadCapacity ?? { try await storage.syncDownloadCapacity() }
  }

  deinit {
    runner?.cancel()
    timer?.cancel()
    questionFlight?.cancel()
    sessionObserver?.cancel()
    activityObservation?.cancel()
    for job in uploads.values { job.task?.cancel() }
  }

  var nowMs: Int64 { Int64((clock.now().timeIntervalSince1970 * 1000).rounded()) }

  /// Checks and refreshes authorization using the account layer's single-refresh policy.
  func authorized<Value: Sendable>(
    tracksActivity: Bool = true,
    _ request: @escaping @Sendable (String) async throws -> Value
  ) async throws -> Value {
    try Task.checkCancellation()
    guard !stopped, await sessions.syncSessionIsActive(ticket) else {
      throw AccountOperationError.stale
    }
    if tracksActivity {
      activeRecordRequests += 1
      lastRecordRequest &+= 1
      signalActivityChange()
    }
    defer {
      if tracksActivity {
        activeRecordRequests -= 1
        signalActivityChange()
      }
    }
    let value: Value
    do {
      value = try await sessions.authorized(ticket: ticket, request: request)
    } catch {
      try Task.checkCancellation()
      if (error as? URLError)?.code == .cancelled { throw CancellationError() }
      throw error
    }
    try Task.checkCancellation()
    guard !stopped, await sessions.syncSessionIsActive(ticket) else {
      throw AccountOperationError.stale
    }
    return value
  }

  /// Runs a bounded exchange. A reset restarts comparison against the newly observed epoch.
  public func synchronize(preferredPhotos: Set<UUID> = []) async throws {
    guard !running, !stopped else { return }
    if runner == nil {
      pendingWake = false
      previewContinuationNeeded = false
    }
    running = true
    signalActivityChange()
    defer {
      running = false
      sendingRecordsInPass = false
      signalActivityChange()
      launchPendingPass()
    }
    if !clearedAbandonedPhotoWork {
      try await storage.clearAbandonedPhotoWork()
      clearedAbandonedPhotoWork = true
    }
    try await storage.retryUpdatedSyncDecoder()
    if let reset = questionResetEpoch {
      questionResetEpoch = nil
      if try await storage.syncPosition().epoch == reset.from {
        discardUploads()
        try await storage.resetSync(epoch: reset.to)
        resetActivityEvidence()
      }
    }
    let readyOriginals =
      hasUploadSlot
      ? nil : Set(uploads.compactMap { $0.value.task == nil ? $0.key : nil })
    if let outbound = try? await storage.syncOutbound(
      atMs: nowMs, excluding: [], readySaves: readyOriginals), !outbound.isEmpty
    {
      sendingRecordsInPass = true
      signalActivityChange()
    }
    var remainingRetentionChecks = 2
    for _ in 0..<3 {
      do {
        try await exchange(
          preferredPhotos: preferredPhotos, retentionChecks: &remainingRetentionChecks)
        return
      } catch let failure as HTTPFailure where failure.syncReset != nil {
        discardUploads()
        if let epoch = failure.syncReset?.epoch {
          try await storage.resetSync(epoch: epoch)
          resetActivityEvidence()
        }
      } catch RecordSyncError.reset(let epoch) {
        discardUploads()
        try await storage.resetSync(epoch: epoch)
        resetActivityEvidence()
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
        _ = try await drain(epoch: epoch, onlyRemovals: false)
      }
      return
    }
    readWaitUntil = nil
    readWaitWindow = nil
    if try await storage.recompareMissingEditSaves() { discardUploads() }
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
      for batch in isolated {
        do {
          _ = try await storage.reconcile(batch)
        } catch RecordStoreError.recoveryNotReady {
          // A delayed deletion keeps the isolated batch, while unrelated records can still sync.
        }
      }
      try await discardObsoleteUploads()
      try await checkMissingPhotos(head, check: missingCheck)
      try await storage.restoreSyncPlaces(atMs: nowMs)
      readReason = nil
      signalActivityChange()
    } catch {
      recordActivityReadFailure(error)
      try propagateSyncStop(error)
      if !isolated.isEmpty { throw error }
      readFailure = error
    }
    let position = try await storage.syncPosition()
    guard let epoch = position.epoch, position.mode != .compare else {
      if let readFailure { throw readFailure }
      return
    }
    let firstDrain = try await drain(epoch: epoch, onlyRemovals: false)
    if let readFailure { throw readFailure }
    if firstDrain.receivedResponse {
      do {
        let missingCheck = try await storage.beginSyncMissingPhotoCheck()
        let head = try await fetchHead()
        try await pull(head: head, from: storage.syncPosition())
        let updated = try await storage.syncPosition()
        if updated.epoch == epoch, updated.mode != .compare {
          let secondDrain = try await drain(epoch: epoch, onlyRemovals: false)
          if secondDrain.receivedReceipt { pendingWake = true }
        }
        try await checkMissingPhotos(head, check: missingCheck)
        try await storage.finishSyncEmptyMeals()
        try await storage.restoreSyncPlaces(atMs: nowMs)
      } catch {
        recordActivityReadFailure(error)
        throw error
      }
    }
    _ = try? await storage.trimConfirmedOriginals(
      budget: retentionBudget, reserve: retentionReserve)
    try await downloadByWindow(preferredPhotos: preferredPhotos)
    try await verifyRetentionCandidates(epoch: epoch, limit: &retentionChecks)
    _ = try? await storage.trimConfirmedOriginals(
      budget: retentionBudget, reserve: retentionReserve)
    if foreground && online { startQuestionExchange() }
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
    let reply = try await authorized(tracksActivity: false) { [remote] token in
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
      noteReadProgress(epoch: head.epoch, high: head.high)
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
      try await storage.receiveSyncPage(page, through: head.high, atMs: nowMs)
      position = try await storage.syncPosition()
    }
    while let input = try await storage.nextSyncCorrectionRead() {
      let page = try await authorizedRead { [remote] token in
        try await remote.recordsChanges(input, accessToken: token)
      }
      try await storage.applySyncCorrectionRead(page, request: input)
    }
    try await storage.finishSyncRead(through: head.high, atMs: nowMs)
    noteReadProgress(epoch: head.epoch, high: head.high, completedThrough: head.high)
  }

  /// Reads missing photos even when the change cursor has not advanced.
  private func checkMissingPhotos(_ initial: RecordsHeadResponse, check: UUID) async throws {
    var head = initial
    var after: String?
    var pending: Set<String> = []
    while true {
      let ids = head.needPhotoIds
      let pagePending = Set(head.pendingPhotoIds ?? [])
      guard head.epoch == initial.epoch, head.owner == initial.owner,
        ids.count <= RecordLimits.photosPerHead,
        pagePending.count == (head.pendingPhotoIds?.count ?? 0),
        pagePending.isSubset(of: ids),
        ids == Array(Set(ids)).sorted(),
        after.map({ prior in ids.allSatisfy { $0 > prior } }) != false,
        !head.more || ids.count == RecordLimits.photosPerHead
      else { throw RecordSyncError.invalidReply }
      try await storage.markSyncOriginalsMissing(ids, atMs: nowMs, epoch: head.epoch, check: check)
      pending.formUnion(pagePending)
      guard head.more, let last = ids.last else {
        let arrived = try await storage.finishSyncMissingPhotoCheck(
          check, epoch: initial.epoch, pending: pending)
        for photo in arrived {
          if photoWaits[photo]?.serverDirected == false { photoWaits[photo] = nil }
          if previewWaits[photo]?.serverDirected == false { previewWaits[photo] = nil }
          if let id = UUID(uuidString: photo) {
            originalReasons[id] = nil
            previewReasons[id] = nil
          }
        }
        // Subsequent pages may see a higher head. This scan started at the initial head.
        noteReadProgress(
          epoch: initial.epoch, high: initial.high, missingCheckedThrough: initial.high)
        return
      }
      after = last
      head = try await fetchHead(afterPhoto: last)
    }
  }

  private struct DrainResult {
    var receivedResponse = false
    var receivedReceipt = false

    mutating func merge(_ result: Self) {
      receivedResponse = receivedResponse || result.receivedResponse
      receivedReceipt = receivedReceipt || result.receivedReceipt
    }
  }

  /// Commits eligible metadata and dispatches originals without awaiting either upload slot.
  private func drain(epoch: String, onlyRemovals: Bool) async throws -> DrainResult {
    var attempted: Set<String> = []
    var received: Set<String> = []
    var checkedEdits = false
    var result = DrainResult()
    while true {
      try Task.checkCancellation()
      if sessionObserver != nil && !online { return result }
      let canStart = hasUploadSlot && uploads.count < Self.uploadWindow
      let readySaves: Set<String>?
      if !checkedEdits {
        readySaves = []
      } else {
        readySaves =
          canStart
          ? nil : Set(uploads.compactMap { $0.value.task == nil ? $0.key : nil })
      }
      guard
        let batch = try await storage.syncOutboundBeforeEdits(
          atMs: nowMs, excluding: attempted, readySaves: readySaves
        ).first,
        !onlyRemovals || batch.operations[0].kind == .remove
      else {
        guard !onlyRemovals, !checkedEdits else { return result }
        // Record metadata gets its turn before prepare or PUT can occupy the connection.
        if !pendingWake { result.merge(try await drainEdits(epoch: epoch)) }
        checkedEdits = true
        continue
      }
      attempted.formUnion(batch.operations.map(\.op))
      do {
        if let input = batch.prepare {
          if let job = uploads[input.saveId], job.task == nil {
            uploads[input.saveId] = nil
            defer {
              // A worker finishing during this pass can retain its assertion through commit.
              if let execution = job.execution { Task { await execution.end() } }
            }
            let committed = try await commit(
              batch, request: job.request, transferError: job.failure)
            result.merge(committed)
          } else if canStart, uploads[input.saveId] == nil {
            let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: nowMs)
            await launchUpload(input, request: request)
          }
        } else {
          let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: nowMs)
          let committed = try await commit(batch, request: request)
          result.merge(committed)
          if committed.receivedReceipt {
            // A received save becomes an original-only job. Offer it once more in this drain so the
            // photo starts even when the list cannot be read or the background time is short.
            let saves = Set(batch.operations.filter { $0.kind == .save }.map(\.op))
            attempted.subtract(saves.subtracting(received))
            received.formUnion(saves)
          }
        }
      } catch RecordSyncError.sessionChanged {
        // Removal or a competing receipt made the selected work obsolete.
      }
    }
  }

  private func drainEdits(epoch: String) async throws -> DrainResult {
    let limit = 16
    let after = editScan?.epoch == epoch ? editScan?.cursor : nil
    let batches = try await storage.syncOutboundEdits(atMs: nowMs, limit: limit + 1, after: after)
    var result = DrainResult()
    for batch in batches.prefix(limit) {
      try Task.checkCancellation()
      if pendingWake || (sessionObserver != nil && !online) { return result }
      do {
        let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: nowMs)
        let committed = try await commit(batch, request: request)
        result.merge(committed)
      } catch RecordSyncError.sessionChanged {
        // A selected edit may have been replaced or removed while another was sent.
      }
      if let cursor = batch.editCursor { editScan = (epoch, cursor) }
      if try await storage.syncOutboundIsRateLimited(atMs: nowMs) { return result }
    }
    if batches.isEmpty, try await storage.syncOutboundIsRateLimited(atMs: nowMs) { return result }
    if batches.count > limit {
      pendingWake = true
    } else {
      editScan = nil
      // Check for newly eligible edits behind the old cursor before starting another sweep.
      if after != nil,
        try await !storage.syncOutboundEdits(atMs: nowMs, limit: 1, after: nil).isEmpty
      {
        pendingWake = true
      }
    }
    if (readWaitUntil ?? .min) <= nowMs, try await storage.syncNeedsEditRecomparison() {
      pendingWake = true
    }
    return result
  }

  /// Reconciles a finished transfer or sends a metadata-only operation.
  private func commit(
    _ batch: RecordSyncBatch, request: RecordsCommitRequest, transferError: (any Error)? = nil
  ) async throws -> DrainResult {
    do {
      try Task.checkCancellation()
      if let transferError { try propagateSyncStop(transferError) }
      try await storage.checkSyncCommit(request)
      sendingRecordsInPass = true
      signalActivityChange()
      let response = try await authorized { [remote] token in
        try await remote.commitRecords(request, accessToken: token)
      }
      try await storage.acceptSyncCommit(response, request: request, atMs: nowMs)
      let receivedReceipt = response.results.contains { $0.entry != nil }
      if receivedReceipt { outgoingReceipts &+= 1 }
      for result in response.results where result.result != .needPhoto {
        outgoingReasons[result.op] = nil
      }
      noteReadProgress(epoch: response.epoch, high: response.high)
      if response.results.contains(where: { $0.result == .needPhoto }) {
        try await deferSync(
          batch, request: request, for: transferError, fallback: "needPhoto",
          fromPhotoTransfer: true)
      }
      return DrainResult(
        receivedResponse: true, receivedReceipt: receivedReceipt)
    } catch RecordSyncError.sessionChanged {
      return DrainResult()
    } catch {
      try propagateSyncStop(error)
      try await deferSync(batch, request: request, for: error, fallback: "network")
      return DrainResult()
    }
  }

  /// Retrieves the most visible missing originals first, with a two-photo limit.
  func download(preferredPhotos: Set<UUID>, inOrder: [UUID]) async throws {
    if let wait = originalRateWait, wait.until > nowMs {
      originalRateWait?.until = min(wait.until, nowMs + wait.window)
      return
    }
    guard !inOrder.isEmpty, let epoch = try await storage.syncPosition().epoch else { return }
    let available = try await storage.syncDownloadCandidates(
      preferred: Set(inOrder), requestedOnly: true)
    let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
    let waiting = inOrder.compactMap { byID[$0.uuidString.lowercased()] }
    for (id, wait) in photoWaits where wait.until > nowMs + wait.window {
      photoWaits[id] = .init(
        failures: wait.failures, window: wait.window, until: nowMs + wait.window,
        serverDirected: wait.serverDirected)
    }
    let uploading = Set(uploads.values.map(\.photoID))
    let candidates = waiting.filter {
      !uploading.contains($0.id) && (photoWaits[$0.id]?.until ?? 0) <= nowMs
    }
    for index in stride(from: 0, to: candidates.count, by: 2) {
      try Task.checkCancellation()
      guard (originalRateWait?.until ?? 0) <= nowMs else { return }
      let chunk = candidates[index..<min(index + 2, candidates.count)]
      let capacity = pendingWake ? nil : try await downloadCapacity()
      // A save or a new visible photo can wake sync while capacity is being checked.
      if pendingWake {
        preferred.formUnion(preferredPhotos)
        return
      }
      guard let capacity, capacity > RecordStorage.diskWriteReserve else { return }
      var available = capacity - RecordStorage.diskWriteReserve
      try await withThrowingTaskGroup(of: Void.self) { group in
        for photo in chunk {
          let bytes = Int64(photo.original.byteCount) + RecordStorage.previewByteLimit
          guard available >= bytes else { continue }
          available -= bytes
          group.addTask { try await self.download(photo, epoch: epoch) }
        }
        try await group.waitForAll()
      }
    }
  }

  /// A stale download cannot republish an original after removal or sign-out.
  func download(_ photo: RecordSyncPhoto, epoch: String) async throws {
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
      if let id = UUID(uuidString: photo.id) { originalReasons[id] = nil }
      signalActivityChange()
    } catch {
      try? await storage.endSyncPhotoWork(work)
      try propagateSyncStop(error)
      var failures = photoWaits[photo.id]?.failures ?? .init()
      let attempt = failures.advance(error)
      let delay = RecordSyncRetry.schedule(
        attempt: attempt, error: error, now: clock.now(), jitter: Double.random(in: -0.2...0.2))
      let wait = PhotoWait(
        failures: failures, window: syncInterval(delay.seconds),
        until: syncDeadline(after: delay.seconds),
        serverDirected: delay.serverDirected)
      photoWaits[photo.id] = wait
      if let id = UUID(uuidString: photo.id) {
        originalReasons[id] = RecordSyncFailureReason.classify(error)
      }
      signalActivityChange()
      if delay.serverDirected, wait.until > (originalRateWait?.until ?? 0) {
        originalRateWait = wait
      }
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
  func propagateSyncStop(_ error: any Error) throws {
    try Task.checkCancellation()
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
  private func deferSync(
    _ batch: RecordSyncBatch, request: RecordsCommitRequest, for error: (any Error)?,
    fallback: String, fromPhotoTransfer: Bool = false
  ) async throws {
    let failure = error as? HTTPFailure
    let rejected = RecordSyncRetry.isRejection(error)
    let failures = rejected ? batch.rejectionFailures : batch.transientFailures
    let wait = RecordSyncRetry.schedule(
      attempt: failures + 1, error: error, now: clock.now(),
      jitter: Double.random(in: -0.2...0.2))
    let problemCode = failure?.problem?.code
    let editCode =
      request.operations.first?.kind == .edit
      && (problemCode == .recordNotFound || failure?.recordOperation?.code == .requestMismatch)
    let writeMismatch =
      request.operations.first?.kind == .write
      && failure?.recordOperation?.code == .contentMismatch
      && request.operations.contains { $0.op == failure?.recordOperation?.op }
    let code =
      wait.serverDirected
      ? (fromPhotoTransfer ? "photoRetryAfter" : "retryAfter")
      : editCode || writeMismatch
        ? (failure?.recordOperation?.code.rawValue ?? problemCode?.rawValue ?? fallback)
        : failure.map { "http\($0.status)" } ?? fallback
    try await storage.deferSyncCommit(
      request, until: syncDeadline(after: wait.seconds), code: code,
      rejected: rejected, retryWindowMs: wait.serverDirected ? syncInterval(wait.seconds) : nil)
    guard !stopped, !Task.isCancelled else { return }
    for operation in request.operations {
      outgoingReasons[operation.op] = DeferredReason(
        epoch: request.epoch, code: code,
        repair: operation.kind == .save && request.recordFirst != true,
        reason: error.flatMap { RecordSyncFailureReason.classify($0) })
    }
    signalActivityChange()
  }
}
