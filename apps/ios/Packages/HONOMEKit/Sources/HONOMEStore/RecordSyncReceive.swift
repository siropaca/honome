import Foundation
import GRDB
import HONOMEAPI

/// Synchronization errors which do not make a local record invalid.
public enum RecordSyncError: Error, Equatable {
  case invalidPage, invalidReply, invalidBody, missingDependency, sessionChanged
  case reset(String)
}

/// The persisted position and phase of the authenticated account's change stream.
public struct RecordSyncPosition: Equatable, Sendable {
  public enum Mode: String, Sendable { case normal, compare, replay }

  public let owner: String
  public let epoch: String?
  public let cursor: Int
  public let anchor: String?
  public let mode: Mode
  public let initialDone: Bool
}

/// An operation in the change stream, before decoding its body.
typealias ReceivedRecord = RecordsChangesResponseEntriesItem

extension RecordStorage {
  /// Reads the durable cursor without making an unauthenticated request.
  public func syncPosition() throws -> RecordSyncPosition {
    try access { store in try store.read { db, _ in try store.syncPosition(db) } }
  }

  /// Accepts the initial generation or verifies a head for the current cursor.
  public func acceptSyncHead(_ head: RecordsHeadResponse) throws {
    let mustReset = try access { store in
      try store.write { db, _ in
        let position = try store.syncPosition(db)
        guard head.owner == position.owner, syncID(head.epoch, version: 4),
          (0...syncMaxNumber).contains(head.high)
        else { throw RecordSyncError.invalidReply }
        let highestReceipt =
          try Int.fetchOne(
            db,
            sql: """
              SELECT max(
                coalesce((SELECT max(accepted_seq) FROM outbox WHERE account_id = ? AND receipt_epoch = ?), 0),
                coalesce((SELECT max(seq) FROM inbox WHERE account_id = ? AND seq > ? AND reason = ?), 0)
              )
              """,
            arguments: [
              position.owner, position.epoch, position.owner, position.cursor,
              RecordStore.saveReceiptAwaitingList,
            ]) ?? 0
        let reset =
          position.epoch.map {
            $0 != head.epoch || head.high < max(position.cursor, highestReceipt)
          } ?? false
        if reset || head.more || !head.needPhotoIds.isEmpty {
          try db.execute(
            sql: """
              UPDATE sync_state SET missing_checked_epoch = NULL,
                missing_check_id = CASE WHEN ? THEN NULL ELSE missing_check_id END
              WHERE account_id = ?
              """, arguments: [reset, position.owner])
        }
        if !reset { try store.ensureSyncState(db, epoch: head.epoch) }
        return reset
      }
    }
    if mustReset { throw RecordSyncError.reset(head.epoch) }
  }

  /// Validates the whole page before committing small, restartable cursor steps.
  public func receiveSyncPage(
    _ page: RecordsChangesResponse, through: Int, atMs: Int64? = nil
  ) async throws {
    try access { store in
      try store.read { db, _ in try store.validateSyncPage(db, page: page, through: through) }
    }
    // Keep corrections with the saves they revive and removals with edits they suppress.
    let kinds = Set(page.entries.map(\.kind))
    let indivisible =
      kinds.contains("voidRemove")
      || (kinds.contains("remove") && !kinds.isDisjoint(with: ["edit", "mealMemo"]))
    let size = indivisible ? max(1, page.entries.count) : 16
    let receivedAt = atMs ?? recordMilliseconds(.now)
    for start in stride(from: 0, to: page.entries.count, by: size) {
      try Task.checkCancellation()
      let batch = Array(page.entries[start..<min(start + size, page.entries.count)])
      let partial = RecordsChangesResponse(
        owner: page.owner, epoch: page.epoch, high: page.high, entries: batch,
        more: (batch.last?.seq ?? 0) < through)
      let confirmed = try receiveSyncChunk(partial, through: through, atMs: receivedAt)
      await Task.yield()
      try await excludeConfirmedSyncOriginals(confirmed)
    }
  }

