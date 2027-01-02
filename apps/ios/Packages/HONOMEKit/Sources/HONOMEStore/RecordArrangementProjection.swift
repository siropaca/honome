import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

/// Photo history can link items across meals. Merge history can link meals across old IDs.
struct ArrangementHistory {
  private(set) var operations: [ArrangementOperation] = []
  private var byItem: [String: [Int]] = [:]
  private var mergesByMeal: [String: [Int]] = [:]
  private var merges: [ArrangementOperation] = []
  private var assignmentsByMeal: [String: [Int]] = [:]

  init(_ operations: [ArrangementOperation]) {
    for operation in operations { append(operation) }
  }

  mutating func append(_ operation: ArrangementOperation) {
    let index = operations.count
    operations.append(operation)
    for item in operation.itemKeys { byItem[item, default: []].append(index) }
    if case .merge = operation.action {
      merges.append(operation)
      for meal in operation.mergeMeals { mergesByMeal[meal, default: []].append(index) }
    }
    if let meal = operation.assignment { assignmentsByMeal[meal, default: []].append(index) }
  }

  func pairComponent(_ items: Set<String>) -> Set<String> {
    var keys = items
    var pending = Array(items)
    var visitedPairs: Set<Int> = []
    while let item = pending.popLast() {
      for index in byItem[item] ?? [] {
        guard case .pair(let members, _, _) = operations[index].action,
          visitedPairs.insert(index).inserted
        else { continue }
        for key in members where keys.insert(key).inserted {
          pending.append(key)
        }
      }
    }
    return keys
  }

  func mealComponent(_ meals: Set<String>) -> Set<String> {
    var keys = meals
    var pending = Array(meals)
    while let meal = pending.popLast() {
      for index in mergesByMeal[meal] ?? [] {
        for key in operations[index].mergeMeals where keys.insert(key).inserted {
          pending.append(key)
        }
      }
    }
    return keys
  }

  func relevantOperations(items: Set<String>, meals: Set<String>) -> [ArrangementOperation] {
    let touched = Set(items.flatMap { byItem[$0] ?? [] }).map { operations[$0] }
    let roots = mealComponent(meals.union(touched.compactMap(\.assignment)))
    let merges = Set(roots.flatMap { mergesByMeal[$0] ?? [] }).map { operations[$0] }
    return touched + merges
  }

  func mealLinks() -> MealLinks { MealLinks(merges) }

  func assignedItems(in meals: Set<String>) -> [String] {
    meals.flatMap { meal in
      (assignmentsByMeal[meal] ?? []).flatMap { operations[$0].itemKeys }
    }
  }
}

/// The decoded history for one inbox application. Each entry still updates the overlay in order.
final class ArrangementProjectionBatch {
  var history: ArrangementHistory?
}

extension RecordStore {
  /// Records exact validated bytes and updates their projection within the caller's transaction.
  func projectArrangement(
    _ db: Database, operation: ArrangementOperation, raw: Data, madeHere: Bool,
    batch: ArrangementProjectionBatch? = nil
  ) throws {
    if let batch { _ = try arrangementHistory(db, batch: batch) }
    try db.execute(
      sql: """
        INSERT INTO arrangements (account_id, op, changed_at, body, made_here) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT (account_id, op) DO NOTHING
        """, arguments: [owner, operation.op, operation.changedAt, raw, madeHere])
    if db.changesCount == 0 {
      let previous = try Data.fetchOne(
        db, sql: "SELECT body FROM arrangements WHERE account_id = ? AND op = ?",
        arguments: [owner, operation.op])
      guard previous == raw else { throw RecordSyncError.invalidBody }
      return
    }
    if let destination = operation.assignment {
      try db.execute(
        sql: "INSERT INTO meals VALUES (?, ?) ON CONFLICT DO NOTHING",
        arguments: [owner, destination])
    }
    batch?.history?.append(operation)
    try refreshArrangements(
      db, items: Set(operation.itemKeys), merging: Set(operation.mergeMeals), batch: batch)
  }

  /// Runs after source rows have changed. Unrelated items are never loaded or rewritten.
  func refreshArrangements(
    _ db: Database, items: Set<String>, merging meals: Set<String> = [],
    batch: ArrangementProjectionBatch? = nil
  ) throws {
    let history = try arrangementHistory(db, batch: batch)
    guard !history.operations.isEmpty else { return }
    try updateArrangementRows(db, items: items, merging: meals, history: history)
  }

