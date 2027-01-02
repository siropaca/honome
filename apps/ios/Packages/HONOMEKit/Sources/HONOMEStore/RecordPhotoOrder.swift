import GRDB

extension RecordStore {
  /// Uses the original member order, then the persisted order within each member.
  static func recordPhotoOrder(item: String? = nil, link: String) -> String {
    let members = item.map { "\($0).at, \($0).item_id, " } ?? ""
    return members + "\(link).ordinal"
  }

  /// Places confirmed attachments by server sequence, followed by local pending ones.
  func orderAttachedPhotos(_ db: Database, record: PhotoRecord, seq: Int?) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT p.photo_id, p.ordinal, p.save_id <> item.save_id AS attachment
        FROM item_photos p
        JOIN items item USING (account_id, item_id)
        LEFT JOIN inbox i ON i.account_id = p.account_id AND i.op = p.save_id
          AND i.kind = 'attach' AND i.applied = 1
        WHERE p.account_id = :owner AND p.item_id = :item
        ORDER BY attachment, CASE WHEN p.save_id = :op THEN :seq ELSE i.seq END NULLS LAST,
          p.ordinal
        """,
      arguments: ["owner": owner, "item": record.itemID, "op": record.op, "seq": seq])
    let base = rows.prefix { !($0["attachment"] as Bool) }
    let first = (base.map { $0["ordinal"] as Int }.max() ?? -1) + 1
    let attachments = rows.dropFirst(base.count)
    let changes = attachments.enumerated().compactMap {
      offset, row -> (photo: String, ordinal: Int)? in
      let ordinal = first + offset
      return ordinal == row["ordinal"] as Int ? nil : (row["photo_id"], ordinal)
    }
    guard !changes.isEmpty else { return }

    // Move changing slots above both sets of ordinals before assigning their final values.
    let temporary = max(rows.map { $0["ordinal"] as Int }.max() ?? 0, first + attachments.count)
    for (offset, change) in changes.enumerated() {
      try setPhotoOrdinal(
        db, photo: change.photo, item: record.itemID, ordinal: temporary + offset + 1)
    }
    for (photo, ordinal) in changes {
      try setPhotoOrdinal(db, photo: photo, item: record.itemID, ordinal: ordinal)
    }
  }

  private func setPhotoOrdinal(_ db: Database, photo: String, item: String, ordinal: Int) throws {
    try db.execute(
      sql:
        "UPDATE item_photos SET ordinal = ? WHERE account_id = ? AND item_id = ? AND photo_id = ?",
      arguments: [ordinal, owner, item, photo])
  }
}
