import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

extension RecordStorage {
  /// Completes redacted place recovery once the original operations have been reconciled.
  public func restoreSyncPlaces(atMs: Int64) throws {
    try access { store in
      try store.write { db, _ in try store.restoreSyncPlaces(db, atMs: atMs) }
    }
  }
}

extension RecordStore {
  /// Reopens a pair if the replacement stream already contains its place but lacks its root.
  func restoreQueuedSyncPairs(_ db: Database, atMs: Int64) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, body, meal_id FROM outbox
        WHERE account_id = ? AND kind IN ('write', 'locate', 'pick') AND paired_place_id IS NOT NULL
          AND receipt_epoch IS NULL AND repair = 0
        """, arguments: [owner])
    for row in rows {
      guard let meal: String = row["meal_id"],
        let body = try? SyncRecordBody(
          kind: row["kind"], op: row["op"], body: row["body"], owner: owner),
        let save = body.saveID, let item = body.directItem
      else { continue }
      if case .pick = body {
        guard try liveItemSavedMeal(db, item: item) == meal else { continue }
      } else {
        guard try hasLiveWrittenSave(db, op: save) else { continue }
      }
      _ = try restorePairedSyncPlace(
        db, pair: body.pairedPlaceID, save: save, meal: meal, item: item, atMs: atMs)
    }
  }

  /// Uses the exact wire bytes when available and validates the identity of any rebuilt place.
  func restorePairedSyncPlace(
    _ db: Database, pair: String?, save: String, meal: String, item: String, atMs: Int64
  ) throws -> Bool {
    guard let pair else { return true }
    guard let raw = try pairedSyncPlaceBytes(db, pair: pair, save: save, meal: meal) else {
      return false
    }
    if try Data.fetchOne(
      db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
      arguments: [owner, pair]) == nil
    {
      try enqueue(
        db, bytes: raw, op: pair, kind: "place", save: save, meal: meal, atMs: atMs,
        items: [item])
    } else {
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = NULL, receipt_epoch = NULL,
            next_at = CASE WHEN last_code IN ('retryAfter', 'photoRetryAfter') THEN next_at ELSE ? END,
            last_code = CASE WHEN last_code IN ('retryAfter', 'photoRetryAfter') THEN last_code END
          WHERE account_id = ? AND op = ?
          """, arguments: [atMs, owner, pair])
      try db.execute(
        sql: "INSERT INTO outbox_items VALUES (?, ?, ?) ON CONFLICT DO NOTHING",
        arguments: [owner, pair, item])
    }
    return true
  }

  func pairedSyncPlaceBytes(
    _ db: Database, pair: String, save: String, meal: String, requiresDigest: Bool = false
  ) throws -> Data? {
    let queued = try Data.fetchOne(
      db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
      arguments: [owner, pair])
    let streamed = try Row.fetchOne(
      db, sql: "SELECT raw, digest FROM inbox WHERE account_id = ? AND op = ?",
      arguments: [owner, pair])
    let raw: Data
    if let queued {
      raw = queued
    } else if let streamedRaw: Data = streamed?["raw"] {
      raw = streamedRaw
    } else {
      if requiresDigest, (streamed?["digest"] as String?) == nil { return nil }
      do {
        raw = try APICodec.encoder().encode(readDecision(db, id: pair, meal: meal))
      } catch RecordStoreError.staleRevision {
        return nil
      } catch RecordStoreError.invalidSave {
        return nil
      }
    }
    if queued == nil, let digest: String = streamed?["digest"], OriginalPhoto.digest(raw) != digest
    {
      return nil
    }
    guard let decoded = try? SyncRecordBody(kind: "place", op: pair, body: raw, owner: owner),
      case .place(let place) = decoded, place.saveId == save, place.decision.mealId == meal
    else { return nil }
    return raw
  }

  /// Requests one original entry for each previously redacted shop now used by a live record.
  func requestRedactedSyncShops(_ db: Database, mealTargets: String? = nil) throws {
    try db.execute(
      sql: """
        UPDATE inbox SET restore_requested = 1
        WHERE account_id = :owner AND redacted_shop_id IN (
          SELECT s.shop_id FROM (
            SELECT DISTINCT old.redacted_shop_id FROM inbox old
            WHERE old.account_id = :owner AND old.redacted_shop_id IS NOT NULL
          ) redacted JOIN shops s
            ON s.account_id = :owner AND s.shop_id = redacted.redacted_shop_id
          WHERE s.lat IS NULL
            AND EXISTS (\(Self.liveSyncShopReferenceSQL(shop: "s.shop_id")))
        )
          AND seq = (SELECT min(i.seq) FROM inbox i WHERE i.account_id = :owner
            AND i.redacted_shop_id = inbox.redacted_shop_id)
          AND restore_requested = 0
        """, arguments: ["owner": owner, "mealTargets": mealTargets ?? syncShopMealTargets(db)])
  }

  /// Rejects a late reply if the last live reference was removed while it was in flight.
  func hasLiveSyncShopReference(_ db: Database, shop: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (\(Self.liveSyncShopReferenceSQL(shop: ":shop")))
        """, arguments: ["owner": owner, "shop": shop, "mealTargets": syncShopMealTargets(db)])
      == true
  }

  /// Keeps a saved choice and the decisions of every source of a displayed meal usable.
  static func liveSyncShopReferenceSQL(shop: String) -> String {
    """
    SELECT 1 FROM place_decisions d
    WHERE d.account_id = :owner AND d.shop_id = \(shop)
      AND (
        EXISTS (SELECT 1 FROM memberships m
          WHERE m.account_id = d.account_id AND m.shown_decision_id = d.decision_id
            AND NOT EXISTS (SELECT 1 FROM removed_items r
              WHERE r.account_id = m.account_id AND r.item_id = m.item_id))
        OR EXISTS (SELECT 1 FROM record_meal_items m
          WHERE m.account_id = d.account_id
            AND m.meal_id = coalesce((SELECT value FROM json_each(:mealTargets)
              WHERE key = d.meal_id), d.meal_id)
            AND NOT EXISTS (SELECT 1 FROM removed_items r
              WHERE r.account_id = m.account_id AND r.item_id = m.item_id))
      )
    """
  }

  func syncShopMealTargets(_ db: Database, links cachedLinks: MealLinks? = nil) throws -> String {
    var links = try cachedLinks ?? arrangementMealLinks(db)
    return String(decoding: try JSONEncoder().encode(links.targets()), as: UTF8.self)
  }

  /// Remembers the previously visible decision whose coordinates removed its replayable body.
  func freezeRedactedSyncPlaces(_ db: Database) throws {
    let candidates = try Row.fetchAll(
      db,
      sql: """
        SELECT d.meal_id, d.decision_id FROM place_decisions d JOIN inbox i ON
          i.account_id = d.account_id AND i.op = d.decision_id
        WHERE d.account_id = ? AND i.kind IN ('place', 'purged') AND i.raw IS NULL
        """, arguments: [owner])
    for row in candidates {
      let meal: String = row["meal_id"]
      let id: String = row["decision_id"]
      guard try decisionWinner(db, meal: meal)?.op == id else { continue }
      try db.execute(
        sql: """
          INSERT INTO restore_places VALUES (?, ?, ?) ON CONFLICT (account_id, meal_id)
          DO UPDATE SET decision_id = excluded.decision_id
          """, arguments: [owner, meal, id])
    }
  }

  /// Recovers a missing place only when the new winning choice is an ancestor or absent.
  func restoreSyncPlaces(_ db: Database, atMs: Int64) throws {
    let position = try syncPosition(db)
    guard position.mode == .normal else { return }
    let rows = try Row.fetchAll(
      db, sql: "SELECT meal_id, decision_id FROM restore_places WHERE account_id = ?",
      arguments: [owner])
    guard !rows.isEmpty else { return }
    var links = try arrangementMealLinks(db)
    for row in rows {
      let meal: String = row["meal_id"]
      let id: String = row["decision_id"]
      let items = try arrangementLiveItemKeys(db, meal: links.target(meal))
      guard !items.isEmpty else { continue }
      let old = try readDecision(db, id: id, meal: meal)
      let facts = try Row.fetchAll(
        db,
        sql: """
          SELECT d.*, d.seq IS NOT NULL OR EXISTS (
            SELECT 1 FROM inbox i WHERE i.account_id = d.account_id
              AND i.kind IN (\(Self.itemCreationKindsSQL)) AND i.applied = 1
              AND i.shown_decision_id = d.decision_id
          ) AS confirmed
          FROM place_decisions d WHERE d.account_id = ? AND d.meal_id = ?
          """, arguments: [owner, meal])
      let current = facts.filter { $0["confirmed"] as Bool }.compactMap(decisionOrder)
      let winner = winningPlace(mealID: meal, decisions: current)
      if let winner {
        let found = try readDecision(db, id: winner, meal: meal)
        guard found.op != old.op, !sameSyncPlace(old.decision, found.decision),
          isSyncAncestor(winner, of: old.op, rows: facts)
        else {
          try deleteSyncPlaceCandidate(db, meal: meal)
          continue
        }
      }
      let op = try UUID.recordID(atMs: atMs).recordKey
      let now = recordDate(atMs)
      let d = old.decision
      let origin: PlaceRecordBodyDecisionOrigin = d.origin == .auto && winner == nil ? .auto : .user
      let currentDepth = current.first(where: { $0.id == winner })?.depth ?? 0
      guard currentDepth < syncMaxNumber else { continue }
      let value = PlaceRecordBody(
        owner: owner, op: op, changedAt: now, saveId: nil,
        decision: .init(
          decisionId: op, mealId: meal, saveId: nil, kind: d.kind, shopId: d.shopId,
          region: d.region, origin: origin, surface: d.surface, selectedAt: now,
          previousId: winner, depth: origin == .auto ? 0 : currentDepth + 1),
        shop: old.shop.map {
          .init(
            shopId: $0.shopId, name: $0.name, createdAt: $0.createdAt,
            createdOp: $0.createdOp, saveId: $0.saveId, position: nil)
        })
      try enqueue(
        db, body: value, op: op, kind: value.kind, save: nil, meal: meal, atMs: atMs, items: items)
      try deleteSyncPlaceCandidate(db, meal: meal)
    }
  }

  /// Compares a place by its stable identity across dictionary label changes.
  private func sameSyncPlace(_ a: PlaceRecordBodyDecision, _ b: PlaceRecordBodyDecision) -> Bool {
    a.kind == b.kind && a.shopId == b.shopId && a.region?.areaCode == b.region?.areaCode
      && a.region?.datasetYear == b.region?.datasetYear && a.region?.level == b.region?.level
  }

  /// Confirms ancestry from local history without following a cyclic or missing parent.
  private func isSyncAncestor(_ ancestor: String, of child: String, rows: [Row]) -> Bool {
    let links: [String: String] = Dictionary(
      uniqueKeysWithValues: rows.compactMap { row in
        guard let parent: String = row["previous_id"] else { return nil }
        return (row["decision_id"] as String, parent)
      })
    var visited: Set<String> = [child]
    var cursor = child
    while let parent = links[cursor], visited.insert(parent).inserted {
      if parent == ancestor { return true }
      cursor = parent
    }
    return false
  }

  /// Clears a recovery candidate after it has been evaluated with live membership.
  private func deleteSyncPlaceCandidate(_ db: Database, meal: String) throws {
    try db.execute(
      sql: "DELETE FROM restore_places WHERE account_id = ? AND meal_id = ?",
      arguments: [owner, meal])
  }
}
