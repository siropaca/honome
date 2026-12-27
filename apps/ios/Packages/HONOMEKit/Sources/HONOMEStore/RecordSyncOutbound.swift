import Foundation
import GRDB
import HONOMEAPI

/// A stable set of operations and, for saves, the original required to commit them.
public struct RecordSyncBatch: Sendable {
  public let operations: [RecordsCommitRequestOperationsItem]
  public let prepare: PhotosPrepareRequest?
  public let transientFailures: Int
  public let rejectionFailures: Int
}

private struct QueuedSyncOperation {
  let wire: RecordsCommitRequestOperationsItem
  let body: SyncRecordBody?
  let nextAt: Int64
  let transientFailures: Int
  let rejectionFailures: Int
  let repair: Bool

  /// Translates the durable operation without normalizing any on-wire bytes.
  init?(_ row: Row, owner: String) {
    let op: String = row["op"]
    let kind: String = row["kind"]
    let data: Data = row["body"]
    guard let text = String(data: data, encoding: .utf8) else { return nil }
    if kind == "edit" {
      guard let edit = try? APICodec.decoder().decode(ItemEditOperation.self, from: data),
        edit.owner == owner, edit.op == op, edit.kind == kind,
        edit.name != nil || edit.memo != nil || edit.feeling != nil
      else { return nil }
      body = nil
    } else {
      guard let decoded = try? SyncRecordBody(kind: kind, op: op, body: data, owner: owner)
      else { return nil }
      body = decoded
    }
    wire = .init(
      op: op, kind: .init(rawValue: kind), body: text, digest: OriginalPhoto.digest(data))
    nextAt = row["next_at"]
    transientFailures = row["transient_failures"]
    rejectionFailures = row["rejection_failures"]
    repair = row["repair"]
  }

  var pairedID: String? {
    switch body {
    case .save(let value)?: value.pairedPlaceId
    case .locate(let value)?: value.pairedPlaceId
    default: nil
    }
  }
}

extension RecordStorage {
  /// Schedules removals first, then known replay order, then new work and repairs.
  public func syncOutbound(
    atMs: Int64, excluding excluded: Set<String>, readySaves: Set<String>? = nil,
    includeItemEdits: Bool = true
  ) throws -> [RecordSyncBatch] {
    try access { store in
      let ignored = excluded.union(store.database.feelingRounds.excludedOps(ticket: store.ticket))
      return try store.read { db, _ in
        try store.syncOutbound(
          db, atMs: atMs, excluding: ignored, readySaves: readySaves,
          includeItemEdits: includeItemEdits)
      }
    }
  }

  /// Records sending before prepare, PUT, or commit can publish anything to the server.
  public func beginSyncCommit(
    _ batch: RecordSyncBatch, epoch: String, atMs: Int64
  ) throws -> RecordsCommitRequest {
    try access { store in
      try store.write { db, _ in
        let request = RecordsCommitRequest(
          owner: store.owner, epoch: epoch, operations: batch.operations)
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
                transient_failures = min(transient_failures + ?, 1000),
                rejection_failures = min(rejection_failures + ?, 1000)
              WHERE account_id = ? AND op = ? AND body = ? AND receipt_epoch IS NULL
              """,
            arguments: [
              until, code, retryWindowMs, !rejected && retryWindowMs == nil ? 1 : 0,
              rejected ? 1 : 0, store.owner, operation.op, Data(operation.body.utf8),
            ])
        }
      }
    }
  }

  /// Checks whether a deletion without backoff still has to be tried before comparison.
  public func syncHasDueRemovals(atMs: Int64) throws -> Bool {
    try access { store in try store.read { db, _ in try store.hasDueSyncRemovals(db, atMs: atMs) } }
  }

  /// Drops empty-meal send work only after a complete read and with no pending capture to establish it.
  public func finishSyncEmptyMeals() throws {
    try access { store in
      try store.write { db, owner in
        try db.execute(
          sql: """
            DELETE FROM outbox AS p WHERE p.account_id = ? AND p.kind = 'place'
            AND p.last_code = 'emptyMeal'
            AND NOT EXISTS (SELECT 1 FROM outbox s WHERE s.account_id = p.account_id
              AND s.meal_id = p.meal_id AND s.kind = 'save')
            AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = p.account_id
              AND m.meal_id = p.meal_id)
            """, arguments: [owner])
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

  /// Plans paired operations from their unchanged original bodies and due times.
  func syncOutbound(
    _ db: Database, atMs: Int64, excluding: Set<String>, readySaves: Set<String>?,
    includeItemEdits: Bool = false
  ) throws -> [RecordSyncBatch] {
    let position = try syncPosition(db)
    guard let epoch = position.epoch else { return [] }
    let rateLimited = try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND receipt_epoch IS NULL
          AND last_code = 'retryAfter' AND next_at > ?)
        """, arguments: [owner, atMs])
    guard rateLimited == false else { return [] }
    var ignored = excluding
    var operation: QueuedSyncOperation?
    while let row = try nextSyncOutboundRow(
      db, atMs: atMs, compare: position.mode == .compare, excluding: ignored,
      readySaves: readySaves,
      includeItemEdits: includeItemEdits
    ) {
      if let readable = QueuedSyncOperation(row, owner: owner) {
        operation = readable
        break
      }
      // A damaged local operation stays available for recovery and cannot stall other items.
      ignored.insert(row["op"])
    }
    guard let operation else { return [] }
    var wires = [operation.wire]
    if let paired = operation.pairedID, !operation.repair,
      let row = try Row.fetchOne(
        db,
        sql: "SELECT * FROM outbox WHERE account_id = ? AND op = ? AND receipt_epoch IS NULL",
        arguments: [owner, paired]), let place = QueuedSyncOperation(row, owner: owner)
    {
      wires.append(place.wire)
    }
    var prepare: PhotosPrepareRequest?
    if case .save(let save)? = operation.body {
      prepare = .init(
        owner: owner, epoch: epoch, photoId: save.photo.photoId, saveId: save.saveId,
        itemId: save.item.itemId, sha256: save.photo.sha256, byteCount: save.photo.byteCount,
        mediaType: .init(rawValue: save.photo.mediaType.rawValue))
    }
    return [
      .init(
        operations: wires, prepare: prepare, transientFailures: operation.transientFailures,
        rejectionFailures: operation.rejectionFailures)
    ]
  }