  /// Orders a new operation after the history it is about to change.
  func arrangementChangedAt(
    _ db: Database, items: Set<String>, meals: Set<String>, now: Int64
  ) throws -> Int64 {
    let history = try arrangementHistory(db)
    let related = history.pairComponent(items)
    let operationTime = history.relevantOperations(items: related, meals: meals)
      .map(\.changedAt).max()
    let editTime = try Int64.fetchOne(
      db,
      sql: """
        SELECT max(e.changed_at) FROM json_each(?) AS keys
        CROSS JOIN item_edits e ON e.account_id = ? AND e.item_id = keys.value
        """, arguments: [arrangementKeys(items), owner])
    return try nextItemEditChangedAt(nowMs: now, observedChangedAt: [operationTime, editTime])
  }

  /// Re-derives the overlay from the durable operations and saved originals after a stream reset.
  func rebuildArrangedItems(_ db: Database) throws {
    let history = try arrangementHistory(db)
    try db.execute(sql: "DELETE FROM arranged_items WHERE account_id = ?", arguments: [owner])
    guard !history.operations.isEmpty else { return }
    try updateArrangementRows(
      db, items: Set(history.operations.flatMap(\.itemKeys)),
      merging: Set(history.operations.flatMap(\.mergeMeals)), history: history)
  }

  /// Resolves absorbed meal IDs even after every item in their meal has been removed.
  static func arrangementMealTargets(_ db: Database, owner: String) throws -> [String: String] {
    let rows = try Data.fetchAll(
      db,
      sql: """
        SELECT body FROM arrangements WHERE account_id = ?
          AND json_extract(CAST(body AS TEXT), '$.action') = 'merge'
        """, arguments: [owner])
    return try resolveRecordArrangements(
      saves: [], photos: [], arrangements: decodeArrangements(rows), edits: []
    ).mealTargets
  }

  /// Reconnects replayed operations to their original items, including saves at absorbed IDs.
  func arrangementReplayItems(_ db: Database, operation: ArrangementOperation) throws -> [String] {
    let keys: Set<String>
    if operation.mergeMeals.isEmpty {
      keys = Set(operation.itemKeys)
    } else {
      let history = try arrangementHistory(db, through: operation)
      let meals = history.mealComponent(Set(operation.mergeMeals))
      let candidates = try arrangementMealItems(db, meals: meals, history: history)
      let saves = try arrangementSaves(db, items: candidates)
      let result = resolveRecordArrangements(
        saves: saves.all, photos: [],
        arrangements: history.relevantOperations(items: candidates, meals: meals),
        edits: [], removed: saves.removed)
      keys = Set(result.memberships.filter { meals.contains($0.value) }.keys)
    }
    return try String.fetchAll(
      db,
      sql: """
        SELECT i.item_id FROM json_each(?) AS keys
        CROSS JOIN items i ON i.account_id = ? AND i.item_id = keys.value
        WHERE NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        ORDER BY i.at, i.item_id
        """, arguments: [arrangementKeys(keys), owner])
  }

  /// Resolves the displayed fields for the requested leads using only their pair history.
  func arrangedDishes(_ db: Database, leads: [String]) throws -> [String: ArrangedDish] {
    guard !leads.isEmpty else { return [:] }
    let operations = try arrangementPairHistory(db, leads: leads)
    let history = ArrangementHistory(operations)
    let requested = Set(leads)
    let items = history.pairComponent(requested)
      .intersection(Set(history.operations.flatMap(\.itemKeys)))
    guard !items.isEmpty else { return [:] }
    let saves = try arrangementSaves(db, items: items)
    let edits = try arrangementEdits(db, items: Set(saves.live.map(\.itemId)))
    let result = resolveRecordArrangements(
      saves: saves.all, photos: try arrangementPhotos(db, items: Set(saves.live.map(\.itemId))),
      arrangements: history.operations, edits: edits, removed: saves.removed)
    return Dictionary(
      uniqueKeysWithValues: result.dishes.compactMap { dish in
        guard let lead = dish.members.first?.itemId, requested.contains(lead), dish.pairOp != nil
        else { return nil }
        return (lead, dish)
      })
  }

