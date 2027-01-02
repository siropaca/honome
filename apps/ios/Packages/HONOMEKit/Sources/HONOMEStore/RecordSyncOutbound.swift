import Foundation
import GRDB
import HONOMEAPI

/// A stable set of operations and the original required for a repair commit.
public struct RecordSyncBatch: Sendable {
  public let operations: [RecordsCommitRequestOperationsItem]
  public let prepare: PhotosPrepareRequest?
  let recordFirst: Bool
  public let transientFailures: Int

  public let rejectionFailures: Int
  package let editCursor: RecordSyncEditCursor?
}

package struct RecordSyncEditCursor: Sendable {
  let nextAt: Int64
  let enqueuedAt: Int64
  let op: String
}

private struct QueuedSyncOperation {
  let wire: RecordsCommitRequestOperationsItem
  let body: SyncRecordBody
  let nextAt: Int64
  let transientFailures: Int
  let rejectionFailures: Int
  let repair: Bool

  /// Translates the durable operation without normalizing any on-wire bytes.
  init?(_ row: Row, owner: String) {
    let op: String = row["op"]
    let kind: String = row["kind"]
    let data: Data = row["body"]
    guard let text = String(data: data, encoding: .utf8),
      let decoded = try? SyncRecordBody(kind: kind, op: op, body: data, owner: owner)
    else { return nil }
    body = decoded
    wire = .init(
      op: op, kind: .init(rawValue: kind), body: text, digest: OriginalPhoto.digest(data))
    nextAt = row["next_at"]
    transientFailures = row["transient_failures"]
    rejectionFailures = row["rejection_failures"]
    repair = row["repair"]
  }

}

extension RecordStorage {
  /// Schedules removals, other record operations, then edits.
  public func syncOutbound(
    atMs: Int64, excluding excluded: Set<String>, readySaves: Set<String>? = nil
  ) throws -> [RecordSyncBatch] {
    try access { store in
      let ignored = excluded.union(store.database.feelingRounds.excludedOps(ticket: store.ticket))
      return try store.read { db, _ in
        let priority = try store.syncOutbound(
          db, atMs: atMs, excluding: ignored, readySaves: readySaves)
        if !priority.isEmpty { return priority }
        return try store.syncOutboundEdits(db, atMs: atMs, excluding: ignored, limit: 1)
      }
    }
  }

  package func syncOutboundBeforeEdits(
    atMs: Int64, excluding: Set<String>, readySaves: Set<String>?
  ) throws -> [RecordSyncBatch] {
    try access { store in
      try store.read { db, _ in
        try store.syncOutbound(db, atMs: atMs, excluding: excluding, readySaves: readySaves)
      }
    }
  }

  /// Reads one bounded slice instead of selecting and sorting again for each edit sent.
  package func syncOutboundEdits(
    atMs: Int64, limit: Int, after: RecordSyncEditCursor?
  ) throws -> [RecordSyncBatch] {
    try access { store in
      let ignored = store.database.feelingRounds.excludedOps(ticket: store.ticket)
      return try store.read { db, _ in
        try store.syncOutboundEdits(db, atMs: atMs, excluding: ignored, limit: limit, after: after)
      }
    }
  }

  package func syncOutboundIsRateLimited(atMs: Int64) throws -> Bool {
    try access { store in
      try store.read { db, _ in try store.syncOutboundRetryAfter(db, atMs: atMs) != nil }
    }
  }

  /// Records sending before prepare, PUT, or commit can publish anything to the server.
  public func beginSyncCommit(
    _ batch: RecordSyncBatch, epoch: String, atMs: Int64
  ) throws -> RecordsCommitRequest {
    try access { store in
      try store.write { db, _ in
        let request = RecordsCommitRequest(
          owner: store.owner, epoch: epoch, recordFirst: batch.recordFirst ? true : nil,
          operations: batch.operations)
        try store.checkSyncCommit(db, request: request)
        for operation in request.operations {
          try db.execute(
            sql: """
              UPDATE outbox SET attempts = attempts + 1, next_at = max(?, next_at)
              WHERE account_id = ? AND op = ? AND body = ?
              """, arguments: [atMs, store.owner, operation.op, Data(operation.body.utf8)])
        }
        return request
      }
    }
  }

