import Foundation
import GRDB
import HONOMEAPI

extension RecordStorage {
  /// Persists one approved event and discards expired or surplus rows in the same transaction.
  package func enqueueUsage(
    _ event: UsageEventsRequestEventsItem, wall: Int64, uptimeMs: Int64?, recorder: String,
    revision: Int
  ) throws {
    try accessUsage { store in
      try store.authenticatedWrite { db, owner in
        guard try store.usageConsentMatches(db, recorder: recorder, revision: revision) else {
          return
        }
        try store.insertUsageEvents(
          db, events: [event], wall: wall, uptimeMs: uptimeMs, recorder: recorder)
      }
    }
  }

  /// Reads a stable batch for the current generation after removing expired rows.
  package func queuedUsage(wall: Int64, uptimeMs: Int64?, recorder: String, revision: Int) throws
    -> UsageEventsRequest?
  {
    try accessUsage { store in
      try store.authenticatedWrite { db, owner in
        guard try store.usageConsentMatches(db, recorder: recorder, revision: revision) else {
          return nil
        }
        _ = try store.advanceUsageClock(db, wall: wall, uptimeMs: uptimeMs, recorder: recorder)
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

  /// Measures age from the last committed monotonic sample for this recorder.
  fileprivate func advanceUsageClock(
    _ db: Database, wall: Int64, uptimeMs: Int64?, recorder: String
  ) throws -> Int64 {
    let row = try Row.fetchOne(
      db,
      sql:
        "SELECT wall_at, elapsed_at, clock_recorder, uptime_ms FROM usage_clock WHERE account_id = ?",
      arguments: [owner])
    let priorWall: Int64 = row?["wall_at"] ?? wall
    let priorElapsed: Int64 = row?["elapsed_at"] ?? 0
    let priorRecorder: String? = row?["clock_recorder"]
    let priorSample: Int64? = row?["uptime_ms"]
    let elapsed: Int64
    if priorRecorder == recorder, let priorSample, let uptimeMs {
      guard uptimeMs >= priorSample else { return priorElapsed }
      elapsed = uptimeMs - priorSample
    } else {
      elapsed = wall - priorWall
    }
    let now = priorElapsed + min(8 * 86_400_000, max(0, elapsed))
    try db.execute(
      sql: """
        INSERT INTO usage_clock (account_id, wall_at, elapsed_at, clock_recorder, uptime_ms)
        VALUES (?, ?, ?, ?, ?) ON CONFLICT (account_id)
        DO UPDATE SET wall_at = excluded.wall_at, elapsed_at = excluded.elapsed_at,
          clock_recorder = excluded.clock_recorder, uptime_ms = excluded.uptime_ms
        """, arguments: [owner, wall, now, recorder, uptimeMs])
    try db.execute(
      sql: "DELETE FROM usage_events WHERE account_id = ? AND queued_at < ?",
      arguments: [owner, now - 7 * 86_400_000])
    return now
  }

}

/// The verified development recorder and its clock sample for one local edit action.
public struct RecordEditUsageConsent: Sendable {
  fileprivate let recorder: String
  fileprivate let revision: Int
  fileprivate let wall: Int64
  fileprivate let uptimeMs: Int64?

  package init(recorder: String, revision: Int, wall: Int64, uptimeMs: Int64?) {
    self.recorder = recorder
    self.revision = revision
    self.wall = wall
    self.uptimeMs = uptimeMs
  }
}

enum RecordFeelingUsageSurface {
  case card, askedCard, askedPhoto
  case photo(RecordFeelingSurface)

  var detail: UsageEventsRequestEventsItemDetail {
    switch self {
    case .card: .card
    case .askedCard: .askedCard
    case .askedPhoto: .askedPhoto
    case .photo(.underPhoto): .underPhoto
    case .photo(.reviewPhoto): .reviewPhoto
    }
  }
}

enum RecordEditUsageEvent {
  case writeSave(added: Bool)
  case pickSave(added: Bool)
  case nameSet, mealMemoSet, mealMemoCleared
  case mealSplit, dishMove, mealMerge, dishPair, dishApart
  case askShown, askOpened, askAnswered
  case feelingSet(RecordFeelingUsageSurface)
  case feelingCleared(RecordFeelingUsageSurface)

  var name: UsageEventsRequestEventsItemName {
    switch self {
    case .writeSave: .writeSave
    case .pickSave: .pickSave
    case .nameSet: .nameSet
    case .mealSplit: .mealSplit
    case .dishMove: .dishMove
    case .mealMerge: .mealMerge
    case .dishPair: .dishPair
    case .dishApart: .dishApart
    case .mealMemoSet: .mealMemoSet
    case .mealMemoCleared: .mealMemoCleared
    case .askShown: .askShown
    case .askOpened: .askOpened
    case .askAnswered: .askAnswered
    case .feelingSet: .feelingSet
    case .feelingCleared: .feelingCleared
    }
  }

  var detail: UsageEventsRequestEventsItemDetail? {
    switch self {
    case .writeSave(let added), .pickSave(let added): return added ? .added : nil
    case .feelingSet(let surface), .feelingCleared(let surface): return surface.detail
    default: return nil
    }
  }
}

private enum EditUsageFailure: Error { case transactionAborted }

extension RecordStore {
  /// Retries without optional usage data if SQLite canceled the whole transaction while queuing it.
  func writeWithEditUsage<T>(
    _ consent: RecordEditUsageConsent?, _ body: (Database, RecordEditUsageConsent?) throws -> T
  ) throws -> T {
    do {
      return try write { db, _ in try body(db, consent) }
    } catch EditUsageFailure.transactionAborted {
      return try write { db, _ in try body(db, nil) }
    }
  }

  /// Enqueues approved events inside the record write, rolling back optional usage on failure.
  func recordEditUsage(
    _ db: Database, events: [RecordEditUsageEvent], atMs: Int64, consent: RecordEditUsageConsent?,
    mustCommit: Bool = false
  ) throws {
    guard let consent, let build, !events.isEmpty else { return }
    do {
      try db.inSavepoint {
        guard try usageConsentMatches(db, recorder: consent.recorder, revision: consent.revision)
        else { return .commit }
        let rows = try events.map {
          try UsageEventsRequestEventsItem(
            eventId: UUID.recordID(atMs: atMs).recordKey, name: $0.name,
            occurredAt: recordDate(atMs), detail: $0.detail, answer: nil, build: build.number)
        }
        try insertUsageEvents(
          db, events: rows, wall: consent.wall, uptimeMs: consent.uptimeMs,
          recorder: consent.recorder)
        return .commit
      }
    } catch {
      if mustCommit { throw error }
      if !db.isInsideTransaction { throw EditUsageFailure.transactionAborted }
    }
  }

  fileprivate func insertUsageEvents(
    _ db: Database, events: [UsageEventsRequestEventsItem], wall: Int64, uptimeMs: Int64?,
    recorder: String
  ) throws {
    let now = try advanceUsageClock(db, wall: wall, uptimeMs: uptimeMs, recorder: recorder)
    for event in events {
      if case .unknown = event.name { continue }
      if case .some(.unknown) = event.detail { continue }
      if case .some(.unknown) = event.answer { continue }
      try db.execute(
        sql: """
          INSERT INTO usage_events (account_id, event_id, name, occurred_at, detail, answer, build, queued_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING
          """,
        arguments: [
          owner, event.eventId, event.name.rawValue, recordMilliseconds(event.occurredAt),
          event.detail?.rawValue, event.answer?.rawValue, event.build, now,
        ])
    }
    try db.execute(
      sql: """
        DELETE FROM usage_events WHERE account_id = ? AND rowid IN (
          SELECT rowid FROM usage_events WHERE account_id = ?
          ORDER BY queued_at DESC, rowid DESC LIMIT -1 OFFSET 500)
        """, arguments: [owner, owner])
  }
}
