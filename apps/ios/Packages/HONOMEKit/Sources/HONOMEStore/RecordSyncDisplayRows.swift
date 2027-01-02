import Foundation
import GRDB
import HONOMEDomain

public struct RecordSyncDisplayRows: Equatable, Sendable {
  public struct Item: Equatable, Sendable {
    public let id: UUID
    public let photoID: UUID?
    public let sourceItemID: UUID?
    public let method: ArrangementMethod
    public let isWrittenWithoutPhoto: Bool
    public let name: String?
    public let firstPendingAt: Int64
  }

  public let status: RecordSyncStatus
  public let pending: [Item]
  public let awaitsIncomingOriginal: Bool
}

extension RecordStorage {
  /// Shares the status read and the pending print identities in one database observation.
  public func observeSyncDisplayRows() throws -> AsyncValueObservation<RecordSyncDisplayRows> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        let status = try store.syncStatus(db)
        let items = status.unsyncedItemCount == 0 ? [] : try store.pendingSyncDisplayItems(db)
        return RecordSyncDisplayRows(
          status: status, pending: items,
          awaitsIncomingOriginal: try store.awaitsIncomingOriginal(db))
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }
  public func awaitsIncomingPhoto() throws -> Bool {
    try access { store in try store.read { db, _ in try store.awaitsIncomingOriginal(db) } }
  }

}

extension RecordStore {
  fileprivate func awaitsIncomingOriginal(_ db: Database) throws -> Bool {
    try String.fetchCursor(
      db,
      sql: """
        SELECT l.photo_id FROM local_photos l WHERE l.account_id = :owner
            AND l.first_upload IS NULL AND l.needs_upload = 0
            AND l.state IN ('awaiting', 'corrupt', 'evicted')
            AND EXISTS (
              SELECT 1 FROM item_photos p JOIN memberships m USING (account_id, item_id)
              WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id
                AND NOT EXISTS (SELECT 1 FROM removed_items r
                  WHERE r.account_id = p.account_id AND r.item_id = p.item_id)
            )
        """, arguments: ["owner": owner]
    ).contains { photo in
      guard let id = UUID(uuidString: photo) else { return false }
      return !hasReadableSyncPreview(id)
    }
  }

  /// Reads the pending prints with the same winning names as the meal review.
  fileprivate func pendingSyncDisplayItems(_ db: Database) throws -> [RecordSyncDisplayRows.Item] {
    let times = try pendingTimes(db)
    guard !times.isEmpty else { return [] }
    let ids = String(decoding: try JSONEncoder().encode(Array(times.keys)), as: UTF8.self)
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT i.item_id, i.method, face.photo_id, face.item_id AS photo_item_id,
          a.pair_op, edit_name.value AS edit_name, \(Self.groupPhotoAbsence) FROM items i
        LEFT JOIN arranged_items a ON a.account_id = i.account_id AND a.item_id = i.item_id
          AND a.lead_id = a.item_id
        \(Self.groupFaces)
        \(Self.itemEditJoin("name"))
        WHERE i.account_id = :owner AND i.item_id IN (SELECT value FROM json_each(:ids))
          AND EXISTS (SELECT 1 FROM memberships m
            WHERE m.account_id = i.account_id AND m.item_id = i.item_id)
          AND NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        ORDER BY i.at DESC, i.item_id DESC
        """, arguments: ["owner": owner, "ids": ids])
    let pairedLeads: [String] = rows.compactMap { row in
      (row["pair_op"] as String?) == nil ? nil : row["item_id"]
    }
    let dishes = try arrangedDishes(db, leads: pairedLeads)
    return rows.compactMap { row in
      let key: String = row["item_id"]
      guard let id = UUID(uuidString: key), let time = times[key],
        let method = ArrangementMethod(rawValue: row["method"])
      else { return nil }
      let photo: String? = row["photo_id"]
      let name: String?
      if let dish = dishes[key] {
        name = dish.fields.name.value
      } else {
        name = row["edit_name"]
      }
      return .init(
        id: id, photoID: photo.flatMap(UUID.init(uuidString:)),
        sourceItemID: Self.groupFaceSource(row), method: method,
        isWrittenWithoutPhoto: row["written_without_photo"], name: name, firstPendingAt: time)
    }
  }
}
