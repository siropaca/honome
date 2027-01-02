import Foundation
import GRDB
import HONOMEAPI

extension RecordStorage {
  /// Reconciles a confirmed first save with the same draft saved independently on this device.
  /// The sync worker supplies the decoded, authenticated save body.
  public func adoptCompetingSave(_ accepted: SaveRecordBody, atMs: Int64) throws {
    try access { store in
      try store.write { db, _ in try store.adoptCompetingSave(db, accepted: accepted, atMs: atMs) }
    }
  }
}

/// A receiving transaction scoped to the authenticated record account.
public struct RecordReceiveTransaction {
  let store: RecordStore
  public let database: Database
  public var owner: String { store.owner }

  /// Applies adoption alongside the caller's receipts and cursor updates.
  public func adoptCompetingSave(_ accepted: SaveRecordBody, atMs: Int64) throws {
    try store.adoptCompetingSave(database, accepted: accepted, atMs: atMs)
  }

  /// Drops unused place and shop data after the caller removes completed outbound work.
  public func pruneUnusedPlaces() throws {
    try store.pruneUnusedPlaces(database)
  }
}

extension RecordStorage {
  /// Batches receiving work and its cursor changes under one authenticated write transaction.
  public func writeReceiving<T: Sendable>(
    _ body: @Sendable (RecordReceiveTransaction) throws -> T
  ) throws -> T {
    try access { store in
      try store.write { db, _ in try body(.init(store: store, database: db)) }
    }
  }
}