  /// Revalidates a selected batch immediately before its serial metadata commit.
  public func checkSyncCommit(_ request: RecordsCommitRequest) throws {
    try access { store in
      try store.read { db, _ in try store.checkSyncCommit(db, request: request) }
    }
  }

  /// Moves a failed operation's deadline without losing its original request.
  public func deferSyncCommit(
    _ request: RecordsCommitRequest, until: Int64, code: String,
    rejected: Bool, retryWindowMs: Int64?
  ) throws {
    try access { store in
      try store.write { db, _ in
        guard try store.syncPosition(db).epoch == request.epoch else { return }
        for operation in request.operations {
          try db.execute(
            sql: """
              UPDATE outbox SET next_at = ?, last_code = ?, retry_window_ms = ?,
                edit_recheck = CASE WHEN kind = 'edit' AND ? = 'record_not_found'
                  AND edit_recheck = 0 THEN 1 ELSE edit_recheck END,
                transient_failures = min(transient_failures + ?, 1000),
                rejection_failures = min(rejection_failures + ?, 1000)
              WHERE account_id = ? AND op = ? AND body = ? AND receipt_epoch IS NULL
                AND (kind NOT IN (\(PhotoRecord.kindsSQL)) OR repair = ?)
              """,
            arguments: [
              until, code, retryWindowMs, code, !rejected && retryWindowMs == nil ? 1 : 0,
              rejected ? 1 : 0, store.owner, operation.op, Data(operation.body.utf8),
              request.recordFirst != true,
            ])
        }
      }
    }
  }

  /// Checks whether a deletion without backoff still has to be tried before comparison.
  public func syncHasDueRemovals(atMs: Int64) throws -> Bool {
    try access { store in try store.read { db, _ in try store.hasDueSyncRemovals(db, atMs: atMs) } }
  }

  /// Drops a deferred place only if a complete read leaves no way to establish its meal.
  public func finishSyncEmptyMeals() throws {
    try access { store in
      try store.write { db, owner in
        let meals = try String.fetchAll(
          db,
          sql: """
            SELECT DISTINCT meal_id FROM outbox WHERE account_id = ? AND kind = 'place'
              AND last_code = 'emptyMeal' AND meal_id IS NOT NULL
            """, arguments: [owner])
        if !meals.isEmpty {
          var links = try store.arrangementMealLinks(db)
          for meal in meals {
            let target = links.target(meal)
            try db.execute(
              sql: """
                DELETE FROM outbox AS q WHERE q.account_id = :owner AND q.meal_id = :meal
                  AND q.kind = 'place' AND q.last_code = 'emptyMeal'
                  AND NOT EXISTS (SELECT 1 FROM outbox pending
                    WHERE pending.account_id = q.account_id
                      AND pending.meal_id IN (q.meal_id, :target)
                      AND pending.kind IN (\(RecordStore.itemCreationKindsSQL), 'arrange')
                      AND pending.receipt_epoch IS NULL)
                  AND NOT EXISTS (SELECT 1 FROM record_meal_items m
                    WHERE m.account_id = q.account_id AND m.meal_id = :target
                      AND NOT EXISTS (SELECT 1 FROM removed_items r
                        WHERE r.account_id = m.account_id AND r.item_id = m.item_id))
                """, arguments: ["owner": owner, "meal": meal, "target": target])
          }
        }
        try store.pruneUnusedPlaces(db)
      }
    }
  }
}

