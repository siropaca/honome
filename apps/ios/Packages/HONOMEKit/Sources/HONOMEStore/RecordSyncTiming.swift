import Foundation
import GRDB
import HONOMEDomain

public struct RecordSyncTiming: Equatable, Sendable {
  public let waitSince: Int64?
  public let expiredAt: Int64?
}

extension RecordStorage {
  /// Establishes missing timing from the first local observation and corrects a backward clock.
  public func refreshSyncTiming(atMs: Int64) throws -> RecordSyncTiming {
    try access { store in
      try store.write { db, owner in
        try RecordStore.refreshSyncTiming(db, owner: owner, atMs: atMs)
      }
    }
  }
}

extension SQLiteAccountDatabase {
  package func refreshSyncTiming(expected ticket: SessionTicket, at: Date) throws
    -> RecordSyncTiming
  {
    try queue.write { db in
      try RecordStore.authenticate(db, ticket: ticket)
      return try RecordStore.refreshSyncTiming(
        db, owner: ticket.accountId, atMs: recordMilliseconds(at))
    }
  }
}

extension RecordStore {
  static func ensureSyncState(_ db: Database, owner: String) throws {
    try db.execute(
      sql: """
        INSERT INTO sync_state (account_id, decoder_version) VALUES (?, ?)
        ON CONFLICT (account_id) DO NOTHING
        """, arguments: [owner, syncDecoderVersion])
  }

  static func refreshSyncTiming(
    _ db: Database, owner: String, atMs: Int64, expiring: Bool = false
  ) throws -> RecordSyncTiming {
    try ensureSyncState(db, owner: owner)
    let row = try Row.fetchOne(
      db, sql: "SELECT wait_since, expired_at FROM sync_state WHERE account_id = ?",
      arguments: [owner])
    let previousWait: Int64? = row?["wait_since"]
    let previousExpiry: Int64? = row?["expired_at"]
    let wait: Int64?
    if let previousWait {
      wait = min(previousWait, atMs)
    } else {
      wait = try hasUnconfirmedSyncWork(db, owner: owner) ? atMs : nil
    }
    let expiry = previousExpiry.map { min($0, atMs) } ?? (expiring ? atMs : nil)
    if wait != previousWait || expiry != previousExpiry {
      try db.execute(
        sql: "UPDATE sync_state SET wait_since = ?, expired_at = ? WHERE account_id = ?",
        arguments: [wait, expiry, owner])
    }
    return .init(waitSince: wait, expiredAt: expiry)
  }

  /// Legacy queues give evidence of work, but their timestamps are not evidence of progress.
  private static func hasUnconfirmedSyncWork(_ db: Database, owner: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM outbox
          WHERE account_id = ? AND accepted_seq IS NULL
            AND NOT (kind = 'mealMemo' AND coalesce(last_code, '') = 'emptyMeal')
        ) OR EXISTS (
          SELECT 1 FROM local_photos l JOIN item_photos p USING (account_id, photo_id)
          JOIN memberships m USING (account_id, item_id)
          WHERE l.account_id = ? AND l.needs_upload = 1 AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = p.account_id AND r.item_id = p.item_id
          )
        )
        """, arguments: [owner, owner]) == true
  }
}