  /// Selects a single eligible root operation without decoding the rest of the queue.
  private func nextSyncOutboundRow(
    _ db: Database, atMs: Int64, compare: Bool, excluding: Set<String>, readySaves: Set<String>?,
    includeItemEdits: Bool
  ) throws -> Row? {
    let ignored = String(decoding: try JSONEncoder().encode(Array(excluding)), as: UTF8.self)
    let ready = try readySaves.map {
      String(decoding: try JSONEncoder().encode(Array($0)), as: UTF8.self)
    }
    return try Row.fetchOne(
      db,
      sql: """
        WITH ignored AS (SELECT value FROM json_each(:ignored))
        SELECT q.* FROM outbox q
        WHERE q.account_id = :owner AND q.receipt_epoch IS NULL AND q.next_at <= :at
        AND (q.accepted_seq IS NULL OR (:compare AND q.kind = 'remove'))
        AND (NOT :compare OR q.kind = 'remove') AND q.op NOT IN ignored
        AND (:edits OR q.kind <> 'edit')
        AND (q.kind <> 'edit' OR NOT EXISTS (
          SELECT 1 FROM outbox_items x JOIN items i USING (account_id, item_id)
          JOIN outbox s ON s.account_id = i.account_id AND s.op = i.save_id
          WHERE x.account_id = q.account_id AND x.op = q.op
            AND s.kind = 'save' AND s.repair = 0 AND s.receipt_epoch IS NULL
        ))
        AND (:ready IS NULL OR q.kind <> 'save' OR q.op IN (SELECT value FROM json_each(:ready)))
        AND (q.kind NOT IN ('locate', 'roll') OR NOT EXISTS (
          SELECT 1 FROM outbox s WHERE s.account_id = q.account_id AND s.op = q.save_id
            AND s.kind = 'save' AND s.repair = 0 AND s.receipt_epoch IS NULL
        ))
        AND (q.kind <> 'place' OR (
          NOT EXISTS (SELECT 1 FROM outbox primary_op
            WHERE primary_op.account_id = q.account_id AND primary_op.paired_place_id = q.op
              AND primary_op.receipt_epoch IS NULL AND primary_op.repair = 0)
          AND (NOT EXISTS (SELECT 1 FROM memberships m
              WHERE m.account_id = q.account_id AND m.meal_id = q.meal_id)
            OR EXISTS (SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
              WHERE m.account_id = q.account_id AND m.meal_id = q.meal_id AND NOT EXISTS (
                SELECT 1 FROM outbox s WHERE s.account_id = i.account_id AND s.op = i.save_id
                  AND s.kind = 'save' AND s.repair = 0 AND s.receipt_epoch IS NULL)))))
        AND (q.repair = 1 OR q.paired_place_id IS NULL OR NOT EXISTS (
          SELECT 1 FROM outbox p WHERE p.account_id = q.account_id AND p.op = q.paired_place_id
            AND p.receipt_epoch IS NULL AND (p.next_at > :at OR p.op IN ignored)
        ))
        ORDER BY CASE WHEN q.kind = 'remove' THEN 0 WHEN q.repair = 1 THEN 3
          WHEN q.replay_order IS NOT NULL THEN 1 ELSE 2 END,
          q.replay_order, CASE q.kind WHEN 'save' THEN 0 WHEN 'place' THEN 1 ELSE 2 END,
          q.enqueued_at, q.op LIMIT 1
        """,
      arguments: [
        "ignored": ignored, "ready": ready, "owner": owner, "at": atMs, "compare": compare,
        "edits": includeItemEdits,
      ])
  }

  /// Rejects work invalidated by a new session, reset, local deletion, or a competing receipt.
  func checkSyncCommit(_ db: Database, request: RecordsCommitRequest) throws {
    let position = try syncPosition(db)
    guard request.owner == owner, request.epoch == position.epoch else {
      throw RecordSyncError.sessionChanged
    }
    for op in request.operations {
      guard op.kind.rawValue != "edit" else { throw RecordSyncError.invalidBody }
      let current = try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM outbox WHERE account_id = ? AND op = ? AND body = ? AND receipt_epoch IS NULL)
          """, arguments: [owner, op.op, Data(op.body.utf8)])
      guard current == true else { throw RecordSyncError.sessionChanged }
    }
  }
}
