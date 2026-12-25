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

  /// Applies an explicit selection across location-only revisions of the same editing draft.
  public func changeRecordSelection(
    itemID: UUID, from previous: RecordPreviewIntent, to next: RecordPreviewIntent
  ) throws -> RecordDraft {
    let current = try recordDraft(itemID: itemID)
    guard let current, try current.previewIntent() == previous else {
      throw RecordStoreError.staleRevision
    }
    return try updatePreview(itemID: itemID, revision: current.revision, intent: next)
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

  /// Supplies the original of a live item to the thumbnail decoder.
  public func recordPhotoURL(itemID: UUID, photoID: UUID) throws -> URL? {
    try access { store in
      let item = try store.read { db, owner in
        try Row.fetchOne(
          db,
          sql: """
            SELECT i.at, i.offset_min, i.zone
            FROM item_photos p JOIN items i USING (account_id, item_id)
            WHERE p.account_id = ? AND p.item_id = ? AND p.photo_id = ?
              AND NOT EXISTS (SELECT 1 FROM removed_items r
                WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
            """, arguments: [owner, itemID.recordKey, photoID.recordKey])
      }
      guard let item else { return nil }
      let capture = CaptureContext(
        itemID: itemID, photoID: photoID, atMs: item["at"], offsetMinutes: item["offset_min"],
        timeZone: item["zone"], position: nil, appVersion: nil, build: nil, installID: nil)
      return try store.checkedOriginalURL(for: capture)
    }
  }

  /// Exposes the measured area's choice independently of the displayed meal's chosen place.
  public func recordAreaOption(itemID: UUID?, finderRegion: Region?) throws -> RecordPlace? {
    let region: SaveRecordBodyLocationRegion?
    if let itemID {
      region = try recordDraft(itemID: itemID)?.fix?.region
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