extension RecordStore {
  /// A failed deletion leaves its local tombstone in effect while other work advances.
  func hasDueSyncRemovals(_ db: Database, atMs: Int64) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND kind = 'remove'
          AND receipt_epoch IS NULL AND next_at <= ?)
        """, arguments: [owner, atMs]) == true
  }

  /// A throttled commit pauses the account's outbound requests, including original repairs.
  func syncOutboundRetryAfter(_ db: Database, atMs: Int64) throws -> Int64? {
    try Int64.fetchOne(
      db,
      sql: """
        SELECT max(next_at) FROM outbox WHERE account_id = ? AND receipt_epoch IS NULL
          AND last_code = 'retryAfter' AND next_at > ?
        """, arguments: [owner, atMs])
  }

  /// Plans paired operations from their unchanged original bodies and due times.
  func syncOutbound(
    _ db: Database, atMs: Int64, excluding: Set<String>, readySaves: Set<String>?
  ) throws -> [RecordSyncBatch] {
    let position = try syncPosition(db)
    guard let epoch = position.epoch, try syncOutboundRetryAfter(db, atMs: atMs) == nil
    else { return [] }
    var ignored = excluding
    while let row = try nextSyncOutboundRow(
      db, atMs: atMs, compare: position.mode == .compare, excluding: ignored,
      readySaves: readySaves
    ) {
      if let readable = QueuedSyncOperation(row, owner: owner) {
        if let paired = readable.body.pairedPlaceID {
          if readable.repair {
            // The server requires the original pair even when a pick only verifies its bytes.
            if case .pick = readable.body {
              if let place = try syncRepairPlace(db, body: readable.body) {
                return [syncBatch(readable, paired: place, epoch: epoch)]
              }
              ignored.insert(readable.wire.op)
              continue
            }
          } else {
            let pair = try Row.fetchOne(
              db,
              sql: "SELECT * FROM outbox WHERE account_id = ? AND op = ? AND receipt_epoch IS NULL",
              arguments: [owner, paired]
            ).flatMap { QueuedSyncOperation($0, owner: owner) }
            if let pair, case .place = pair.body {
              return [syncBatch(readable, paired: pair.wire, epoch: epoch)]
            }
            switch readable.body {
            case .write, .pick:
              ignored.insert(readable.wire.op)
              continue
            default: break
            }
          }
        }
        return [syncBatch(readable, paired: nil, epoch: epoch)]
      }
      // A damaged local operation stays available for recovery and cannot stall other items.
      ignored.insert(row["op"])
    }
    return []
  }

  private func syncBatch(
    _ operation: QueuedSyncOperation, paired: RecordsCommitRequestOperationsItem?, epoch: String
  ) -> RecordSyncBatch {
    var wires = [operation.wire]
    if let paired { wires.append(paired) }
    var prepare: PhotosPrepareRequest?
    let record = operation.body.photoRecord
    if let record, operation.repair {
      prepare = .init(
        owner: owner, epoch: epoch, photoId: record.photo.photoId, saveId: record.saveID,
        itemId: record.itemID, sha256: record.photo.sha256, byteCount: record.photo.byteCount,
        mediaType: .init(rawValue: record.photo.mediaType.rawValue))
    }
    return .init(
      operations: wires, prepare: prepare,
      recordFirst: record != nil && !operation.repair,
      transientFailures: operation.transientFailures,
      rejectionFailures: operation.rejectionFailures, editCursor: nil)
  }

  /// Selects one due root while keeping its dependencies intact.
  private func nextSyncOutboundRow(
    _ db: Database, atMs: Int64, compare: Bool, excluding: Set<String>, readySaves: Set<String>?
  ) throws -> Row? {
    let ignored = String(decoding: try JSONEncoder().encode(Array(excluding)), as: UTF8.self)
    let ready = try readySaves.map {
      String(decoding: try JSONEncoder().encode(Array($0)), as: UTF8.self)
    }
    return try Row.fetchOne(
      db,
      sql: """
        WITH ignored AS (SELECT value FROM json_each(:ignored))
        SELECT q.* FROM outbox AS q INDEXED BY outbox_non_edits
        WHERE q.account_id = :owner AND q.kind NOT IN ('edit', 'mealMemo')
        AND q.receipt_epoch IS NULL AND q.next_at <= :at
        AND (q.accepted_seq IS NULL OR (:compare AND q.kind = 'remove'))
        AND (NOT :compare OR q.kind = 'remove') AND q.op NOT IN ignored
        AND (:ready IS NULL OR q.repair = 0 OR q.kind NOT IN (\(PhotoRecord.kindsSQL))
          OR q.op IN (SELECT value FROM json_each(:ready)))
        AND (q.kind NOT IN ('locate', 'roll') OR NOT EXISTS (
          SELECT 1 FROM outbox s WHERE s.account_id = q.account_id AND s.op = q.save_id
            AND s.kind IN (\(Self.itemCreationKindsSQL), 'attach')
            AND s.repair = 0 AND s.receipt_epoch IS NULL
        ))
        AND (q.kind <> 'attach' OR q.repair = 1 OR \(Self.syncConfirmedItemSQL))
        AND (q.kind <> 'pick' OR q.repair = 1 OR q.paired_place_id IS NOT NULL OR NOT EXISTS (
          SELECT 1 FROM outbox p WHERE p.account_id = q.account_id AND p.kind = 'pick'
            AND p.meal_id = q.meal_id AND p.save_group = q.save_group
            AND p.paired_place_id IS NOT NULL AND p.repair = 0 AND p.receipt_epoch IS NULL
        ))
        AND (q.kind <> 'place' OR (
          \(Self.syncArrangementReceivedSQL)
          AND NOT EXISTS (SELECT 1 FROM outbox primary_op
            WHERE primary_op.account_id = q.account_id AND primary_op.paired_place_id = q.op
              AND primary_op.receipt_epoch IS NULL AND primary_op.repair = 0)
          AND (NOT EXISTS (SELECT 1 FROM memberships m
              WHERE m.account_id = q.account_id AND m.meal_id = q.meal_id)
            OR EXISTS (SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
              WHERE m.account_id = q.account_id AND m.meal_id = q.meal_id AND NOT EXISTS (
                SELECT 1 FROM outbox s WHERE s.account_id = i.account_id AND s.op = i.save_id
                  AND s.kind IN (\(Self.itemCreationKindsSQL)) AND s.repair = 0 AND s.receipt_epoch IS NULL)))))
        AND (q.repair = 1 OR q.paired_place_id IS NULL OR NOT EXISTS (
          SELECT 1 FROM outbox p WHERE p.account_id = q.account_id AND p.op = q.paired_place_id
            AND p.receipt_epoch IS NULL AND (p.next_at > :at OR p.op IN ignored)
        ))
        ORDER BY CASE WHEN q.kind = 'remove' THEN 0 WHEN q.repair = 1 THEN 3
          WHEN q.replay_order IS NOT NULL THEN 1 ELSE 2 END,
          q.replay_order,
          CASE WHEN q.kind IN (\(Self.itemCreationKindsSQL), 'attach') THEN 0
            WHEN q.kind = 'arrange' THEN 1 WHEN q.kind = 'place' THEN 2 ELSE 3 END,
          q.enqueued_at, q.op LIMIT 1
        """,
      arguments: [
        "ignored": ignored, "ready": ready, "owner": owner, "at": atMs, "compare": compare,
      ])
  }

  func syncOutboundEdits(
    _ db: Database, atMs: Int64, excluding: Set<String>, limit: Int,
    after: RecordSyncEditCursor? = nil
  ) throws -> [RecordSyncBatch] {
    let position = try syncPosition(db)
    guard position.epoch != nil, position.mode != .compare,
      try syncOutboundRetryAfter(db, atMs: atMs) == nil
    else { return [] }
    let ignored = String(decoding: try JSONEncoder().encode(Array(excluding)), as: UTF8.self)
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT q.* FROM outbox AS q INDEXED BY outbox_edits_in_order
        WHERE q.account_id = ? AND q.kind IN ('edit', 'mealMemo') AND q.receipt_epoch IS NULL
          AND q.accepted_seq IS NULL AND q.next_at <= ?
          AND (q.next_at, q.enqueued_at, q.op) > (?, ?, ?)
          AND q.op NOT IN (SELECT value FROM json_each(?))
          AND \(Self.syncConfirmedEditSQL)
        ORDER BY q.next_at, q.enqueued_at, q.op
        """,
      arguments: [
        owner, atMs, after?.nextAt ?? Int64.min, after?.enqueuedAt ?? Int64.min,
        after?.op ?? "", ignored,
      ])
    var batches: [RecordSyncBatch] = []
    while batches.count < limit, let row = try rows.next() {
      guard let operation = QueuedSyncOperation(row, owner: owner) else { continue }
      batches.append(
        .init(
          operations: [operation.wire], prepare: nil, recordFirst: false,
          transientFailures: operation.transientFailures,
          rejectionFailures: operation.rejectionFailures,
          editCursor: .init(
            nextAt: operation.nextAt, enqueuedAt: row["enqueued_at"], op: operation.wire.op)))
    }
    return batches
  }

  private static let syncConfirmedEditSQL = """
    ((q.kind = 'mealMemo' AND \(mealMemoValueTypeSQL(body: "q.body")) = 'null')
    OR ((q.kind = 'edit' OR (\(mealMemoValueTypeSQL(body: "q.body")) = 'text'
      AND coalesce(q.last_code, '') <> 'emptyMeal' AND \(syncArrangementReceivedSQL)))
      AND \(syncConfirmedItemSQL)))
    """

  // A deferred arrangement is still unconfirmed, even when it is not due in this pass.
  private static let syncArrangementReceivedSQL = """
    NOT EXISTS (SELECT 1 FROM outbox a WHERE a.account_id = q.account_id
      AND a.meal_id = q.meal_id AND a.kind = 'arrange' AND a.receipt_epoch IS NULL)
    """

  private static let syncConfirmedItemSQL = """
    EXISTS (
      SELECT 1 FROM outbox_items x JOIN items i USING (account_id, item_id)
      JOIN memberships m USING (account_id, item_id)
      JOIN sync_state state ON state.account_id = i.account_id
      WHERE x.account_id = q.account_id AND x.op = q.op AND state.mode <> 'compare'
      AND (EXISTS (
        SELECT 1 FROM inbox r WHERE r.account_id = i.account_id AND r.op = i.save_id
          AND r.kind IN (\(itemCreationKindsSQL)) AND r.applied = 1 AND r.raw IS NOT NULL
      ) OR EXISTS (
        SELECT 1 FROM outbox r WHERE r.account_id = i.account_id AND r.op = i.save_id
          AND r.kind IN (\(itemCreationKindsSQL)) AND r.receipt_epoch = state.epoch
          AND r.accepted_seq IS NOT NULL
      ))
    )
    """

  /// Rejects work invalidated by a new session, reset, local deletion, or a competing receipt.
  func checkSyncCommit(_ db: Database, request: RecordsCommitRequest) throws {
    let position = try syncPosition(db)
    guard request.owner == owner, request.epoch == position.epoch else {
      throw RecordSyncError.sessionChanged
    }
    let excluded = database.feelingRounds.excludedOps(ticket: ticket)
    let repairPlace = try syncRepairPlace(db, request: request)
    for (index, op) in request.operations.enumerated() {
      guard !excluded.contains(op.op) else { throw RecordSyncError.sessionChanged }
      if index == 1, let repairPlace {
        guard op.op == repairPlace.op, op.kind == repairPlace.kind, op.body == repairPlace.body,
          op.digest == repairPlace.digest
        else { throw RecordSyncError.sessionChanged }
        continue
      }
      let current = try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM outbox AS q
            WHERE q.account_id = ? AND q.op = ? AND q.body = ? AND q.receipt_epoch IS NULL
              AND (q.kind NOT IN (\(PhotoRecord.kindsSQL)) OR q.repair = ?)
              AND (q.kind <> 'place' OR NOT ? OR \(Self.syncArrangementReceivedSQL))
              AND (q.kind NOT IN ('edit', 'mealMemo') OR \(Self.syncConfirmedEditSQL))
              AND (q.kind <> 'attach' OR q.repair = 1 OR \(Self.syncConfirmedItemSQL)))
          """,
        arguments: [
          owner, op.op, Data(op.body.utf8), request.recordFirst != true,
          request.operations.count == 1,
        ])
      guard current == true else { throw RecordSyncError.sessionChanged }
    }
  }

  private func syncRepairPlace(
    _ db: Database, request: RecordsCommitRequest
  ) throws -> RecordsCommitRequestOperationsItem? {
    guard request.recordFirst != true, request.operations.count == 2,
      let primary = request.operations.first, primary.kind == .pick,
      let body = try? SyncRecordBody(
        kind: "pick", op: primary.op, body: Data(primary.body.utf8), owner: owner)
    else { return nil }
    guard let place = try syncRepairPlace(db, body: body) else {
      throw RecordSyncError.sessionChanged
    }
    return place
  }

  private func syncRepairPlace(
    _ db: Database, body: SyncRecordBody
  ) throws -> RecordsCommitRequestOperationsItem? {
    guard case .pick(let pick) = body, let pair = pick.pairedPlaceId,
      let raw = try pairedSyncPlaceBytes(
        db, pair: pair, save: pick.op, meal: pick.membership.mealId, requiresDigest: true),
      let text = String(data: raw, encoding: .utf8)
    else { return nil }
    return .init(op: pair, kind: .place, body: text, digest: OriginalPhoto.digest(raw))
  }
}