  /// Commits a chunk and its cursor together, then releases retired files before yielding.
  private func receiveSyncChunk(_ page: RecordsChangesResponse, through: Int, atMs: Int64) throws
    -> [RecordSyncPhoto]
  {
    try access { store in
      let removed = try store.write { db, _ in
        try store.receiveSyncPage(db, page: page, through: through, atMs: atMs)
      }
      for pair in removed.files {
        try? store.finishRemovedPhoto(item: pair.itemID, photo: pair.photoID)
      }
      for item in removed.items { notifyLocation(.cancelled(item)) }
      return try store.read { db, owner in
        try page.entries.compactMap { entry -> RecordSyncPhoto? in
          guard PhotoRecord.Kind(rawValue: entry.kind) != nil else { return nil }
          guard let raw = entry.body.map({ Data($0.utf8) }),
            let decoded = try? SyncRecordBody(
              kind: entry.kind, op: entry.op, body: raw, owner: owner),
            let record = decoded.photoRecord,
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (
                  SELECT 1 FROM inbox i JOIN local_photos l ON l.account_id = i.account_id
                  WHERE i.account_id = ? AND i.op = ? AND i.applied = 1
                    AND l.photo_id = ? AND l.needs_upload = 0 AND l.state = 'available')
                """, arguments: [owner, entry.op, record.photo.photoId]) == true
          else { return nil }
          return try store.syncPhoto(db, id: record.photo.photoId)
        }
      }
    }
  }

  /// Restarts comparison, preserving the former stream's outbox bodies and local projections.
  public func resetSync(epoch: String) throws {
    try access { store in try store.write { db, _ in try store.resetSync(db, epoch: epoch) } }
  }

  /// Retries holds made by an older decoder even at an unchanged server head.
  public func retryUpdatedSyncDecoder() throws {
    try access { store in
      let removed = try store.write { db, _ -> SyncRemovals in
        let version = try Int.fetchOne(
          db, sql: "SELECT decoder_version FROM sync_state WHERE account_id = ?",
          arguments: [store.owner])
        guard let version else { return .init() }
        if version == syncDecoderVersion {
          // Replay picks while the shared decoder version still waits for attach support.
          try db.execute(
            sql: """
              UPDATE inbox SET reason = 'dependency'
              WHERE account_id = ? AND kind = ? AND applied = 0 AND reason = 'unknown_kind'
              """, arguments: [store.owner, PhotoRecord.Kind.pick.rawValue])
          guard db.changesCount > 0 else { return .init() }
          return try store.applySyncInbox(db, retryUnreadable: false)
        }
        guard version < syncDecoderVersion else { return .init() }
        let tombstones = try String.fetchAll(
          db, sql: "SELECT item_id FROM removed_items WHERE account_id = ?",
          arguments: [store.owner])
        for item in tombstones {
          try store.suppressRemovedText(db, item: item)
        }
        let removals = try store.applySyncInbox(db, retryUnreadable: true)
        if version < 4 {
          try store.restoreLegacyPairEdits(db)
        }
        try db.execute(
          sql: "UPDATE sync_state SET decoder_version = ? WHERE account_id = ?",
          arguments: [syncDecoderVersion, store.owner])
        let position = try store.syncPosition(db)
        if position.initialDone && position.mode != .compare {
          try store.restoreRetainedSyncRecords(db, atMs: recordMilliseconds(.now))
        }
        return removals
      }
      for pair in removed.files {
        try? store.finishRemovedPhoto(item: pair.itemID, photo: pair.photoID)
      }
      for item in removed.items { notifyLocation(.cancelled(item)) }
    }
  }
}

let syncMaxNumber = 9_007_199_254_740_991
let writtenRecordDecoderVersion = 5
// Advance to 6 when both library operations can be replayed.
let syncDecoderVersion = writtenRecordDecoderVersion

/// Checks the canonical wire spelling, version and variant of a record identifier.
func syncID(_ key: String, version: Int = 7) -> Bool {
  guard let id = UUID(uuidString: key) else { return false }
  return id.recordKey == key && Int(id.uuid.6 >> 4) == version && id.uuid.8 >> 6 == 2
}

/// Checks the canonical spelling of a wire SHA-256 checksum.
func syncDigest(_ value: String) -> Bool {
  value.utf8.count == 64
    && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

struct SyncRemovals {
  var items: [UUID] = []
  var files: [CaptureFileName] = []
}

extension RecordStore {
  static let saveReceiptAwaitingList = "save_receipt"

  /// Projects persisted state, using the uninitialized cursor for a newly signed-in account.
  func syncPosition(_ db: Database) throws -> RecordSyncPosition {
    let row = try Row.fetchOne(
      db, sql: "SELECT * FROM sync_state WHERE account_id = ?", arguments: [owner])
    let mode = row.flatMap { RecordSyncPosition.Mode(rawValue: $0["mode"]) } ?? .normal
    return .init(
      owner: owner, epoch: row?["epoch"], cursor: row?["cursor"] ?? 0,
      anchor: row?["anchor"], mode: mode, initialDone: row?["initial_done"] ?? false)
  }

  /// Persists the first known generation without changing an established cursor.
  func ensureSyncState(_ db: Database, epoch: String) throws {
    try db.execute(
      sql: """
        INSERT INTO sync_state (account_id, epoch, decoder_version) VALUES (?, ?, ?)
        ON CONFLICT (account_id) DO UPDATE SET epoch = excluded.epoch WHERE sync_state.epoch IS NULL
        """, arguments: [owner, epoch, syncDecoderVersion])
  }

  /// Checks the complete envelope before any entry from a page becomes visible.
  func validateSyncPage(_ db: Database, page: RecordsChangesResponse, through: Int) throws {
    let position = try syncPosition(db)
    guard page.owner == owner, syncID(page.epoch, version: 4),
      (0...syncMaxNumber).contains(page.high), through >= position.cursor
    else { throw RecordSyncError.invalidPage }
    guard page.epoch == position.epoch, through <= page.high else {
      throw RecordSyncError.reset(page.epoch)
    }
    var cursor = position.cursor
    var seen: Set<String> = []
    for entry in page.entries {
      guard entry.seq == cursor + 1, entry.seq <= through, seen.insert(entry.op).inserted,
        Self.validSyncEnvelope(entry)
      else { throw RecordSyncError.invalidPage }
      cursor = entry.seq
      if let prior = try Row.fetchOne(
        db, sql: "SELECT seq, reason FROM inbox WHERE account_id = ? AND op = ?",
        arguments: [owner, entry.op])
      {
        guard (prior["reason"] as String?) == Self.saveReceiptAwaitingList else {
          throw RecordSyncError.invalidPage
        }
        guard (prior["seq"] as Int) == entry.seq else { throw RecordSyncError.reset(page.epoch) }
      }
    }
    guard page.more == (cursor < through), !page.more || !page.entries.isEmpty else {
      throw RecordSyncError.invalidPage
    }
  }

  /// Applies a contiguous chunk in the same database transaction as its cursor movement.
  func receiveSyncPage(_ db: Database, page: RecordsChangesResponse, through: Int, atMs: Int64)
    throws
    -> SyncRemovals
  {
    try validateSyncPage(db, page: page, through: through)
    let position = try syncPosition(db)
    for entry in page.entries {
      try consumePhotoReceiptBeforeList(db, entry: entry, epoch: page.epoch)
      let confirmed = try Row.fetchOne(
        db,
        sql: """
          SELECT op, body FROM outbox WHERE account_id = ? AND receipt_epoch = ? AND accepted_seq = ?
          """, arguments: [owner, page.epoch, entry.seq])
      if let confirmed {
        let body: Data = confirmed["body"]
        guard confirmed["op"] as String == entry.op,
          entry.kind == "purged" || OriginalPhoto.digest(body) == entry.digest
        else { throw RecordSyncError.reset(page.epoch) }
      }
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id, seq, op, kind, raw, digest, applied)
          VALUES (?, ?, ?, ?, ?, ?, 0)
          """,
        arguments: [
          owner, entry.seq, entry.op, entry.kind, entry.body.map { Data($0.utf8) }, entry.digest,
        ])
      try db.execute(
        sql:
          "DELETE FROM retained_changes WHERE account_id = ? AND op = ? AND kind NOT IN ('edit', 'mealMemo', 'arrange')",
        arguments: [owner, entry.op])
    }
    let removed = try applySyncInbox(db, retryUnreadable: false, atMs: atMs)
    try db.execute(
      sql: "UPDATE sync_state SET cursor = ?, anchor = ? WHERE account_id = ?",
      arguments: [
        page.entries.last?.seq ?? position.cursor, page.entries.last?.op ?? position.anchor, owner,
      ])
    return removed
  }

  private func consumePhotoReceiptBeforeList(
    _ db: Database, entry: ReceivedRecord, epoch: String
  ) throws {
    guard
      let receipt = try Row.fetchOne(
        db,
        sql: "SELECT op, kind, digest FROM inbox WHERE account_id = ? AND seq = ? AND reason = ?",
        arguments: [owner, entry.seq, Self.saveReceiptAwaitingList])
    else { return }
    guard (receipt["op"] as String) == entry.op,
      entry.kind == "purged"
        || (entry.kind == (receipt["kind"] as String)
          && (receipt["digest"] as String?) == entry.digest)
    else { throw RecordSyncError.reset(epoch) }
    try db.execute(
      sql: "DELETE FROM inbox WHERE account_id = ? AND seq = ?",
      arguments: [owner, entry.seq])
  }

  /// Separates an invalid envelope from a structurally valid but undecodable body.
  static func validSyncEnvelope(_ entry: ReceivedRecord) -> Bool {
    guard (1...syncMaxNumber).contains(entry.seq), syncID(entry.op), !entry.kind.isEmpty,
      !entry.kind.utf8.contains(0)
    else { return false }
    if entry.kind == "purged" { return entry.body == nil && entry.digest == nil }
    return entry.body != nil && entry.digest.map(syncDigest) == true
  }

  /// Resolves matching corrections before materialization can discard a restored save.
  /// Other entries are applied in sequence and held dependencies are tried again after their arrival.
  func applySyncInbox(
    _ db: Database, retryUnreadable: Bool, atMs: Int64 = recordMilliseconds(.now)
  ) throws -> SyncRemovals {
    var removed = SyncRemovals()
    let batch = ArrangementProjectionBatch()
    var progressed: Bool
    var retry = retryUnreadable
    repeat {
      progressed = false
      let rows = try Row.fetchAll(
        db,
        sql: """
          SELECT seq, op, kind, raw, digest FROM inbox WHERE account_id = ? AND applied = 0
          AND (? OR reason IS NULL OR reason = 'dependency')
          ORDER BY CASE WHEN kind = 'voidRemove' THEN 0 WHEN kind = 'edit' THEN 2 ELSE 1 END, seq
          """, arguments: [owner, retry])
      retry = false
      for row in rows {
        let bytes: Data? = row["raw"]
        let entry = ReceivedRecord(
          seq: row["seq"], op: row["op"], kind: row["kind"],
          body: bytes.flatMap { String(data: $0, encoding: .utf8) }, digest: row["digest"])
        let result = try applySyncEntry(
          db, entry: entry, atMs: atMs, removals: &removed, batch: batch)
        try db.execute(
          sql:
            "UPDATE inbox SET applied = ?, reason = ? WHERE account_id = ? AND seq = ? AND applied = 0",
          arguments: [result == nil, result, owner, entry.seq])
        if result == nil { progressed = true }
      }
    } while progressed
    let mealTargets = try syncShopMealTargets(db, links: batch.history?.mealLinks())
    try pruneUnusedPlaces(db, mealTargets: mealTargets)
    try requestRedactedSyncShops(db, mealTargets: mealTargets)
    return removed
  }

  /// Isolates semantic validation of each entry while letting storage errors roll back the page.
  private func applySyncEntry(
    _ db: Database, entry: ReceivedRecord, atMs: Int64, removals: inout SyncRemovals,
    batch: ArrangementProjectionBatch
  ) throws -> String? {
    if ["edit", "write", PhotoRecord.Kind.pick.rawValue].contains(entry.kind),
      let item = try String.fetchOne(
        db,
        sql:
          "SELECT coalesce(item_id, suppressed_item_id) FROM inbox WHERE account_id = ? AND seq = ?",
        arguments: [owner, entry.seq]),
      try isSyncRemoved(db, item: item)
    {
      try purgeRemovedInbox(db, item: item, photos: [])
      return nil
    }
    if entry.kind == "purged" {
      try forgetPurgedSyncOperation(db, op: entry.op)
      try clearSyncWaitIfIdle(db)
      return nil
    }
    guard let raw = entry.body.map({ Data($0.utf8) }), OriginalPhoto.digest(raw) == entry.digest
    else { return "digest" }
    let body: SyncRecordBody
    do {
      body = try SyncRecordBody(kind: entry.kind, op: entry.op, body: raw, owner: owner)
    } catch SyncRecordBody.ReadError.unknownKind {
      return "unknown_kind"
    } catch {
      return "invalid_body"
    }
    do {
      let checksLocalBody: Bool
      switch body {
      case .edit(let edit): checksLocalBody = try !isSyncRemoved(db, item: edit.itemId)
      case .mealMemo, .write, .pick: checksLocalBody = true
      default: checksLocalBody = false
      }
      if checksLocalBody,
        let queued = try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [owner, entry.op]),
        queued != raw
      {
        return "operation_mismatch"
      }
      // Only an arrangement can change the cached history. Keep its old value until commit.
      let previousHistory: ArrangementHistory?
      if case .arrange = body {
        previousHistory = try arrangementHistory(db, batch: batch)
      } else {
        previousHistory = nil
      }
      var committed = false
      defer {
        if !committed, let previousHistory { batch.history = previousHistory }
      }
      var appliedRemoval = SyncRemovals()
      try db.inSavepoint {
        // Projection may replace the queued save or remove the local tombstone's outbox row.
        let firstReceipt = try awaitsStreamReceipt(db, entry: entry, raw: raw, body: body)
        try materializeSyncRecord(
          db, body: body, seq: entry.seq, atMs: atMs, removals: &appliedRemoval, batch: batch)
        try matchSyncReceipt(db, entry: entry, raw: raw, body: body, atMs: atMs)
        if firstReceipt {
          try Self.recordSyncProgress(db, owner: owner, atMs: atMs)
        } else if entry.kind == "remove" || entry.kind == "voidRemove" {
          try clearSyncWaitIfIdle(db)
        }
        return .commit
      }
      committed = true
      removals.items += appliedRemoval.items
      removals.files += appliedRemoval.files
      return nil
    } catch RecordSyncError.missingDependency {
      return "dependency"
    } catch RecordSyncError.invalidBody {
      return "invalid_body"
    } catch RecordStoreError.invalidOriginal {
      return "original_mismatch"
    } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {
      return "invalid_relation"
    }
  }

