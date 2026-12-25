import Foundation
import GRDB
import HONOMEAPI

extension RecordStorage {
  /// Persists one approved event and discards expired or surplus rows in the same transaction.
  package func enqueueUsage(
    _ event: UsageEventsRequestEventsItem, wall: Int64, elapsed: Int64?, recorder: String,
    revision: Int
  ) throws {
    try accessUsage { store in
      try store.authenticatedWrite { db, owner in
        guard try store.usageConsentMatches(db, recorder: recorder, revision: revision) else {
          return
        }
        let now = try store.advanceUsageClock(db, wall: wall, elapsed: elapsed)
        try db.execute(
          sql: """
            INSERT INTO usage_events (account_id, event_id, name, occurred_at, detail, answer, build, queued_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING
            """,
          arguments: [
            owner, event.eventId, event.name.rawValue, recordMilliseconds(event.occurredAt),
            event.detail?.rawValue, event.answer?.rawValue, event.build, now,
          ])
        try db.execute(
          sql: """
            DELETE FROM usage_events WHERE account_id = ? AND rowid IN (
              SELECT rowid FROM usage_events WHERE account_id = ?
              ORDER BY queued_at DESC, rowid DESC LIMIT -1 OFFSET 500)
            """, arguments: [owner, owner])
      }
    }
  }

  /// Reads a stable batch for the current generation after removing expired rows.
  package func queuedUsage(wall: Int64, elapsed: Int64?, recorder: String, revision: Int) throws
    -> UsageEventsRequest?
  {
    try accessUsage { store in
      try store.authenticatedWrite { db, owner in
        guard try store.usageConsentMatches(db, recorder: recorder, revision: revision) else {
          return nil
        }
        _ = try store.advanceUsageClock(db, wall: wall, elapsed: elapsed)
        let position = try store.syncPosition(db)
        guard position.mode == .normal, position.initialDone, let epoch = position.epoch
        else { return nil }
        let events = try Row.fetchAll(
          db,
          sql: """
            SELECT event_id, name, occurred_at, detail, answer, build FROM usage_events
            WHERE account_id = ? ORDER BY queued_at, rowid LIMIT ?
            """, arguments: [owner, RecordLimits.usageEventsPerRequest]
        ).map { row in
          UsageEventsRequestEventsItem(
            eventId: row["event_id"],
            name: .init(rawValue: row["name"]),
            occurredAt: recordDate(row["occurred_at"]),
            detail: (row["detail"] as String?).map(
              UsageEventsRequestEventsItemDetail.init(rawValue:)),
            answer: (row["answer"] as String?).map(
              UsageEventsRequestEventsItemAnswer.init(rawValue:)),
            build: row["build"])
        }
        guard !events.isEmpty else { return nil }
        return .init(owner: owner, epoch: epoch, events: events)
      }
    }
  }

  /// Removes only the IDs acknowledged by this account and current epoch.
  package func acknowledgeUsage(
    _ response: UsageEventsResponse, request: UsageEventsRequest, recorder: String, revision: Int
  ) throws {
    let ids = response.accepted + response.rejected
    let submitted = Set(request.events.map(\.eventId))
    guard response.owner == request.owner, response.epoch == request.epoch,
      ids.count == submitted.count, Set(ids) == submitted
    else { throw RecordSyncError.invalidReply }
    try accessUsage { store in
      try store.authenticatedWrite { db, owner in
        guard owner == request.owner, try store.syncPosition(db).epoch == request.epoch,
          try store.usageConsentMatches(db, recorder: recorder, revision: revision)
        else {
          throw RecordSyncError.sessionChanged
        }
        for id in ids {
          try db.execute(
            sql: "DELETE FROM usage_events WHERE account_id = ? AND event_id = ?",
            arguments: [owner, id])
        }
      }
    }
  }

  /// Changes the queue gate and discards rows atomically on withdrawal.
  package func updateUsageConsent(
    recorder: String, revision: Int, granted: Bool, discard: Bool
  ) throws {
    try accessUsage { store in
      try store.authenticatedWrite { db, owner in
        try db.execute(
          sql: """
            INSERT INTO usage_consent VALUES (?, ?, ?, ?) ON CONFLICT (account_id)
            DO UPDATE SET recorder = excluded.recorder, revision = excluded.revision,
              granted = excluded.granted
            WHERE usage_consent.recorder <> excluded.recorder OR usage_consent.revision < excluded.revision
            """, arguments: [owner, recorder, revision, granted])
        if discard, db.changesCount == 1 {
          try db.execute(sql: "DELETE FROM usage_events WHERE account_id = ?", arguments: [owner])
        }
      }
    }
  }
}

extension RecordStore {
  /// Rejects work left behind by a consent change or a different recorder.
  fileprivate func usageConsentMatches(_ db: Database, recorder: String, revision: Int) throws
    -> Bool
  {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM usage_consent WHERE account_id = ?
          AND recorder = ? AND revision = ? AND granted = 1)
        """, arguments: [owner, recorder, revision]) == true
  }

  /// Advances a durable age counter using uptime in-process and positive wall time across launches.
  fileprivate func advanceUsageClock(_ db: Database, wall: Int64, elapsed: Int64?) throws -> Int64 {
    let row = try Row.fetchOne(
      db, sql: "SELECT wall_at, elapsed_at FROM usage_clock WHERE account_id = ?",
      arguments: [owner])
    let priorWall: Int64 = row?["wall_at"] ?? wall
    let priorElapsed: Int64 = row?["elapsed_at"] ?? 0
    let now = priorElapsed + min(8 * 86_400_000, max(0, elapsed ?? (wall - priorWall)))
    try db.execute(
      sql: """
        INSERT INTO usage_clock VALUES (?, ?, ?) ON CONFLICT (account_id)
        DO UPDATE SET wall_at = excluded.wall_at, elapsed_at = excluded.elapsed_at
        """, arguments: [owner, wall, now])
    try db.execute(
      sql: "DELETE FROM usage_events WHERE account_id = ? AND queued_at < ?",
      arguments: [owner, now - 7 * 86_400_000])
    return now
  }
}