extension RecordStore {
  /// Adopts the first save while isolating a competing choice made for a different meal.
  func adoptCompetingSave(
    _ db: Database, accepted: SaveRecordBody, atMs: Int64, batch: ArrangementProjectionBatch? = nil
  ) throws {
    let item = accepted.item.itemId
    guard accepted.owner == owner else { throw RecordStoreError.wrongSession }
    guard
      let local = try Row.fetchOne(
        db,
        sql: """
          SELECT i.save_id, p.photo_id, f.sha256, f.byte_count
          FROM items i JOIN item_photos p USING (account_id, item_id)
          JOIN photos f USING (account_id, photo_id)
          WHERE i.account_id = ? AND i.item_id = ? AND p.ordinal = 0 AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
          )
          """, arguments: [owner, item])
    else { return }
    let priorSave: String = local["save_id"]
    guard priorSave != accepted.saveId else { return }
    guard local["photo_id"] as String == accepted.photo.photoId,
      local["sha256"] as String == accepted.photo.sha256,
      local["byte_count"] as Int == accepted.photo.byteCount
    else { throw RecordStoreError.invalidOriginal }
    guard
      let bytes = try Data.fetchOne(
        db,
        sql: """
          SELECT body FROM outbox WHERE account_id = ? AND op = ? AND kind = 'save'
          """, arguments: [owner, priorSave])
    else { return }
    let previous = try APICodec.decoder().decode(SaveRecordBody.self, from: bytes)
    let meal = accepted.membership.mealId
    try db.execute(
      sql: "INSERT INTO meals VALUES (?, ?) ON CONFLICT DO NOTHING", arguments: [owner, meal])
    try preserveShownPlace(db, accepted: accepted)
    try archiveCompetingOperation(db, op: priorSave, item: item, adopted: accepted.saveId)
    if let id = previous.pairedPlaceId,
      let data = try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [owner, id])
    {
      let old = try APICodec.decoder().decode(PlaceRecordBody.self, from: data)
      try archiveCompetingOperation(db, op: id, item: item, adopted: accepted.saveId)
      if old.decision.mealId == meal && old.decision.origin == .user {
        try enqueue(
          db, bytes: data, op: id, kind: old.kind, save: old.saveId, meal: meal, atMs: atMs,
          items: liveItemKeys(db, meal: meal) + (previous.membership.mealId == meal ? [] : [item]))
      } else {
        try dropSupersededDecision(db, id: id, moving: item)
      }
    }
    try db.execute(
      sql: """
        UPDATE items SET save_id = ?, saved_at = ?, app_version = ?, build = ?, install_id = ?
        WHERE account_id = ? AND item_id = ?
        """,
      arguments: [
        accepted.saveId, recordMilliseconds(accepted.item.savedAt), accepted.item.appVersion,
        accepted.item.build, accepted.item.installId, owner, item,
      ])
    try db.execute(
      sql: "UPDATE item_photos SET save_id = ? WHERE account_id = ? AND item_id = ?",
      arguments: [accepted.saveId, owner, item])
    try db.execute(
      sql: "DELETE FROM memberships WHERE account_id = ? AND item_id = ?", arguments: [owner, item])
    let m = accepted.membership
    try db.execute(
      sql: """
        INSERT INTO memberships VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, item, m.op, meal, accepted.saveId, m.action.rawValue, m.basis.rawValue,
        m.rule, m.dayKey, m.shownDecisionId, m.choice.rawValue, recordMilliseconds(m.decidedAt),
      ])
    try refreshArrangements(db, items: [item], batch: batch)
    try relinkMealMemoOutbox(db, meal: meal)
    let oldMeal = previous.membership.mealId
    if oldMeal != meal {
      try relinkMealMemoOutbox(db, meal: oldMeal)
      try purgeEmptyMealMemo(db, meal: oldMeal)
    }
    try rebindDependentWork(db, accepted: accepted, previous: previous, atMs: atMs)
    try protectSyncOriginal(db, photo: accepted.photo.photoId)
  }

  /// Drops only a superseded decision with no surviving item or ancestry reference.
  private func dropSupersededDecision(_ db: Database, id: String, moving item: String) throws {
    try db.execute(
      sql: """
        DELETE FROM place_decisions AS d WHERE account_id = ? AND decision_id = ?
        AND NOT EXISTS (SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
          WHERE m.account_id = d.account_id AND m.item_id <> ?
            AND m.shown_decision_id = d.decision_id)
        AND NOT EXISTS (SELECT 1 FROM place_decisions child WHERE child.account_id = d.account_id
          AND child.previous_id = d.decision_id)
        """, arguments: [owner, id, item])
  }

  /// Preserves the viewed decision without claiming that this arrival selected it again.
  func preserveShownPlace(_ db: Database, accepted: SaveRecordBody) throws {
    try preserveShownPlace(db, decision: accepted.shownDecision, shop: accepted.shownShop)
  }

  func preserveShownPlace(
    _ db: Database, decision: SaveRecordBodyShownDecision?, shop: SaveRecordBodyShownShop?
  ) throws {
    if let value = shop {
      let p = value.position
      try db.execute(
        sql: """
          INSERT INTO shops VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT (account_id, shop_id) DO UPDATE SET
            lat = excluded.lat, lon = excluded.lon, accuracy_m = excluded.accuracy_m,
            measured_at = excluded.measured_at, source = excluded.source, reduced = excluded.reduced
          WHERE shops.lat IS NULL AND excluded.lat IS NOT NULL
          """,
        arguments: [
          owner, value.shopId, value.name, recordMilliseconds(value.createdAt),
          value.createdOp, value.saveId, p?.lat, p?.lon, p?.accuracyM,
          p?.measuredAt.map(recordMilliseconds), p?.source.rawValue, p?.reduced,
        ])
    }
    if let d = decision {
      let r = d.region
      try db.execute(
        sql: """
          INSERT INTO place_decisions VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL)
          ON CONFLICT DO NOTHING
          """,
        arguments: [
          owner, d.decisionId, d.mealId, d.saveId, d.kind.rawValue, d.shopId,
          r?.datasetYear, r?.areaCode, r?.level.rawValue, r?.originalName, r?.label,
          r?.dictionaryVersion,
          d.origin.rawValue, d.surface.rawValue, recordMilliseconds(d.selectedAt), d.previousId,
          d.depth,
        ])
    }
  }

  /// Keeps original superseded bytes out of the pending queue.
  func archiveCompetingOperation(
    _ db: Database, op: String, item: String, adopted: String
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO superseded (account_id, op, item_id, body, adopted_save_id)
        SELECT account_id, op, ?, body, ? FROM outbox WHERE account_id = ? AND op = ?
        ON CONFLICT DO NOTHING
        """, arguments: [item, adopted, owner, op])
    try db.execute(
      sql: "DELETE FROM outbox WHERE account_id = ? AND op = ?", arguments: [owner, op])
  }

  /// Moves device-local outcomes to the accepted save and requeues them under new operation IDs.
  private func rebindDependentWork(
    _ db: Database, accepted: SaveRecordBody, previous: SaveRecordBody, atMs: Int64
  ) throws {
    let item = accepted.item.itemId
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, body FROM outbox WHERE account_id = ? AND save_id = ?
        AND kind IN ('locate', 'roll')
        """, arguments: [owner, previous.saveId])
    try db.execute(
      sql: "DELETE FROM item_locations WHERE account_id = ? AND item_id = ?",
      arguments: [owner, item])
    try insertLocation(db, accepted.location)
    var resolved = accepted.location.state != .pending
    for row in rows {
      let data: Data = row["body"]
      try archiveCompetingOperation(db, op: row["op"], item: item, adopted: accepted.saveId)
      if row["kind"] as String == "locate" {
        let old = try APICodec.decoder().decode(LocateRecordBody.self, from: data)
        if let id = old.pairedPlaceId {
          try archiveCompetingOperation(db, op: id, item: item, adopted: accepted.saveId)
          try dropSupersededDecision(db, id: id, moving: item)
        }
        if !resolved {
          let value = old.location
          let fix = try RecordDraftFix(
            state: recordWireCopy(value.state),
            position: value.position.map { p in
              .init(
                point: .init(lat: p.lat, lon: p.lon, accuracyM: p.accuracyM),
                measuredAtMs: p.measuredAt.map(recordMilliseconds),
                source: p.source == .device ? .device : .photo, reduced: p.reduced)
            }, region: value.region.map { try recordWireCopy($0) },
            atMs: value.resolvedAt.map(recordMilliseconds) ?? atMs)
          try insertLateFix(
            db, item: item, save: accepted.saveId, meal: accepted.membership.mealId, fix: fix)
          resolved = true
        }
      } else {
        let old = try APICodec.decoder().decode(RollRecordBody.self, from: data)
        let op = try UUID.recordID(atMs: atMs).recordKey
        let body = RollRecordBody(
          owner: owner, op: op, changedAt: recordDate(atMs),
          photoId: old.photoId, saveId: accepted.saveId, installId: old.installId,
          state: old.state, localId: old.localId, cloudId: old.cloudId, finishedAt: old.finishedAt)
        try db.execute(
          sql: """
            UPDATE roll_results SET op = ?, save_id = ? WHERE account_id = ? AND photo_id = ? AND op = ?
            """, arguments: [op, accepted.saveId, owner, old.photoId, old.op])
        try enqueue(
          db, body: body, op: op, kind: body.kind, save: accepted.saveId,
          meal: accepted.membership.mealId, atMs: atMs, items: [item])
      }
    }
    if !resolved, previous.location.state == .fixed, let p = previous.location.position {
      let fix = RecordDraftFix(
        state: .fixed,
        position: .init(
          point: .init(lat: p.lat, lon: p.lon, accuracyM: p.accuracyM),
          measuredAtMs: p.measuredAt.map(recordMilliseconds),
          source: p.source == .device ? .device : .photo,
          reduced: p.reduced), region: previous.location.region,
        atMs: previous.location.resolvedAt.map(recordMilliseconds) ?? atMs)
      try insertLateFix(
        db, item: item, save: accepted.saveId, meal: accepted.membership.mealId, fix: fix)
      resolved = true
    }
    if resolved {
      try db.execute(
        sql: "DELETE FROM pending_fixes WHERE account_id = ? AND item_id = ?",
        arguments: [owner, item])
    }
  }
}

/// Detaches a place from a superseded item while preserving decision identity and ancestry.
func standalonePlace(_ body: PlaceRecordBody, op newID: String) -> PlaceRecordBody {
  let d = body.decision
  return .init(
    owner: body.owner, op: newID, changedAt: body.changedAt, saveId: nil,
    decision: .init(
      decisionId: newID, mealId: d.mealId, saveId: nil, kind: d.kind,
      shopId: d.shopId, region: d.region, origin: d.origin, surface: d.surface,
      selectedAt: d.selectedAt, previousId: d.previousId, depth: d.depth), shop: body.shop)
}
