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
    SELECT x.item_id FROM pending_sync_outbox b CROSS JOIN outbox_items x USING (account_id, op)
    WHERE b.kind IN ('save', 'locate', 'place', 'roll', 'edit', 'mealMemo')
      AND NOT (b.kind = 'mealMemo' AND b.last_code IS 'emptyMeal')
    UNION ALL
    SELECT p.item_id FROM local_photos l CROSS JOIN item_photos p USING (account_id, photo_id)
    WHERE l.account_id = :owner AND l.needs_upload = 1
    """

  private static let liveSyncItemWorkSQL = """
    FROM (\(syncItemCandidatesSQL)) candidate
    WHERE \(liveSyncItemSQL(key: "candidate.item_id"))
    """

  private static let syncRemovalWorkSQL = """
    FROM pending_sync_outbox r CROSS JOIN outbox_items x USING (account_id, op)
    WHERE r.kind = 'remove'
    """

  private static let unlinkedSyncClearsSQL = """
    FROM pending_sync_outbox o WHERE o.kind = 'mealMemo' AND o.memo_type = 'null'
      AND NOT EXISTS (\(liveMemoMealSQL(account: "o.account_id", meal: "o.meal_id")))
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
    SELECT (
        SELECT count(*) FROM (SELECT DISTINCT item_id FROM (\(syncItemCandidatesSQL))) candidate
        WHERE \(liveSyncItemSQL(key: "candidate.item_id"))
      ) AS item_count,
      (SELECT count(DISTINCT x.item_id) \(syncRemovalWorkSQL)) AS removal_count,
      (SELECT count(DISTINCT o.meal_id) \(unlinkedSyncClearsSQL)) AS unlinked_count,
      EXISTS (SELECT 1 FROM pending_sync_outbox o WHERE o.kind = 'mealMemo'
        AND o.last_code = 'emptyMeal' AND o.memo_type = 'text'
        AND EXISTS (\(liveMemoMealSQL(account: "o.account_id", meal: "o.meal_id")))) AS held_memo
    """

  static func syncWorkCounts(_ db: Database, owner: String) throws -> RecordSyncWorkCounts {
    let row = try Row.fetchOne(db, sql: syncWorkCountsSQL, arguments: ["owner": owner])
    return .init(
      itemCount: row?["item_count"] ?? 0, removalCount: row?["removal_count"] ?? 0,
      unlinkedClearCount: row?["unlinked_count"] ?? 0, hasHeldMemo: row?["held_memo"] ?? false)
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
        """, arguments: ["owner": owner]) == true
  }

  static let syncTotalCountSQL = """
    SELECT count(DISTINCT m.item_id) FROM memberships m WHERE m.account_id = :owner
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
