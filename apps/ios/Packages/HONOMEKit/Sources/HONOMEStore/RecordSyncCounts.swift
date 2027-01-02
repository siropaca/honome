import Foundation
import GRDB

struct RecordSyncWorkCounts {
  let itemCount: Int
  let removalCount: Int
  let unlinkedClearCount: Int
  let hasHeldMemo: Bool

  var removedCount: Int { removalCount + unlinkedClearCount }
}

extension RecordStore {
  private static let pendingSyncOutboxProjection = """
    SELECT account_id, op, meal_id, kind, last_code,
      enqueued_at, CASE WHEN kind = 'remove' AND json_valid(CAST(body AS TEXT))
        THEN json_extract(CAST(body AS TEXT), '$.leadId') END AS removal_lead,
      CASE WHEN kind = 'mealMemo' THEN \(mealMemoValueTypeSQL(body: "body")) END AS memo_type
    FROM outbox WHERE account_id = :owner AND accepted_seq IS NULL
    """

  // Split the edit queue so SQLite can use its partial index without losing legacy receipts.
  private static let pendingSyncOutboxSQL = """
    \(pendingSyncOutboxProjection) AND kind NOT IN ('edit', 'mealMemo')
    UNION ALL
    \(pendingSyncOutboxProjection) AND kind IN ('edit', 'mealMemo') AND receipt_epoch IS NULL
    UNION ALL
    \(pendingSyncOutboxProjection) AND kind IN ('edit', 'mealMemo') AND receipt_epoch IS NOT NULL
    """

  /// Starts from pending work, so receipt changes need not join every saved item to its edits.
  private static let syncItemCandidatesSQL = """
    SELECT x.item_id, b.enqueued_at AS at
    FROM pending_sync_outbox b CROSS JOIN outbox_items x USING (account_id, op)
    WHERE b.kind IN (\(itemCreationKindsSQL), 'locate', 'place', 'roll', 'edit', 'mealMemo', 'arrange')
      AND NOT (b.kind = 'mealMemo' AND b.last_code IS 'emptyMeal')
    UNION ALL
    SELECT p.item_id, max(l.last_use, i.saved_at)
    FROM local_photos l CROSS JOIN item_photos p USING (account_id, photo_id)
    JOIN items i USING (account_id, item_id)
    WHERE l.account_id = :owner AND l.needs_upload = 1
    """

  private static let liveSyncItemWorkSQL = """
    FROM (\(syncItemCandidatesSQL)) candidate
    WHERE \(liveSyncItemSQL(key: "candidate.item_id"))
    """

  private static let pendingLeadsSQL = """
    SELECT coalesce(a.lead_id, candidate.item_id) AS lead_id, candidate.at
    FROM (\(syncItemCandidatesSQL)) candidate
    LEFT JOIN arranged_items a ON a.account_id = :owner AND a.item_id = candidate.item_id
    WHERE \(liveSyncItemSQL(key: "candidate.item_id"))
    """

  private static let syncRemovalWorkSQL = """
    FROM pending_sync_outbox r CROSS JOIN outbox_items x USING (account_id, op)
    WHERE r.kind = 'remove'
    """

  private static let unlinkedSyncClearsSQL = """
    FROM pending_sync_outbox o WHERE o.kind = 'mealMemo' AND o.memo_type = 'null'
      AND o.meal_id IS NOT NULL
      AND NOT EXISTS (\(displayedMealItemsSQL(account: "o.account_id", meal: "o.meal_id")))
      AND NOT EXISTS (
        SELECT 1 FROM outbox r WHERE r.account_id = o.account_id AND r.meal_id = o.meal_id
          AND r.kind = 'remove' AND r.accepted_seq IS NULL)
    """

  // The membership foreign key requires an existing item for the same account.
  private static func liveSyncItemSQL(key: String) -> String {
    """
    EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = :owner AND m.item_id = \(key))
    AND \(key) NOT IN (SELECT r.item_id FROM removed_items r WHERE r.account_id = :owner)
    """
  }

  static let syncWorkCountsSQL = """
    WITH pending_sync_outbox AS MATERIALIZED (\(pendingSyncOutboxSQL))
    SELECT (SELECT count(DISTINCT lead_id) FROM (\(pendingLeadsSQL))) AS item_count,
      (SELECT count(DISTINCT coalesce(r.removal_lead, x.item_id)) \(syncRemovalWorkSQL)) AS removal_count,
      (SELECT json_group_array(DISTINCT o.meal_id) \(unlinkedSyncClearsSQL)) AS unlinked_meals,
      (SELECT json_group_array(DISTINCT o.meal_id) FROM pending_sync_outbox o
        WHERE o.kind = 'mealMemo' AND o.last_code = 'emptyMeal' AND o.memo_type = 'text'
          AND o.meal_id IS NOT NULL) AS held_meals
    """

