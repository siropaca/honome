import Foundation
import GRDB

extension RecordStorage {
  /// Filters the photo IDs confirmed by recovery to be unrecoverable, in the same order.
  public func unnotifiedDamagedDraftPhotos(_ damagedPhotoIDs: [UUID]) throws -> [UUID] {
    try readRecordRows { db, owner in
      var pending = try Set(
        String.fetchAll(
          db, sql: "SELECT photo_id FROM drafts AS d WHERE \(Self.unnotifiedDamageSQL)",
          arguments: [owner]
        ).compactMap(UUID.init(uuidString:)))
      return damagedPhotoIDs.filter { pending.remove($0) != nil }
    }
  }

  /// Records the notice only on dismissal and only while the same draft is still damaged.
  @discardableResult
  public func acknowledgeDamagedDraftPhoto(_ photoID: UUID, atMs: Int64) throws -> Bool {
    try access { store in
      try store.write { db, owner in
        try db.execute(
          sql: """
            UPDATE drafts AS d SET notified_at = ?
            WHERE \(Self.unnotifiedDamageSQL) AND d.photo_id = ?
            """, arguments: [atMs, owner, photoID.recordKey])
        return db.changesCount == 1
      }
    }
  }

  private static let unnotifiedDamageSQL = """
    d.account_id = ? AND d.status = 'damaged' AND d.notified_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM items i
        WHERE i.account_id = d.account_id AND i.item_id = d.item_id)
      AND NOT EXISTS (SELECT 1 FROM removed_items r
        WHERE r.account_id = d.account_id AND r.item_id = d.item_id)
    """
}
