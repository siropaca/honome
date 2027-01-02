import Foundation
import GRDB
import HONOMEAPI
import HONOMELocation

extension RecordStorage {
  /// Reuses the active draft after a relaunch or takes the next recovered editing slot.
  public func resumeRecordSelection(itemID: UUID) throws -> RecordDraft {
    let active = try read { db, owner in
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM drafts
            WHERE account_id = ? AND item_id = ? AND status = 'editing')
          """, arguments: [owner, itemID.recordKey]) ?? false
    }
    if active, let current = try recordDraft(itemID: itemID) { return current }
    return try openRecoveredDraft(itemID: itemID)
  }

  /// Discards the selected capture even if a location answer arrived since its last drawing.
  public func discardRecordSelection(capture: CaptureContext) throws {
    let current = try recordDraft(itemID: capture.itemID)
    try discard(capture: capture, expectedRevision: current?.revision ?? 0)
  }

  /// Releases the sole editing slot while retaining the prior photo until its replacement is safe.
  public func keepRecordForRetake(itemID: UUID) throws {
    try write { db, owner in
      try db.execute(
        sql: """
          UPDATE drafts SET status = 'recovered'
          WHERE account_id = ? AND item_id = ? AND status = 'editing'
          """, arguments: [owner, itemID.recordKey])
    }
  }

  /// Looks up the retained draft under the same storage actor as the next write.
  private func recordDraft(itemID: UUID) throws -> RecordDraft? {
    try access { store in
      try store.read { db, owner in
        try Row.fetchOne(
          db,
          sql: """
            SELECT metadata, revision FROM drafts
            WHERE account_id = ? AND item_id = ? AND status IN ('editing', 'recovered')
            """, arguments: [owner, itemID.recordKey]
        ).map(store.decodeDraft)
      }
    }
  }

  /// Supplies an original from the visible item's photo group to the thumbnail decoder.
  public func recordPhotoURL(itemID: UUID, photoID: UUID, sourceItemID: UUID? = nil)
    async throws -> URL?
  {
    guard try hasLiveRecordPhoto(itemID: itemID, photoID: photoID, sourceItemID: sourceItemID)
    else { return nil }
    let url = try? await syncOriginalURL(photoID: photoID)
    return try hasLiveRecordPhoto(itemID: itemID, photoID: photoID, sourceItemID: sourceItemID)
      ? url : nil
  }

  /// Checks that the photo still belongs to the same source and visible lead.
  public func hasLiveRecordPhoto(itemID: UUID, photoID: UUID, sourceItemID: UUID? = nil) throws
    -> Bool
  {
    try read { db, owner in
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM item_photos p
            \(RecordStore.liveRecordPhotoJoins)
            WHERE p.account_id = ? AND lead.item_id = ? AND p.photo_id = ?
              AND (? IS NULL OR p.item_id = ?) AND \(RecordStore.liveRecordPhotoLead))
          """,
        arguments: [
          owner, itemID.recordKey, photoID.recordKey, sourceItemID?.recordKey,
          sourceItemID?.recordKey,
        ]) == true
    }
  }

  /// Exposes the measured area's choice independently of the displayed meal's chosen place.
  public func recordAreaOption(itemID: UUID?, finderRegion: Region?) throws -> RecordPlace? {
    let region: SaveRecordBodyLocationRegion?
    if let itemID {
      let draft = try recordDraft(itemID: itemID)
      region = draft?.fix == nil ? draft?.finderRegion : draft?.fix?.region
    } else {
      region = finderRegion?.recordRegion
    }
    guard let region else { return nil }
    return .region(try recordWireCopy(region))
  }

  /// Looks up the label of a selected shop by its stable ID.
  public func recordShopLabel(id: UUID) throws -> String? {
    try read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT name FROM shops WHERE account_id = ? AND shop_id = ?",
        arguments: [owner, id.recordKey])
    }
  }

  /// Reads the installation identity for the capture sidecar.
  public func recordInstallID() throws -> UUID? {
    try read { db, _ in
      try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1")
        .flatMap(UUID.init(uuidString:))
    }
  }
}

extension RecordStore {
  /// Resolves a link from `item_photos p` to its live displayed item, including grouped members.
  static let liveRecordPhotoJoins = """
    CROSS JOIN record_memberships source USING (account_id, item_id)
    -- Seek by item even when SQLite prefers the covering index ordered by meal.
    CROSS JOIN memberships lead INDEXED BY sqlite_autoindex_memberships_1
      ON lead.account_id = p.account_id AND lead.item_id = source.lead_id
      AND NOT EXISTS (SELECT 1 FROM removed_items r
        WHERE r.account_id = p.account_id AND r.item_id IN (p.item_id, lead.item_id))
    LEFT JOIN arranged_items placement ON placement.account_id = lead.account_id
      AND placement.item_id = lead.item_id
    """

  static let liveRecordPhotoLead = "(placement.lead_id IS NULL OR placement.lead_id = lead.item_id)"
}

extension UUID {
  /// Allocates a version-seven ID for a new record, regardless of a misconfigured device clock.
  public static func screenRecordID(atMs: Int64) -> UUID {
    let timestamp = min((1 << 48) - 1, max(0, atMs))
    // The bounded timestamp and the store's fixed-size random buffer satisfy uuidV7.
    guard let id = try? recordID(atMs: timestamp) else {
      preconditionFailure("Bounded record timestamp could not be encoded")
    }
    return id
  }
}

extension RecordMealPlace {
  /// The existing meal place to restore when switching the finder back to joining.
  public var joiningSelection: RecordPlace? { selection }
}
