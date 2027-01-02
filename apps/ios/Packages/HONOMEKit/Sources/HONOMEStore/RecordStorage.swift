import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Synchronization

/// Tracks pending heads across storage actors using the same database.
final class RecordHeadRequests: Sendable {
  let owners = Mutex<[UUID: String]>([:])
  let missing = Mutex<[String: MissingPhotoCheck]>([:])

  struct MissingPhotoCheck {
    let id: UUID
    var proved: Set<String> = []
  }

  func noteOriginalProof(_ id: String, owner: String) {
    missing.withLock { $0[owner]?.proved.insert(id) }
  }
}

extension SQLiteAccountDatabase {
  /// Creates the record entry point for a signed-in session and the running app build.
  public func recordStorage(ticket: SessionTicket, build: RecordBuild) -> RecordStorage {
    RecordStorage(database: self, ticket: ticket, build: build)
  }
}

/// Runs record database and file work off the main actor, one operation at a time.
public actor RecordStorage {
  package static let diskWriteReserve: Int64 = 32 << 20
  package static let previewByteLimit: Int64 = 2 << 20

  private let database: SQLiteAccountDatabase
  private let ticket: SessionTicket
  private let build: RecordBuild
  let verifySyncOriginalFiles: @Sendable ([URL], RecordSyncPhoto) async -> URL?
  let setSyncBackupExclusion: @Sendable (URL, Bool) throws -> Void
  private enum DatabaseState { case ready, closePending, isolationPending, quarantined }
  var visibleOriginals: Set<String> = []
  var localOriginalBudget: Int64 = 1 << 30
  private var retentionTask: Task<Void, Never>?
  var previewBackfill: Task<Void, Never>?
  struct PreviewLoad {
    let id: UUID
    let task: Task<Void, Never>
    var waiters: [UUID: CheckedContinuation<URL?, Error>]
  }
  var previewTasks: [UUID: PreviewLoad] = [:]
  var previewObservers: [UUID: AsyncStream<UUID>.Continuation] = [:]
  var knownPreviewIDs: Set<String>?
  private var state: DatabaseState = .ready

  var activeWriteMeasurement: RecordWriteMeasurement?
  var writeDraftIsOpen = false
  private var recoveredWriteDraft = false
  private var recoveredPickDraft = false

  private var locationObservers: [UUID: AsyncStream<RecordLocationLifecycle>.Continuation] = [:]

  /// Subscribes before the session starts draining tracker events.
  func locationLifecycle() -> AsyncStream<RecordLocationLifecycle> {
    let token = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: RecordLocationLifecycle.self)
    locationObservers[token] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeLocationObserver(token) }
    }
    return stream
  }

  /// Releases a stopped session's stream.
  private func removeLocationObserver(_ token: UUID) { locationObservers[token] = nil }

  /// Publishes state only after the corresponding storage write succeeds.
  func notifyLocation(_ event: RecordLocationLifecycle) {
    for continuation in locationObservers.values { continuation.yield(event) }
  }

  /// Binds storage to the same database and session as the account layer.
  init(
    database: SQLiteAccountDatabase, ticket: SessionTicket, build: RecordBuild,
    verifySyncOriginalFiles: @escaping @Sendable ([URL], RecordSyncPhoto) async -> URL? = {
      await RecordStorage.verifyOriginalFiles($0, photo: $1)
    },
    setSyncBackupExclusion: @escaping @Sendable (URL, Bool) throws -> Void = {
      try DurableRecordFiles.excludeSyncBackup($0, excluded: $1)
    }
  ) {
    self.database = database
    self.ticket = ticket
    self.build = build
    self.setSyncBackupExclusion = setSyncBackupExclusion
    self.verifySyncOriginalFiles = verifySyncOriginalFiles
  }

  /// Verifies and reopens active drafts before starting network work.
  public func recoverOnLaunch() throws -> RecordRecovery {
    try retryUpdatedSyncDecoder()
    try clearAbandonedPhotoWork()
    try access { store in
      try store.write { db, _ in
        if !recoveredPickDraft { try store.restoreUnreadablePickDraft(db) }
        try store.reconcileSplitLocations(db, atMs: recordMilliseconds(.now))
      }
    }
    if !recoveredPickDraft {
      try? access { store in try store.write { db, _ in try store.reconcileSaveFiles(db) } }
    }
    recoveredPickDraft = true
    let recovery = try access { try $0.recoverOnLaunch() }
    try? pruneUnreferencedPickedPhotos()
    requestPreviewBackfill()
    requestOriginalRetention()
    return recovery
  }

  /// Rekeys a restored writing draft before the foreground tracker reads its jobs.
  public func recoverDraftsForPresentation() throws -> RecordRecovery {
    let recovery = try recoverOnLaunch()
    if !recoveredWriteDraft {
      let active = activeWriteMeasurement?.itemID
      try access { store in
        try store.write { db, _ in
          try store.recoverWriteDraftLocation(
            db, activeItemID: active, atMs: recordMilliseconds(.now))
        }
      }
      recoveredWriteDraft = true
    }
    return recovery
  }

  /// Keeps local sweeps out while a head can still report lost server originals.
  package func beginSyncHeadRequest() -> UUID {
    database.recordsLock.withLock {
      let request = UUID()
      database.headRequests.owners.withLock { $0[request] = ticket.accountId }
      return request
    }
  }

  /// Releases a settled request, invalidating old proof first if the reply requested a reset.
  package func endSyncHeadRequest(_ request: UUID, reset: Bool = false) {
    database.recordsLock.withLock {
      if reset {
        try? write { db, owner in
          try db.execute(
            sql: """
              UPDATE sync_state SET missing_checked_epoch = NULL, missing_check_id = NULL
              WHERE account_id = ?
              """, arguments: [owner])
        }
      }
      database.headRequests.owners.withLock { $0[request] = nil }
    }
  }

  /// Schedules local retention even when no network pass can run.
  public func requestOriginalRetention() {
    guard retentionTask == nil else { return }
    retentionTask = Task(priority: .utility) { [weak self] in
      await self?.runOriginalRetention()
    }
  }

  /// Releases the scheduling slot regardless of storage or capacity errors.
  private func runOriginalRetention() async {
    defer { retentionTask = nil }
    _ = try? await trimConfirmedOriginals()
  }

  /// Lists isolated trees for this account.
  public func recoveryBatches() throws -> [RecordRecoveryBatch] {
    try access { try $0.recoveryBatches() }
  }

  /// Reads isolated tombstones that must be replayed before adoption.
  public func recoveryRemovals(in batch: RecordRecoveryBatch) throws -> [RecoveredRemoval] {
    try access { try $0.recoveryRemovals(in: batch) }
  }

  /// Reconciles isolated originals after an authoritative receive.
  public func reconcile(_ batch: RecordRecoveryBatch) throws -> RecordRecovery {
    try access { try $0.reconcile(batch, writeDraftIsOpen: writeDraftIsOpen) }
  }

  /// Checks admission before capture using the current available space and recent originals.
  public func requireCaptureSpace() throws {
    try access { try $0.requireCaptureSpace() }
  }

  /// Durable capture entry point, retaining the original bytes unchanged.
  public func protect(_ bytes: Data, capture: CaptureContext, preview: Data? = nil) throws
    -> RecordDraft
  {
    try protect(bytes, capture: capture, preview: preview, finderRegion: nil)
  }

  /// Protects the original with a temporary finder label kept outside the person's choices.
  func protect(
    _ bytes: Data, capture: CaptureContext, preview: Data?,
    finderRegion: SaveRecordBodyLocationRegion?
  ) throws -> RecordDraft {
    let draft = try access {
      try $0.protect(bytes, capture: capture, preview: preview, finderRegion: finderRegion)
    }
    notifyLocation(.protected(capture.itemID))
    return draft
  }

  /// Updates one editing draft if its revision still matches.
  public func updateDraft(itemID: UUID, expectedRevision: Int, preview: Data?) throws -> RecordDraft
  {
    try access {
      try $0.updateDraft(itemID: itemID, expectedRevision: expectedRevision, preview: preview)
    }
  }

  /// Moves a recovered draft to the editing slot.
  public func openRecoveredDraft(itemID: UUID) throws -> RecordDraft {
    try access { try $0.openRecoveredDraft(itemID: itemID) }
  }

  /// Commits save rows and the draft transition as one transaction.
  public func commitProtectedDraft(
    capture: CaptureContext, expectedRevision: Int, saveID: UUID,
    rows: @Sendable (Database, String, RecordDraft) throws -> Void
  ) throws -> UUID {
    try access {
      try $0.commitProtectedDraft(
        capture: capture, expectedRevision: expectedRevision, saveID: saveID, rows: rows)
    }
  }

  /// Records discard intent before removing either live or isolated files.
  public func discard(capture: CaptureContext, expectedRevision: Int) throws {
    try access { try $0.discard(capture: capture, expectedRevision: expectedRevision) }
    notifyLocation(.cancelled(capture.itemID))
  }

  /// Verifies the captured original on demand before the caller displays or transfers it.
  public func originalURL(for capture: CaptureContext) throws -> URL {
    try access { try $0.checkedOriginalURL(for: capture) }
  }

  /// Returns the separate destination path for an original being retrieved.
  public func receivedOriginalURL(photoID: UUID) throws -> URL {
    try access { try $0.receivedOriginalURL(photoID: photoID) }
  }

  /// Reads projected rows. The closure must scope queries to the supplied owner.
  public func read<T: Sendable>(_ body: @Sendable (Database, String) throws -> T) throws -> T {
    try access { try $0.read(body) }
  }

  /// Reads authenticated rows for diagnostics without triggering storage recovery.
  @_spi(RecordDiagnostics)
  public func readForDiagnostics<T: Sendable>(
    _ body: @Sendable (Database, String) throws -> T
  ) throws -> T {
    try accessUsage { try $0.read(body) }
  }

  /// Applies received rows. The closure must scope writes to the supplied owner.
  public func write<T: Sendable>(_ body: @Sendable (Database, String) throws -> T) throws -> T {
    try access { try $0.write(body) }
  }

  /// Serializes round changes with record writes, without opening the database.
  func withFeelingRounds<T>(_ body: (RecordFeelingRounds, SessionTicket) -> T) -> T {
    database.recordsLock.withLock { body(database.feelingRounds, ticket) }
  }

  /// Runs optional work without quarantining the record store on a read or write error.
  func accessUsage<T>(_ body: (RecordStore) throws -> T) throws -> T {
    guard state == .ready else { throw RecordStoreError.unavailable }
    return try body(database.records(ticket: ticket, build: build))
  }

  /// Quarantines a database found damaged in use and requires a fresh account launch.
  func access<T>(_ body: (RecordStore) throws -> T) throws -> T {
    try guarded { try body(database.records(ticket: ticket, build: build)) }
  }

  /// Performs account-scoped queries that only need SQLite rows.
  func readRecordRows<T>(_ body: (Database, String) throws -> T) throws -> T {
    try guarded {
      try database.queue.read { db in
        try RecordStore.authenticate(db, ticket: ticket)
        return try body(db, ticket.accountId)
      }
    }
  }

  /// Keeps database-only and original-file access under the same failure boundary.
  private func guarded<T>(_ body: () throws -> T) throws -> T {
    return try database.recordsLock.withLock {
      if state == .ready {
        do {
          return try body()
        } catch let error where StoreError.isCorrupt(error) {
          state = .closePending
        }
      }
      if state == .closePending {
        try database.queue.close()
        database.walMaintenance?.stop()
        state = .isolationPending
      }
      if state == .isolationPending {
        guard let folder = database.recordsFolder?.deletingLastPathComponent()
        else { throw RecordStoreError.unavailable }
        try SQLiteAccountFiles(folder: folder).quarantine(at: .now)
        state = .quarantined
      }
      throw RecordStoreError.databaseQuarantined
    }
  }
}