  private func awaitsStreamReceipt(
    _ db: Database, entry: ReceivedRecord, raw: Data, body: SyncRecordBody
  ) throws -> Bool {
    if case .remove(let remove) = body {
      return try awaitsSyncRemovalReceipt(db, item: remove.itemId)
    }
    if case .voidRemove = body { return false }
    if Self.itemCreationKinds.contains(entry.kind), let item = body.directItem,
      try isSyncRemoved(db, item: item)
    {
      return false
    }
    if try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM outbox WHERE account_id = ? AND op = ? AND kind = ? AND body = ?
            AND accepted_seq IS NULL AND receipt_epoch IS NULL AND repair = 0 AND replay_order IS NULL
        )
        """, arguments: [owner, entry.op, entry.kind, raw]) == true
    {
      return true
    }
    guard let record = body.photoRecord, record.kind == .save else { return false }
    // A competing save settles the previous local save only if projection adopts it.
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM items i JOIN outbox o ON o.account_id = i.account_id AND o.op = i.save_id
          WHERE i.account_id = ? AND i.item_id = ? AND i.save_id <> ? AND o.kind = ?
            AND o.accepted_seq IS NULL AND o.receipt_epoch IS NULL
            AND o.repair = 0 AND o.replay_order IS NULL
        )
        """, arguments: [owner, record.itemID, record.saveID, record.kind.rawValue]) == true
  }

  /// Clears a sender only on a byte-identical stream entry.
  private func matchSyncReceipt(
    _ db: Database, entry: ReceivedRecord, raw: Data, body: SyncRecordBody, atMs: Int64
  ) throws {
    if case .save(let save) = body,
      try queueSyncOriginalRepair(db, save: save, raw: raw, atMs: atMs)
    {
      return
    }
    if case .place = body, try hasUnconfirmedWrittenPair(db, place: entry.op) { return }
    if ["edit", "mealMemo", "arrange"].contains(entry.kind) {
      try db.execute(
        sql: """
          DELETE FROM retained_changes WHERE account_id = ? AND op = ? AND kind = ?
            AND (kind <> 'arrange' OR raw = ?)
          """, arguments: [owner, entry.op, entry.kind, raw])
    }
    try db.execute(
      sql: """
        DELETE FROM outbox AS o WHERE account_id = ? AND op = ? AND kind = ? AND body = ?
        AND (repair = 0 OR receipt_epoch IS NOT NULL OR EXISTS (
          SELECT 1 FROM item_photos p JOIN local_photos l USING (account_id, photo_id)
          JOIN sync_state s USING (account_id)
          WHERE p.account_id = o.account_id AND p.save_id = o.op
            AND l.needs_upload = 0 AND l.confirmed_epoch = s.epoch
        ))
        """,
      arguments: [owner, entry.op, entry.kind, raw])
    if case .write(let write, _) = body, let place = write.pairedPlaceId {
      try db.execute(
        sql: """
          DELETE FROM outbox AS o WHERE account_id = ? AND op = ? AND kind = 'place'
          AND EXISTS (SELECT 1 FROM inbox i WHERE i.account_id = o.account_id
            AND i.op = o.op AND i.raw = o.body AND i.applied = 1)
          """, arguments: [owner, place])
    }
  }

  /// Turns a received save into an original-only repair, preserving its exact wire bytes.
  @discardableResult
  func queueSyncOriginalRepair(
    _ db: Database, save: SaveRecordBody, raw: Data, atMs: Int64, enqueuedAt: Int64? = nil
  ) throws -> Bool {
    let record = PhotoRecord(save)
    guard let photo = try syncPhoto(db, id: record.photo.photoId),
      photo.itemID == record.itemID, photo.saveID == record.saveID,
      try Bool.fetchOne(
        db, sql: "SELECT needs_upload FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, photo.id]) == true
    else { return false }
    if let queued = try Data.fetchOne(
      db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
      arguments: [owner, record.op])
    {
      guard queued == raw else { return false }
    } else {
      try enqueue(
        db, bytes: raw, op: record.op, kind: record.kind.rawValue, save: record.saveID,
        meal: save.membership.mealId, atMs: enqueuedAt ?? atMs, items: [record.itemID],
        timingAtMs: atMs)
    }
    try db.execute(
      sql: """
        UPDATE outbox SET repair = 1, accepted_seq = NULL, receipt_epoch = NULL, replay_order = NULL,
          next_at = CASE WHEN repair = 1 THEN next_at ELSE ? END,
          last_code = CASE WHEN repair = 1 THEN last_code ELSE NULL END,
          retry_window_ms = CASE WHEN repair = 1 THEN retry_window_ms ELSE NULL END,
          transient_failures = CASE WHEN repair = 1 THEN transient_failures ELSE 0 END,
          rejection_failures = CASE WHEN repair = 1 THEN rejection_failures ELSE 0 END
        WHERE account_id = ? AND op = ?
          AND (repair = 0 OR accepted_seq IS NOT NULL OR receipt_epoch IS NOT NULL OR replay_order IS NOT NULL)
        """, arguments: [atMs, owner, record.op])
    return true
  }

  /// Removes purged bytes without changing the numbered placeholder.
  func forgetPurgedSyncOperation(_ db: Database, op: String) throws {
    if try hasLiveWrittenSave(db, op: op) {
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = NULL, receipt_epoch = NULL
          WHERE account_id = ? AND op = ? AND kind = 'write'
          """, arguments: [owner, op])
      return
    }
    guard try !hasUnconfirmedWrittenPair(db, place: op) else { return }
    try db.execute(
      sql: "DELETE FROM item_edits WHERE account_id = ? AND op = ?", arguments: [owner, op])
    try db.execute(
      sql: "DELETE FROM meal_memos WHERE account_id = ? AND op = ?", arguments: [owner, op])
    try db.execute(
      sql: """
        UPDATE inbox SET kind = 'purged', raw = NULL, digest = NULL, reason = NULL, applied = 1
        WHERE account_id = ? AND op = ?
        """, arguments: [owner, op])
    for table in ["outbox", "superseded", "retained_changes"] {
      try db.execute(
        sql: "DELETE FROM \(table) WHERE account_id = ? AND op = ?", arguments: [owner, op])
    }
  }

  /// A purged sequence does not identify the item's tombstone.
  func hasLiveWrittenSave(_ db: Database, op: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM items i WHERE i.account_id = ? AND i.save_id = ?
          AND i.method = 'written' AND NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = i.account_id AND r.item_id = i.item_id))
        """, arguments: [owner, op]) == true
  }

  /// A previously seen place is still required by a write without a matching receipt.
  func hasUnconfirmedWrittenPair(_ db: Database, place: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND paired_place_id = ?
          AND kind = 'write' AND receipt_epoch IS NULL AND repair = 0)
        """, arguments: [owner, place]) == true
  }
}
