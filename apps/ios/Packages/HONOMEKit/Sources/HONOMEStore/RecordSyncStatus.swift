import Foundation
import GRDB

public enum RecordDaysAvailability: Equatable, Sendable {
  case loading, empty, removed, records
}

/// The account-wide receipt state used by the strip, meal sheet and sign-out flow.
public struct RecordSyncStatus: Equatable, Sendable {
  public let restoring: Bool
  public let comparing: Bool
  public let daysAvailability: RecordDaysAvailability
  public let unsentCount: Int
  public let heldCount: Int
  public let removedItemIDs: Set<UUID>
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
            WHERE account_id = ? AND receipt_epoch IS NULL AND last_code = 'retryAfter'
              AND retry_window_ms IS NOT NULL AND next_at > ? + retry_window_ms
            """, arguments: [atMs, owner, atMs])
        try db.execute(
          sql: """
            UPDATE outbox SET next_at = ? WHERE account_id = ? AND receipt_epoch IS NULL
            AND coalesce(last_code, '') <> 'retryAfter'
            AND (? OR next_at > ? + CASE WHEN last_code IN ('http400', 'http403', 'http404',
              'http409', 'http413', 'http422', 'record_not_found', 'request_mismatch') THEN 900000 ELSE 360000 END)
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
  /// Counts distinct pending items and returns only tombstones belonging to the current account.
  func syncStatus(_ db: Database) throws -> RecordSyncStatus {
    let position = try syncPosition(db)
    let ids = try String.fetchAll(
      db, sql: "SELECT item_id FROM removed_items WHERE account_id = ?", arguments: [owner])
    let held =
      try Int.fetchOne(
        db,
        sql: """
          SELECT (SELECT count(*) FROM inbox WHERE account_id = ? AND applied = 0)
            + (SELECT count(*) FROM retained_changes WHERE account_id = ?)
          """, arguments: [owner, owner]) ?? 0
    let hasItems =
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = ?
            AND NOT EXISTS (SELECT 1 FROM removed_items r
              WHERE r.account_id = m.account_id AND r.item_id = m.item_id))
          """, arguments: [owner]) == true
    let availability: RecordDaysAvailability
    if !position.initialDone {
      availability = .loading
    } else if hasItems {
      availability = .records
    } else if held > 0 {
      availability = .loading
    } else {
      availability = ids.isEmpty ? .empty : .removed
    }
    return .init(
      restoring: !position.initialDone, comparing: position.mode != .normal,
      daysAvailability: availability,
      unsentCount: try pendingTimes(db).count, heldCount: held,
      removedItemIDs: Set(ids.compactMap(UUID.init(uuidString:))))
  }
}