  func arrangementHistory(
    _ db: Database, through operation: ArrangementOperation? = nil,
    batch: ArrangementProjectionBatch? = nil
  ) throws -> ArrangementHistory {
    if let history = batch?.history { return history }
    let rows = try Data.fetchAll(
      db,
      sql: """
        SELECT body FROM arrangements WHERE account_id = ?
          AND (? IS NULL OR (changed_at, op) <= (?, ?))
        """, arguments: [owner, operation?.op, operation?.changedAt, operation?.op])
    let history = ArrangementHistory(try Self.decodeArrangements(rows))
    batch?.history = history
    return history
  }

  /// Reads the connected pair history without loading the owner's meal changes or other groups.
  private func arrangementPairHistory(_ db: Database, leads: [String]) throws
    -> [ArrangementOperation]
  {
    let rows = try Data.fetchAll(
      db,
      sql: """
        WITH RECURSIVE history(op, raw, body, action) AS MATERIALIZED (
          SELECT op, body, CAST(body AS TEXT), json_extract(CAST(body AS TEXT), '$.action')
          FROM arrangements WHERE account_id = ?
        ), members(op, item, first, action) AS MATERIALIZED (
          SELECT h.op, x.value, json_extract(h.body, '$.items[0]'), h.action
          FROM history h CROSS JOIN json_each(h.body, '$.items') x
          WHERE h.action IN ('pair', 'apart')
        ), edges(item, neighbor) AS MATERIALIZED (
          SELECT item, first FROM members WHERE action = 'pair' AND item <> first
          UNION ALL
          SELECT first, item FROM members WHERE action = 'pair' AND item <> first
        ), relatives(item) AS (
          SELECT value FROM json_each(?)
          UNION
          SELECT e.neighbor FROM relatives r JOIN edges e USING (item)
        )
        SELECT h.raw FROM history h WHERE h.op IN (
          SELECT m.op FROM relatives r JOIN members m USING (item))
        """, arguments: [owner, arrangementKeys(leads)])
    return try Self.decodeArrangements(rows)
  }

  private static func decodeArrangements(_ rows: [Data]) throws -> [ArrangementOperation] {
    let decoder = APICodec.decoder()
    return try rows.map {
      ArrangementOperation(try decoder.decode(ArrangeRecordBody.self, from: $0))
    }
  }

  private func arrangementMealItems(
    _ db: Database, meals: Set<String>, history: ArrangementHistory
  ) throws -> Set<String> {
    guard !meals.isEmpty else { return [] }
    let saved = try String.fetchAll(
      db,
      sql: """
        SELECT m.item_id FROM json_each(?) AS keys
        CROSS JOIN memberships m ON m.account_id = ? AND m.meal_id = keys.value
        """, arguments: [arrangementKeys(meals), owner])
    return Set(saved + history.assignedItems(in: meals))
  }

  private func updateArrangementRows(
    _ db: Database, items: Set<String>, merging meals: Set<String>, history: ArrangementHistory
  ) throws {
    let mergeItems = try arrangementMealItems(
      db, meals: history.mealComponent(meals), history: history)
    let keys = history.pairComponent(items.union(mergeItems))
    guard !keys.isEmpty else { return }
    let saves = try arrangementSaves(db, items: keys)
    let operations = history.relevantOperations(items: keys, meals: Set(saves.live.map(\.mealId)))
    let result = resolveRecordArrangements(
      saves: saves.all, photos: [], arrangements: operations, edits: [], removed: saves.removed)
    let baseMeals = Dictionary(uniqueKeysWithValues: saves.live.map { ($0.itemId, $0.mealId) })
    var overlaid: Set<String> = []
    for dish in result.dishes {
      guard let lead = dish.members.first?.itemId else { continue }
      for member in dish.members {
        let item = member.itemId
        guard let meal = result.memberships[item],
          meal != baseMeals[item] || item != lead || dish.pairOp != nil
        else { continue }
        overlaid.insert(item)
        try db.execute(
          sql: """
            INSERT INTO arranged_items (account_id, item_id, meal_id, lead_id, pair_op)
            VALUES (?, ?, ?, ?, ?) ON CONFLICT (account_id, item_id) DO UPDATE SET
              meal_id = excluded.meal_id, lead_id = excluded.lead_id, pair_op = excluded.pair_op
            WHERE arranged_items.meal_id <> excluded.meal_id OR arranged_items.lead_id <> excluded.lead_id
              OR arranged_items.pair_op IS NOT excluded.pair_op
            """, arguments: [owner, item, meal, lead, dish.pairOp])
      }
    }
    let restored = keys.subtracting(overlaid)
    if !restored.isEmpty {
      try db.execute(
        sql: """
          DELETE FROM arranged_items WHERE account_id = ?
            AND item_id IN (SELECT value FROM json_each(?))
          """, arguments: [owner, arrangementKeys(restored)])
    }
  }

