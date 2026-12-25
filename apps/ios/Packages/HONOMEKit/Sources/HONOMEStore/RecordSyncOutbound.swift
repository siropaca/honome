import Foundation
import GRDB
import HONOMEAPI

/// A stable set of operations and, for saves, the original required to commit them.
public struct RecordSyncBatch: Sendable {
  public let operations: [RecordsCommitRequestOperationsItem]
  public let prepare: PhotosPrepareRequest?
  public let attempt: Int
}

private struct QueuedSyncOperation {
  let wire: RecordsCommitRequestOperationsItem
  let body: SyncRecordBody
  let nextAt: Int64
  let attempts: Int
  let repair: Bool

  /// Translates the durable operation without normalizing any on-wire bytes.
  init?(_ row: Row, owner: String) {
    let op: String = row["op"]
    let kind: String = row["kind"]
    let data: Data = row["body"]
    guard let text = String(data: data, encoding: .utf8),
      let body = try? SyncRecordBody(kind: kind, op: op, body: data, owner: owner)
    else { return nil }
    self.body = body
    wire = .init(
      op: op, kind: .init(rawValue: kind), body: text, digest: OriginalPhoto.digest(data))
    nextAt = row["next_at"]
    attempts = row["attempts"]
    repair = row["repair"]
  }

  var pairedID: String? {
    switch body {
    case .save(let value): value.pairedPlaceId
    case .locate(let value): value.pairedPlaceId
    default: nil
    }
  }
}

extension RecordStorage {
  /// Schedules removals first, then known replay order, then new work and repairs.
  public func syncOutbound(atMs: Int64, excluding excluded: Set<String>) throws -> [RecordSyncBatch]
  {
    try access { store in
      try store.read { db, _ in try store.syncOutbound(db, atMs: atMs, excluding: excluded) }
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
    _ request: RecordsCommitRequest, until: Int64, code: String
  ) throws {
    try access { store in
      try store.write { db, _ in
        guard try store.syncPosition(db).epoch == request.epoch else { return }
        for operation in request.operations {
          try db.execute(
            sql: """
              UPDATE outbox SET next_at = ?, last_code = ?
              WHERE account_id = ? AND op = ? AND body = ? AND receipt_epoch IS NULL
              """, arguments: [until, code, store.owner, operation.op, Data(operation.body.utf8)])
        }
      }
    }
  }

  /// True while the compare phase still owes a deletion to the current generation.
  public func syncHasCompareRemovals() throws -> Bool {
    try access { store in
      try store.read { db, owner in
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND kind = 'remove' AND receipt_epoch IS NULL)
            """, arguments: [owner]) == true
      }
    }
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
  /// Plans paired operations from their unchanged original bodies and due times.
  func syncOutbound(_ db: Database, atMs: Int64, excluding: Set<String>) throws -> [RecordSyncBatch]
  {
    let position = try syncPosition(db)
    guard let epoch = position.epoch else { return [] }
    let rateLimited = try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND receipt_epoch IS NULL
          AND last_code = 'retryAfter' AND next_at > ?)
        """, arguments: [owner, atMs])
    guard rateLimited == false else { return [] }
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT * FROM outbox WHERE account_id = ? AND receipt_epoch IS NULL
        AND (accepted_seq IS NULL OR (? AND kind = 'remove'))
        AND (NOT ? OR kind = 'remove')
        ORDER BY CASE WHEN kind = 'remove' THEN 0 WHEN repair = 1 THEN 3
          WHEN replay_order IS NOT NULL THEN 1 ELSE 2 END,
          replay_order, CASE kind WHEN 'save' THEN 0 WHEN 'place' THEN 1 ELSE 2 END, enqueued_at, op
        """, arguments: [owner, position.mode == .compare, position.mode == .compare])
    let queue = rows.compactMap { QueuedSyncOperation($0, owner: owner) }
    let byID = Dictionary(uniqueKeysWithValues: queue.map { ($0.wire.op, $0) })
    let paired = Set(queue.compactMap { $0.repair ? nil : $0.pairedID })
    var batches: [RecordSyncBatch] = []
    for operation in queue {
      guard operation.nextAt <= atMs, !paired.contains(operation.wire.op),
        !excluding.contains(operation.wire.op)
      else { continue }
      var wires = [operation.wire]
      if let id = operation.pairedID, !operation.repair {
        if let place = byID[id] {
          guard place.nextAt <= atMs, !excluding.contains(id) else { continue }
          wires.append(place.wire)
        }
      }
      var prepare: PhotosPrepareRequest?
      if case .save(let save) = operation.body {
        prepare = .init(
          owner: owner, epoch: epoch, photoId: save.photo.photoId, saveId: save.saveId,
          itemId: save.item.itemId, sha256: save.photo.sha256, byteCount: save.photo.byteCount,
          mediaType: .init(rawValue: save.photo.mediaType.rawValue))
      }
      batches.append(.init(operations: wires, prepare: prepare, attempt: operation.attempts + 1))
    }
    return batches
  }

  /// Rejects work invalidated by a new session, reset, local deletion, or a competing receipt.
  func checkSyncCommit(_ db: Database, request: RecordsCommitRequest) throws {
    let position = try syncPosition(db)
    guard request.owner == owner, request.epoch == position.epoch else {
      throw RecordSyncError.sessionChanged
    }
    for op in request.operations {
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
