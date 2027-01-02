import GRDB
import HONOMEAPI
import HONOMEDomain

extension RecordStore {
  /// Correlates a shop row `s` with the live photos saved with that shop, even after rearranging.
  static func shopCaptureLocationSQL(
    selecting column: String, matching predicate: String, locationOrder: String
  ) -> String {
    """
    WITH shop_saves(save_id) AS (
      SELECT s.save_id WHERE s.save_id IS NOT NULL
      UNION
      SELECT d.save_id FROM place_decisions d
      WHERE d.account_id = s.account_id AND d.shop_id = s.shop_id AND d.save_id IS NOT NULL
    )
    SELECT \(column)
    FROM shop_saves saved
    CROSS JOIN items i ON i.account_id = s.account_id AND i.save_id = saved.save_id
    JOIN item_locations l ON l.account_id = i.account_id AND l.item_id = i.item_id
      AND l.save_id = i.save_id
    WHERE i.method <> 'written' AND \(predicate) AND NOT EXISTS (
      SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
    )
    ORDER BY i.at DESC, i.item_id DESC, \(locationOrder)
    LIMIT 1
    """
  }

  func shopCaptureRegion(_ db: Database, decision: PlaceRecordBody) throws -> String? {
    guard let shop = decision.shop, shop.position == nil else { return nil }
    return try String.fetchOne(
      db,
      sql: """
        SELECT (
          \(Self.shopCaptureLocationSQL(
            selecting: "l.label", matching: "l.label IS NOT NULL",
            locationOrder: "l.resolved_at DESC, l.op DESC"))
        )
        FROM shops s WHERE s.account_id = :owner AND s.shop_id = :shop
        """, arguments: ["owner": owner, "shop": shop.shopId])
  }

  /// Keeps the place editor's item order and checks each group's originals in capture order.
  func newShopPosition(_ db: Database, items: [RecordItemView]) throws -> CapturePosition? {
    let keys = try arrangementKeys(items.flatMap(\.members).map { $0.id.recordKey })
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT l.lat, l.lon, l.accuracy_m, l.measured_at, l.source, l.reduced
        FROM json_each(?) keys
        CROSS JOIN items i ON i.account_id = ? AND i.item_id = keys.value
        JOIN memberships m USING (account_id, item_id, save_id)
        \(Self.itemLocationJoin)
        WHERE i.method <> 'written' AND m.choice <> 'kept' AND l.lat IS NOT NULL
        ORDER BY keys.key
        """, arguments: [keys, owner])
    return try rows.compactMap { try positionFromRow($0) }.first
  }
}