  static func syncWorkCounts(_ db: Database, owner: String) throws -> RecordSyncWorkCounts {
    let row = try Row.fetchOne(db, sql: syncWorkCountsSQL, arguments: ["owner": owner])
    let unlinked: String = row?["unlinked_meals"] ?? "[]"
    let held: String = row?["held_meals"] ?? "[]"
    let decoder = JSONDecoder()
    let unlinkedMeals = try decoder.decode([String].self, from: Data(unlinked.utf8))
    let heldMeals = try decoder.decode([String].self, from: Data(held.utf8))
    let targets =
      try unlinkedMeals.isEmpty && heldMeals.isEmpty
      ? [:] : arrangementMealTargets(db, owner: owner)
    return .init(
      itemCount: row?["item_count"] ?? 0, removalCount: row?["removal_count"] ?? 0,
      unlinkedClearCount: try unlinkedClearCount(
        db, owner: owner, meals: unlinkedMeals, targets: targets),
      hasHeldMemo: try heldMeals.contains {
        try hasDisplayedMealItems(db, owner: owner, meal: targets[$0] ?? $0)
      })
  }

  /// Internal clears follow their displayed meal, including when its last remove is still pending.
  private static func unlinkedClearCount(
    _ db: Database, owner: String, meals: [String], targets: [String: String]
  ) throws -> Int {
    guard !meals.isEmpty, !targets.isEmpty else { return meals.count }
    let removing = try String.fetchAll(
      db,
      sql: """
        SELECT DISTINCT meal_id FROM outbox WHERE account_id = ? AND kind = 'remove'
          AND accepted_seq IS NULL AND meal_id IS NOT NULL
        """, arguments: [owner])
    let cleared = Set(meals.map { targets[$0] ?? $0 })
    return try cleared.subtracting(removing.map { targets[$0] ?? $0 }).filter {
      try !hasDisplayedMealItems(db, owner: owner, meal: $0)
    }.count
  }

  /// Shares the pending projection with the sync status and every visible account surface.
  static func pendingTimes(_ db: Database, owner: String) throws -> [String: Int64] {
    let rows = try Row.fetchAll(
      db,
      sql: """
        WITH pending_sync_outbox AS MATERIALIZED (\(pendingSyncOutboxSQL))
        SELECT lead_id, min(at) AS first_at FROM (\(pendingLeadsSQL)) GROUP BY lead_id
        """, arguments: ["owner": owner])
    return Dictionary(uniqueKeysWithValues: rows.map { ($0["lead_id"], $0["first_at"]) })
  }

  static func hasUnconfirmedSyncWork(_ db: Database, owner: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        WITH pending_sync_outbox AS NOT MATERIALIZED (\(pendingSyncOutboxSQL))
        SELECT EXISTS (SELECT 1 \(liveSyncItemWorkSQL))
          OR EXISTS (SELECT 1 \(syncRemovalWorkSQL))
          OR EXISTS (SELECT 1 \(unlinkedSyncClearsSQL))
        """, arguments: ["owner": owner]) == true
  }

  static func hasSyncDraft(_ db: Database, owner: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM drafts d WHERE d.account_id = :owner
          AND d.status IN ('editing', 'recovered', 'damaged')
          AND NOT EXISTS (SELECT 1 FROM items i WHERE i.account_id = d.account_id AND i.item_id = d.item_id)
          AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = d.account_id AND r.item_id = d.item_id))
          OR EXISTS (SELECT 1 FROM edit_drafts WHERE account_id = :owner AND payload IS NOT NULL)
          OR EXISTS (SELECT 1 FROM meal_memo_drafts WHERE account_id = :owner AND payload IS NOT NULL)
          OR EXISTS (SELECT 1 FROM write_drafts WHERE account_id = :owner AND payload IS NOT NULL)
        """, arguments: ["owner": owner]) == true
  }

  static let syncTotalCountSQL = """
    SELECT count(DISTINCT m.lead_id) FROM record_memberships m WHERE m.account_id = :owner
      AND m.item_id NOT IN (SELECT r.item_id FROM removed_items r WHERE r.account_id = :owner)
    """

  static let syncOtherPhoneCountsSQL = """
    SELECT count(*) AS photo_count, count(CASE WHEN l.first_upload = 'pending' THEN 1 END) AS visible_count
    FROM local_photos l WHERE l.account_id = :owner AND l.first_upload IN ('pending', 'quiet')
      AND l.needs_upload = 0 AND l.state NOT IN ('available', 'cleanup')
      AND EXISTS (
        SELECT 1 FROM item_photos p WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id
          AND \(liveSyncItemSQL(key: "p.item_id")))
    """
}
