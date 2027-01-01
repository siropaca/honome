import Foundation
import GRDB
import HONOMEDomain

public enum RecordSyncElapsed: Equatable, Sendable {
  case days(Int64)
  case weeks(Int64)
  case months(Int64)
}

public struct RecordSyncTiming: Equatable, Sendable {
  public let waitSince: Int64?
  public let expiredAt: Int64?

  private static let dayMs: Int64 = 86_400_000

  public func elapsed(atMs: Int64) -> RecordSyncElapsed? {
    guard let start = expiredAt ?? waitSince else { return nil }
    let days = Self.elapsedDays(since: start, atMs: atMs)
    if days >= 60 { return .months(days / 30) }
    if days >= 7 { return .weeks(days / 7) }
    return .days(days)
  }

  public func nextChange(after atMs: Int64) -> Int64? {
    guard let start = expiredAt ?? waitSince else { return nil }
    let days = Self.elapsedDays(since: start, atMs: atMs)
    let boundary: Int64
    switch days {
    case 60...: boundary = (days / 30 + 1) * 30
    case 7..<60: boundary = min((days / 7 + 1) * 7, 60)
    default: boundary = days + 1
    }
    let (offset, tooFar) = boundary.multipliedReportingOverflow(by: Self.dayMs)
    let (next, overflow) = min(start, atMs).addingReportingOverflow(offset)
    let boundaries = [tooFar || overflow ? nil : next, waitCautionBoundary(after: atMs)]
    return boundaries.compactMap { $0 }.min()
  }

  private func waitCautionBoundary(after atMs: Int64) -> Int64? {
    guard let waitSince, !isStalled(atMs: atMs) else { return nil }
    let (boundary, overflow) = min(waitSince, atMs).addingReportingOverflow(3 * Self.dayMs)
    return overflow ? nil : boundary
  }

  func isStalled(atMs: Int64) -> Bool {
    [expiredAt, waitSince].compactMap { $0 }.contains {
      Self.elapsedDays(since: $0, atMs: atMs) >= 3
    }
  }

  private static func elapsedDays(since start: Int64, atMs: Int64) -> Int64 {
    let (elapsed, overflow) = atMs.subtractingReportingOverflow(min(start, atMs))
    return (overflow ? Int64.max : elapsed) / dayMs
  }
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
    _ db: Database, owner: String, atMs: Int64, expiring: Bool = false,
    startingWork: Bool = false
  ) throws -> RecordSyncTiming {
    try ensureSyncState(db, owner: owner)
    let row = try Row.fetchOne(
      db, sql: "SELECT wait_since, expired_at FROM sync_state WHERE account_id = ?",
      arguments: [owner])
    let previousWait: Int64? = row?["wait_since"]
    let previousExpiry: Int64? = row?["expired_at"]
    if startingWork {
      // A queued body's timestamp may come from an archive or a previous upload attempt.
      if let previousWait { return .init(waitSince: previousWait, expiredAt: previousExpiry) }
      let wait = try nextSyncWait(db, owner: owner, atMs: atMs, previousWait: nil)
      if let wait {
        try db.execute(
          sql: "UPDATE sync_state SET wait_since = ? WHERE account_id = ?",
          arguments: [wait, owner])
      }
      return .init(waitSince: wait, expiredAt: previousExpiry)
    }
    let wait = try nextSyncWait(db, owner: owner, atMs: atMs, previousWait: previousWait)
    let expiry = previousExpiry.map { min($0, atMs) } ?? (expiring ? atMs : nil)
    if wait != previousWait || expiry != previousExpiry {
      try db.execute(
        sql: "UPDATE sync_state SET wait_since = ?, expired_at = ? WHERE account_id = ?",
        arguments: [wait, expiry, owner])
    }
    return .init(waitSince: wait, expiredAt: expiry)
  }

  /// Call after the first verified receipt or original confirmation, in the same transaction.
  /// Replayed receipts, retry attempts and successful PUTs do not establish progress.
  static func recordSyncProgress(_ db: Database, owner: String, atMs: Int64) throws {
    try ensureSyncState(db, owner: owner)
    let wait = try nextSyncWait(db, owner: owner, atMs: atMs, previousWait: nil)
    try db.execute(
      sql: "UPDATE sync_state SET wait_since = ? WHERE account_id = ?",
      arguments: [wait, owner])
  }

  /// A correction or peer removal can discard the last local work without proving delivery.
  func clearSyncWaitIfIdle(_ db: Database) throws {
    guard
      try Bool.fetchOne(
        db, sql: "SELECT wait_since IS NOT NULL FROM sync_state WHERE account_id = ?",
        arguments: [owner]) == true,
      try !Self.hasSyncTimingWork(db, owner: owner)
    else { return }
    try db.execute(
      sql: "UPDATE sync_state SET wait_since = NULL WHERE account_id = ?", arguments: [owner])
  }

  func waitsForSyncOriginal(_ db: Database, photo: String) throws -> Bool {
    try Bool.fetchOne(
      db, sql: "SELECT needs_upload FROM local_photos WHERE account_id = ? AND photo_id = ?",
      arguments: [owner, photo]) == true
  }

  private static func hasSyncTimingWork(_ db: Database, owner: String) throws -> Bool {
    if try hasUnconfirmedSyncWork(db, owner: owner) { return true }
    // An arrangement stays pending even when every linked original has been removed.
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND kind = 'arrange'
          AND receipt_epoch IS NULL AND accepted_seq IS NULL)
        """, arguments: [owner]) == true
  }

  private static func nextSyncWait(
    _ db: Database, owner: String, atMs: Int64, previousWait: Int64?
  ) throws -> Int64? {
    guard try hasSyncTimingWork(db, owner: owner) else { return nil }
    return min(previousWait ?? atMs, atMs)
  }
}
