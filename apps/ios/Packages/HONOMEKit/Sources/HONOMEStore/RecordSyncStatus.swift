import Foundation
import GRDB
import HONOMEAPI

public enum RecordDaysAvailability: Equatable, Sendable {
  case loading, empty, removed, records
}

/// The sync worker's validated head and completed list read for one server epoch.
public struct RecordSyncReadProgress: Equatable, Sendable {
  public let epoch: String
  public let highestKnownSequence: Int
  public let completedThrough: Int?
  public let missingCheckedThrough: Int?

  public init(
    epoch: String, highestKnownSequence: Int, completedThrough: Int?, missingCheckedThrough: Int?
  ) {
    self.epoch = epoch
    self.highestKnownSequence = highestKnownSequence
    self.completedThrough = completedThrough
    self.missingCheckedThrough = missingCheckedThrough
  }
}

/// One account's counts, local waiting times and persisted receipt state.
public struct RecordSyncStatus: Equatable, Sendable {
  public let restoring: Bool
  public let comparing: Bool
  public let daysAvailability: RecordDaysAvailability
  public let unsentCount: Int
  /// Raw diagnostics retained for existing callers. Presentation uses unreadableItemCount.
  public let heldCount: Int
  public let removedItemIDs: Set<UUID>
  public let totalCount: Int
  public let unsyncedItemCount: Int
  public let removedPendingCount: Int
  public let otherPhonePhotoCount: Int
  public let visibleOtherPhonePhotoCount: Int
  public let unreadableItemCount: Int
  public let hasDraft: Bool
  public let timing: RecordSyncTiming
  // An unresolved first upload can lack enough provenance for an other-phone notice.
  fileprivate let hasUnresolvedFirstUpload: Bool
  fileprivate let checkedEpoch: String?
  fileprivate let cursor: Int
  fileprivate let highestReceipt: Int

  public var isUpToDate: Bool {
    !restoring && unsyncedItemCount == 0 && removedPendingCount == 0
  }

  public func isStalled(atMs: Int64) -> Bool {
    unsyncedItemCount > 0 && timing.isStalled(atMs: atMs)
  }

  /// A missing or stale list proof cannot authorize a device change.
  public func canRecommendDeviceChange(read: RecordSyncReadProgress?) -> Bool {
    guard isUpToDate, totalCount > 0, !hasDraft, timing.expiredAt == nil,
      otherPhonePhotoCount == 0, !hasUnresolvedFirstUpload, unreadableItemCount == 0, !comparing,
      let read, let checkedEpoch, read.epoch == checkedEpoch,
      let completed = read.completedThrough, let checked = read.missingCheckedThrough,
      read.highestKnownSequence >= 0
    else { return false }
    let high = max(read.highestKnownSequence, highestReceipt)
    return high <= checked && checked <= completed && completed <= cursor
  }
}

extension RecordStorage {
  /// Observes one authenticated database snapshot without exposing another account's records.
  public func observeSyncStatus() throws -> AsyncValueObservation<RecordSyncStatus> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.syncStatus(db)
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  /// Reads the same account state immediately for callers which cannot retain an observation.
  public func syncStatus() throws -> RecordSyncStatus {
    try access { store in try store.read { db, _ in try store.syncStatus(db) } }
  }

  /// Releases local delays on a new build or reconnect and corrects a backward device clock.
  public func adjustSyncRetry(atMs: Int64, release: Bool) throws {
    try access { store in
      try store.write { db, owner in
        let prior = try Int.fetchOne(
          db, sql: "SELECT retry_build FROM sync_state WHERE account_id = ?", arguments: [owner])
        let build = store.build?.number
        let upgraded = prior != nil && build != prior
        if let build {
          try db.execute(
            sql: """
              INSERT INTO sync_state (account_id, decoder_version, retry_build) VALUES (?, ?, ?)
              ON CONFLICT (account_id) DO UPDATE SET retry_build = excluded.retry_build
              """, arguments: [owner, syncDecoderVersion, build])
        }
        try db.execute(
          sql: """
            UPDATE outbox SET next_at = ? + retry_window_ms
            WHERE account_id = ? AND receipt_epoch IS NULL
              AND last_code IN ('retryAfter', 'photoRetryAfter') AND retry_window_ms IS NOT NULL AND next_at > ? + retry_window_ms
            """, arguments: [atMs, owner, atMs])
        try db.execute(
          sql: """
            UPDATE outbox SET next_at = ? WHERE account_id = ? AND receipt_epoch IS NULL
            AND coalesce(last_code, '') NOT IN ('retryAfter', 'photoRetryAfter')
            AND (? OR next_at > ? + CASE WHEN last_code IN ('http400', 'http403', 'http404',
              'http409', 'http413', 'http422', 'record_not_found', 'request_mismatch',
              'content_mismatch') THEN 900000 ELSE 360000 END)
            """, arguments: [atMs, owner, release || upgraded, atMs])
      }
    }
  }

  /// Returns future work, including server delays that must survive a reconnect.
  public func nextSyncRetry(after atMs: Int64) throws -> Int64? {
    try access { store in
      try store.read { db, owner in
        if let retryAfter = try store.syncOutboundRetryAfter(db, atMs: atMs) { return retryAfter }
        let mode = try store.syncPosition(db).mode
        return try Int64.fetchOne(
          db,
          sql: """
            SELECT min(next_at) FROM outbox WHERE account_id = ? AND receipt_epoch IS NULL
            AND next_at > ? AND (accepted_seq IS NULL OR (? AND kind = 'remove'))
            AND (NOT ? OR kind = 'remove')
            AND NOT (kind = 'mealMemo' AND coalesce(last_code, '') = 'emptyMeal')
            """, arguments: [owner, atMs, mode == .compare, mode == .compare])
      }
    }
  }
}

