import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

extension RecordStore {
  func arrangementMealLinks(_ db: Database) throws -> MealLinks {
    let rows = try Data.fetchAll(
      db,
      sql: """
        SELECT body FROM arrangements WHERE account_id = ?
          AND json_extract(CAST(body AS TEXT), '$.action') = 'merge'
        """, arguments: [owner])
    return try MealLinks(
      rows.map {
        try APICodec.decoder().decode(ArrangeRecordBody.self, from: $0).validateArrangement()
      })
  }

  /// All live originals shown in the meal, including photos whose lead is in a different meal.
  func arrangementLiveItemKeys(_ db: Database, meal: String) throws -> [String] {
    try String.fetchAll(
      db,
      sql: """
        WITH leads AS MATERIALIZED (
          SELECT m.account_id, m.item_id FROM record_meal_items m
          WHERE m.account_id = ? AND m.meal_id = ? AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = m.account_id AND r.item_id = m.item_id)
        )
        SELECT item_id FROM leads
        UNION ALL
        SELECT a.item_id FROM leads m
        CROSS JOIN arranged_items a ON a.account_id = m.account_id AND a.lead_id = m.item_id
        CROSS JOIN memberships saved ON saved.account_id = a.account_id AND saved.item_id = a.item_id
        WHERE a.item_id <> a.lead_id AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = a.account_id AND r.item_id = a.item_id)
        ORDER BY item_id
        """, arguments: [owner, meal])
  }

  static func displayedMealItemsSQL(account: String, meal: String) -> String {
    """
    SELECT 1 FROM record_meal_items m
    WHERE m.account_id = \(account) AND m.meal_id = \(meal)
      AND NOT EXISTS (SELECT 1 FROM removed_items r
        WHERE r.account_id = m.account_id AND r.item_id = m.item_id)
    """
  }

  func hasDisplayedMealItems(_ db: Database, meal: String) throws -> Bool {
    try Self.hasDisplayedMealItems(db, owner: owner, meal: meal)
  }

  static func hasDisplayedMealItems(_ db: Database, owner: String, meal: String) throws -> Bool {
    try Bool.fetchOne(
      db, sql: "SELECT EXISTS (\(displayedMealItemsSQL(account: "?", meal: "?")))",
      arguments: [owner, meal]) == true
  }

  func displayedPlaceDecision(_ db: Database, meal: String, links: MealLinks? = nil)
    throws -> PlaceRecordBody?
  {
    if let direct = try decisionWinner(db, meal: meal) { return direct }
    let order = try (links ?? arrangementMealLinks(db)).sources(for: meal).placeOrder
    for source in order.dropFirst() {
      if let winner = try decisionWinner(db, meal: source) { return winner }
    }
    return nil
  }

  /// The region of a shop's capture belongs to the original decision, even after a split.
  func shopCaptureRegion(_ db: Database, decision: PlaceRecordBody) throws -> String? {
    guard let shop = decision.shop else { return nil }
    let capture = decision.saveId ?? shop.saveId
    let originalMeal = try String.fetchOne(
      db, sql: "SELECT meal_id FROM place_decisions WHERE account_id = ? AND decision_id = ?",
      arguments: [owner, shop.createdOp])
    return try String.fetchOne(
      db,
      sql: """
        SELECT l.label FROM memberships m JOIN items i USING (account_id, item_id)
        JOIN item_locations l ON l.account_id = i.account_id AND l.item_id = i.item_id
          AND l.save_id = i.save_id
        WHERE i.account_id = ? AND (i.save_id = ? OR m.meal_id = ?) AND l.label IS NOT NULL
        ORDER BY i.save_id IS ? DESC, i.at DESC, i.item_id, l.resolved_at DESC, l.op DESC
        LIMIT 1
        """, arguments: [owner, capture, originalMeal ?? decision.decision.mealId, capture])
  }

  /// Writes the independent choice after the arrangement has created its destination and outbox row.
  func writeArrangementPlace(_ db: Database, change: RecordArrangementWrite) throws {
    let meal: String
    let inherited: RecordMealPlace
    let parent: PlaceRecordBodyDecision?
    switch change.body {
    case .split(let split):
      meal = split.to
      inherited = change.source.place
      parent = nil
    case .merge(let merge):
      guard let other = change.other else { return }
      meal = merge.from
      if let selected = change.selectedPlace {
        inherited = selected == change.source.id ? change.source.place : other.place
        parent = try decisionWinner(db, meal: meal)?.decision
      } else {
        guard try decisionWinner(db, meal: meal) == nil else { return }
        inherited = change.source.place.selection == nil ? other.place : change.source.place
        parent = nil
      }
    default:
      return
    }
    try copyArrangementPlace(
      db, from: inherited, to: meal, parent: parent,
      selected: change.selectedPlace != nil, atMs: change.atMs)
  }