  private struct SourceItems {
    let live: [ArrangementSave]
    let removed: Set<String>

    var all: [ArrangementSave] {
      // Tombstones keep only identity. It can still connect earlier, overlapping pairs.
      live
        + removed.map {
          .init(itemId: $0, mealId: "", method: .camera, name: nil, atMs: 0, offsetMinutes: nil)
        }
    }
  }

  private func arrangementSaves(_ db: Database, items: Set<String>) throws -> SourceItems {
    let keys = try arrangementKeys(items)
    let live: [ArrangementSave] = try Row.fetchAll(
      db,
      sql: """
        SELECT i.item_id, i.save_id, m.meal_id, i.method, i.at, i.offset_min, (
          SELECT e.value FROM item_edits e WHERE e.account_id = i.account_id AND e.item_id = i.item_id
            AND e.op = i.save_id AND e.field = 'name'
        ) AS original_name
        FROM json_each(?) AS keys
        CROSS JOIN items i ON i.account_id = ? AND i.item_id = keys.value
        CROSS JOIN memberships m USING (account_id, item_id)
        WHERE NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        """, arguments: [keys, owner]
    ).compactMap { row in
      guard let method = ArrangementMethod(rawValue: row["method"]) else { return nil }
      return ArrangementSave(
        itemId: row["item_id"], mealId: row["meal_id"], method: method,
        name: method == .camera ? nil : row["original_name"],
        atMs: row["at"], offsetMinutes: row["offset_min"], saveId: row["save_id"])
    }
    let removed = try String.fetchAll(
      db,
      sql: """
        SELECT r.item_id FROM json_each(?) AS keys
        CROSS JOIN removed_items r ON r.account_id = ? AND r.item_id = keys.value
        """, arguments: [keys, owner])
    return SourceItems(live: live, removed: Set(removed))
  }

  private func arrangementPhotos(_ db: Database, items: Set<String>) throws -> [ArrangementPhoto] {
    try Row.fetchAll(
      db,
      sql: """
        SELECT p.item_id, p.photo_id, p.ordinal FROM json_each(?) AS keys
        CROSS JOIN item_photos p ON p.account_id = ? AND p.item_id = keys.value
        """, arguments: [arrangementKeys(items), owner]
    ).map {
      .init(itemId: $0["item_id"], photoId: $0["photo_id"], ordinal: $0["ordinal"])
    }
  }

  private func arrangementEdits(_ db: Database, items: Set<String>) throws -> [ArrangementItemEdit]
  {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT e.op, e.item_id, e.pair_op, e.field, e.value, e.changed_at, e.answered_at
        FROM json_each(?) AS keys
        CROSS JOIN item_edits e ON e.account_id = ? AND e.item_id = keys.value
        """, arguments: [arrangementKeys(items), owner])
    return Dictionary(grouping: rows) { $0["op"] as String }.compactMap { op, fields in
      guard let first = fields.first else { return nil }
      let byField = Dictionary(uniqueKeysWithValues: fields.map { ($0["field"] as String, $0) })
      let feeling = byField["feeling"].flatMap { row -> ItemFeelingEdit<Int64>? in
        guard let answeredAt: Int64 = row["answered_at"] else { return nil }
        let answer = (row["value"] as String?).flatMap(FeelingAnswer.init(rawValue:))
        return .init(answer: answer, answeredAt: answeredAt, surface: "")
      }
      return ArrangementItemEdit(
        itemId: first["item_id"], pairOp: first["pair_op"],
        edit: .init(
          op: op, changedAt: first["changed_at"],
          name: byField["name"].map { .init(value: $0["value"]) },
          memo: byField["memo"].map { .init(value: $0["value"]) }, feeling: feeling))
    }
  }
}

func arrangementKeys(_ keys: some Sequence<String>) throws -> String {
  String(decoding: try JSONEncoder().encode(Array(keys)), as: UTF8.self)
}