extension RecordStore {
  /// Reads counts and account state without decoding stored, already-applied records.
  func syncStatus(_ db: Database) throws -> RecordSyncStatus {
    let state = try Row.fetchOne(
      db, sql: "SELECT * FROM sync_state WHERE account_id = ?", arguments: [owner])
    let epoch: String? = state?["epoch"]
    let cursor: Int = state?["cursor"] ?? 0
    let restoring = !(state?["initial_done"] as Bool? ?? false)
    let comparing = (state?["mode"] as String? ?? "normal") != "normal"
    let checkedEpoch: String? = state?["missing_checked_epoch"]
    let missingCheck: String? = state?["missing_check_id"]
    let timing = RecordSyncTiming(waitSince: state?["wait_since"], expiredAt: state?["expired_at"])
    let counts = try Self.syncWorkCounts(db, owner: owner)
    let total = try Int.fetchOne(db, sql: Self.syncTotalCountSQL, arguments: ["owner": owner]) ?? 0
    let photos = try Row.fetchOne(
      db, sql: Self.syncOtherPhoneCountsSQL, arguments: ["owner": owner])
    let unreadable = try unreadableSyncItemCount(db)
    let ids = try String.fetchAll(
      db, sql: "SELECT item_id FROM removed_items WHERE account_id = ?", arguments: [owner])
    let held =
      try Int.fetchOne(
        db,
        sql: """
          SELECT (SELECT count(*) FROM inbox WHERE account_id = ? AND applied = 0)
            + (SELECT count(*) FROM retained_changes WHERE account_id = ?)
          """, arguments: [owner, owner]) ?? 0
    let highestReceipt =
      try Int.fetchOne(
        db,
        sql: """
          SELECT max(accepted_seq) FROM outbox WHERE account_id = ?
            AND receipt_epoch = ? AND accepted_seq IS NOT NULL
          """, arguments: [owner, epoch]) ?? 0
    let availability: RecordDaysAvailability
    if restoring {
      availability = .loading
    } else if total > 0 {
      availability = .records
    } else if unreadable > 0 {
      availability = .loading
    } else {
      availability = ids.isEmpty ? .empty : .removed
    }
    return .init(
      restoring: restoring, comparing: comparing, daysAvailability: availability,
      unsentCount: counts.itemCount + counts.removalCount, heldCount: held,
      removedItemIDs: Set(ids.compactMap(UUID.init(uuidString:))),
      totalCount: total, unsyncedItemCount: counts.itemCount,
      removedPendingCount: counts.removedCount, otherPhonePhotoCount: photos?["photo_count"] ?? 0,
      visibleOtherPhonePhotoCount: photos?["visible_count"] ?? 0, unreadableItemCount: unreadable,
      hasDraft: try counts.hasHeldMemo || Self.hasSyncDraft(db, owner: owner), timing: timing,
      hasUnresolvedFirstUpload: photos?["unresolved"] ?? false,
      checkedEpoch: checkedEpoch == epoch && missingCheck == nil ? checkedEpoch : nil,
      cursor: cursor, highestReceipt: highestReceipt)
  }

  private func unreadableSyncItemCount(_ db: Database) throws -> Int {
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT op, kind, raw, digest FROM inbox
          WHERE account_id = :owner AND applied = 0 AND reason = 'unknown_kind'
        UNION ALL
        SELECT r.op, r.kind, r.raw, r.digest FROM retained_changes r
          WHERE r.account_id = :owner AND r.reason = 'unknown_kind'
            AND NOT EXISTS (
              SELECT 1 FROM inbox i WHERE i.account_id = r.account_id AND i.op = r.op AND i.applied = 1)
        """, arguments: ["owner": owner])
    var itemIDs: Set<String> = []
    while let row = try rows.next() {
      if let item = unreadableItemID(row) { itemIDs.insert(item) }
    }
    guard !itemIDs.isEmpty else { return 0 }
    let json = String(decoding: try JSONEncoder().encode(Array(itemIDs)), as: UTF8.self)
    let removed =
      try Int.fetchOne(
        db,
        sql: """
          SELECT count(*) FROM removed_items WHERE account_id = ?
            AND item_id IN (SELECT value FROM json_each(?))
          """, arguments: [owner, json]) ?? 0
    return itemIDs.count - removed
  }

  private func unreadableItemID(_ row: Row) -> String? {
    let op: String = row["op"]
    let kind: String = row["kind"]
    guard syncID(op), !kind.isEmpty, !kind.utf8.contains(0),
      let raw: Data = row["raw"], raw.count <= RecordLimits.operationBytes,
      String(data: raw, encoding: .utf8) != nil,
      let digest: String = row["digest"], OriginalPhoto.digest(raw) == digest,
      let header = try? JSONDecoder().decode(UnreadableRecordHeader.self, from: raw),
      header.owner == owner, header.op == op, header.kind == kind,
      let item = header.itemId ?? header.item?.itemId, syncID(item),
      header.item?.itemId.map({ $0 == item }) != false
    else { return nil }
    do {
      _ = try SyncRecordBody(kind: kind, op: op, body: raw, owner: owner)
      return nil
    } catch SyncRecordBody.ReadError.unknownKind {
      return item
    } catch {
      return nil
    }
  }
}

private struct UnreadableRecordHeader: Decodable {
  struct Item: Decodable { let itemId: String? }
  let owner: String
  let op: String
  let kind: String
  let itemId: String?
  let item: Item?
}