  private func copyArrangementPlace(
    _ db: Database, from inherited: RecordMealPlace, to meal: String,
    parent: PlaceRecordBodyDecision?, selected: Bool, atMs: Int64
  ) throws {
    guard case .decided(let decision, _) = inherited, let place = inherited.selection else {
      return
    }
    let body = try writePlace(
      db, place: place, meal: meal, save: nil, parent: parent,
      automatic: !selected && decision.origin == .auto,
      surface: selected ? .sheet : decision.surface, position: nil, atMs: atMs)
    try enqueue(
      db, body: body, op: body.op, kind: body.kind, save: nil, meal: meal,
      atMs: atMs, items: arrangementLiveItemKeys(db, meal: meal))
  }

  /// Rechecks the received winner after a removal may have emptied the destination on the server.
  func recheckPlaceAfterArrangement(
    _ db: Database, operation: ArrangementOperation, seq: Int, atMs: Int64
  ) throws {
    guard
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM arrangements WHERE account_id = ? AND op = ? AND made_here = 1
            AND json_extract(CAST(body AS TEXT), '$.action') IN ('move', 'merge'))
          """, arguments: [owner, operation.op]) == true
    else { return }
    var links = try arrangementMealLinks(db)
    let meal = links.target(operation.replayMeal)
    guard try hasDisplayedMealItems(db, meal: meal),
      let winner = try decisionWinner(db, meal: meal),
      let raw = try Data.fetchOne(
        db,
        sql: """
          SELECT p.raw FROM inbox p WHERE p.account_id = ? AND p.op = ?
            AND p.kind = 'place' AND p.applied = 1 AND p.raw IS NOT NULL
            AND EXISTS (SELECT 1 FROM inbox r
              WHERE r.account_id = p.account_id AND r.kind = 'remove' AND r.applied = 1
                AND r.seq > p.seq AND r.seq < ?)
            AND NOT EXISTS (SELECT 1 FROM outbox q WHERE q.account_id = p.account_id AND q.op = p.op)
          """, arguments: [owner, winner.op, seq])
    else { return }
    try enqueue(
      db, bytes: raw, op: winner.op, kind: winner.kind, save: winner.saveId, meal: meal,
      atMs: atMs, items: arrangementLiveItemKeys(db, meal: meal))
  }

  /// Both prerequisites survive a restart. Standalone location decisions mark completed copies.
  func reconcileSplitLocations(_ db: Database, save: String? = nil, atMs: Int64) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        WITH splits AS (
          SELECT json_extract(CAST(body AS TEXT), '$.to') AS destination,
            json_extract(CAST(body AS TEXT), '$.pending') AS pending
          FROM arrangements WHERE account_id = ? AND made_here = 1
            AND json_extract(CAST(body AS TEXT), '$.action') = 'split'
        )
        SELECT s.destination, l.* FROM splits s
        JOIN item_locations l ON l.account_id = ? AND l.save_id = s.pending
        JOIN items i ON i.account_id = l.account_id AND i.item_id = l.item_id AND i.save_id = l.save_id
        WHERE (? IS NULL OR l.save_id = ?) AND l.op <> l.save_id
          AND l.state = 'fixed' AND l.label IS NOT NULL
          AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = l.account_id AND r.item_id = l.item_id)
          AND NOT EXISTS (
            SELECT 1 FROM place_decisions p WHERE p.account_id = l.account_id AND p.meal_id = s.destination
              AND (p.origin = 'user' OR (p.origin = 'auto' AND p.surface = 'location' AND p.save_id IS NULL)))
        ORDER BY s.destination, l.resolved_at DESC, l.op DESC
        """, arguments: [owner, owner, save, save])
    guard !rows.isEmpty else { return }
    var links = try arrangementMealLinks(db)
    var completed: Set<String> = []
    for row in rows {
      let meal: String = row["destination"]
      guard completed.insert(meal).inserted, let region = try regionFromRow(row) else { continue }
      let target = links.target(meal)
      guard try displayedPlaceDecision(db, meal: target, links: links)?.decision.origin != .user
      else { continue }
      let items = try arrangementLiveItemKeys(db, meal: target)
      guard !items.isEmpty else { continue }
      let place = try writePlace(
        db, place: .region(region), meal: meal, save: nil,
        parent: nil, automatic: true, surface: .location, position: nil, atMs: atMs)
      try enqueue(
        db, body: place, op: place.op, kind: place.kind, save: nil, meal: meal,
        atMs: atMs, items: items)
    }
  }
}
