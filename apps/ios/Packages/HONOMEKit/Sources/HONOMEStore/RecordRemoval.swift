import Foundation
import GRDB
import HONOMEAPI

/// Result for closing the sheet, updating the band and canceling obsolete transfers.
public struct RecordRemoval: Sendable {
  public let snapshot: RecordSnapshot
  public let closedMeal: Bool
  public let wasInCameraRoll: Bool
  public let cancelledTransfers: [UUID]
}

enum RecordMutationBoundary: Codable, CaseIterable, Sendable {
  case beforeCommit, afterCommit
}

extension RecordStorage {
  /// Removes the selected item and returns the next band state from the committed transaction.
  public func removeItem(_ itemID: UUID, request: RecordReadRequest) throws -> RecordRemoval {
    let removal = try access { try $0.removeItem(itemID, request: request) }
    notifyLocation(.cancelled(itemID))
    return removal
  }
}

extension RecordStore {
  /// Commits the tombstone and unlink before cleaning any original files.
  func removeItem(
    _ itemID: UUID, request: RecordReadRequest,
    probe: (RecordMutationBoundary) throws -> Void = { _ in }
  ) throws -> RecordRemoval {
    let item = itemID.recordKey
    let (result, photos) = try write { db, _ -> (RecordRemoval, [UUID]) in
      let meal = try String.fetchOne(
        db,
        sql: """
          SELECT meal_id FROM memberships WHERE account_id = ? AND item_id = ?
          """, arguments: [owner, item])
      let removed =
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM removed_items WHERE account_id = ? AND item_id = ?)
            """, arguments: [owner, item]) == true
      var photos: [UUID] = []
      var transfers: [UUID] = []
      var written = false
      if !removed {
        guard meal != nil else { throw RecordStoreError.notFound }
        written = try hasWrittenRoll(db, item: item)
        let keys = try String.fetchAll(
          db,
          sql: """
            SELECT photo_id FROM item_photos WHERE account_id = ? AND item_id = ? ORDER BY ordinal
            """, arguments: [owner, item])
        let inFlight =
          try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS(SELECT 1 FROM transfers t JOIN item_photos p USING (account_id, photo_id)
                WHERE t.account_id = ? AND p.item_id = ? AND t.direction = 'upload')
              """, arguments: [owner, item]) == true
        try db.execute(
          sql: "DELETE FROM item_photos WHERE account_id = ? AND item_id = ?",
          arguments: [owner, item])
        for key in keys {
          let shared =
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ?)
                """, arguments: [owner, key]) == true
          if !shared, let id = UUID(uuidString: key) {
            photos.append(id)
            let work = try retireLocalPhoto(db, key: key)
            if let work { transfers.append(work) }
          }
        }
        let op = try UUID.recordID(atMs: request.nowMs).recordKey
        let now = recordDate(request.nowMs)
        let body = RemoveRecordBody(
          owner: owner, op: op, changedAt: now, itemId: item,
          removedAt: now, photoId: photos.first?.recordKey)
        try db.execute(
          sql: """
            INSERT INTO removed_items (account_id, item_id, op, removed_at, photo_id) VALUES (?, ?, ?, ?, ?)
            """, arguments: [owner, item, op, request.nowMs, body.photoId])
        try dropItemWork(db, item: item, inFlight: inFlight, atMs: request.nowMs)
        try purgeRemovedInbox(db, item: item, photos: photos)
        for table in [
          "pending_fixes", "drafts", "memberships", "item_locations", "superseded", "items",
        ] {
          try db.execute(
            sql: "DELETE FROM \(table) WHERE account_id = ? AND item_id = ?",
            arguments: [owner, item])
        }
        try enqueue(
          db, body: body, op: op, kind: body.kind, save: nil, meal: nil, atMs: request.nowMs,
          items: [item])
        try pruneUnusedPlaces(db)
        try probe(.beforeCommit)
      }
      let snapshot = try snapshot(db, request: request)
      let closed =
        try (meal ?? request.mealID?.recordKey).map { try liveItemKeys(db, meal: $0).isEmpty }
        ?? false
      return (
        .init(
          snapshot: snapshot, closedMeal: closed, wasInCameraRoll: written,
          cancelledTransfers: transfers), photos
      )
    }
    try probe(.afterCommit)
    for photo in photos {
      // The committed tombstone and cleanup rows let the next launch finish any interrupted unlink.
      try? finishRemovedPhoto(item: itemID, photo: photo)
    }
    return result
  }

  /// Inspects only this installation's successful add result.
  private func hasWrittenRoll(_ db: Database, item: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM roll_jobs j JOIN item_photos p USING (account_id, photo_id)
          WHERE j.account_id = ? AND p.item_id = ? AND j.state = 'written'
            AND j.install_id = (SELECT install_id FROM install WHERE id = 1)
        )
        """, arguments: [owner, item]) == true
  }

  /// Marks file cleanup and removes all work that can restore a now-unshared photo.
  private func retireLocalPhoto(_ db: Database, key: String) throws -> UUID? {
    let work = try String.fetchOne(
      db,
      sql: """
        SELECT work_id FROM transfers WHERE account_id = ? AND photo_id = ?
        """, arguments: [owner, key]
    ).flatMap(UUID.init(uuidString:))
    for table in ["transfers", "roll_jobs", "roll_results", "photos"] {
      try db.execute(
        sql: "DELETE FROM \(table) WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, key])
    }
    try db.execute(
      sql: """
        INSERT INTO local_photos (account_id, photo_id, needs_upload, last_use, state)
        VALUES (?, ?, 0, 0, 'cleanup')
        ON CONFLICT (account_id, photo_id) DO UPDATE SET needs_upload = 0, state = 'cleanup'
        """, arguments: [owner, key])
    return work
  }

  /// Leaves the meal's decisions intact and separates their pending work from the removed item.
  private func dropItemWork(_ db: Database, item: String, inFlight: Bool, atMs: Int64) throws {
    let pending = try Row.fetchAll(
      db,
      sql: """
        SELECT b.op, b.kind, b.body, b.attempts, b.accepted_seq FROM outbox b JOIN outbox_items x USING (account_id, op)
        WHERE b.account_id = ? AND x.item_id = ? AND b.kind IN ('save', 'locate', 'roll')
        """, arguments: [owner, item])
    for row in pending {
      let kind: String = row["kind"]
      let bytes: Data = row["body"]
      let placeID: String?
      switch kind {
      case "save":
        placeID = (try? APICodec.decoder().decode(SaveRecordBody.self, from: bytes))?.pairedPlaceId
      case "locate":
        placeID =
          (try? APICodec.decoder().decode(LocateRecordBody.self, from: bytes))?.pairedPlaceId
      default: placeID = nil
      }
      if let placeID, !inFlight, row["attempts"] as Int == 0, row["accepted_seq"] as Int64? == nil {
        try detachQueuedPlace(db, id: placeID, atMs: atMs)
      }
      try db.execute(
        sql: "DELETE FROM outbox WHERE account_id = ? AND op = ?", arguments: [owner, row["op"]])
    }
    try db.execute(
      sql: """
        DELETE FROM outbox_items WHERE account_id = ? AND item_id = ?
        """, arguments: [owner, item])
  }

  /// Gives an unsent standalone decision a new identity without modifying any attempted body.
  private func detachQueuedPlace(_ db: Database, id: String, atMs: Int64) throws {
    guard
      let bytes = try Data.fetchOne(
        db,
        sql: """
          SELECT body FROM outbox WHERE account_id = ? AND op = ? AND kind = 'place'
          AND attempts = 0 AND accepted_seq IS NULL
          """, arguments: [owner, id]),
      let value = try? APICodec.decoder().decode(PlaceRecordBody.self, from: bytes)
    else { return }
    let newID = try UUID.recordID(atMs: atMs).recordKey
    let replacement = standalonePlace(value, op: newID)
    try db.execute(
      sql: """
        INSERT INTO place_decisions
        SELECT account_id, ?, meal_id, NULL, kind, shop_id, dataset_year, area_code, level,
          original_name, label, dictionary_version, origin, surface, selected_at, previous_id,
          depth, NULL, local_order
        FROM place_decisions WHERE account_id = ? AND decision_id = ?
        """, arguments: [newID, owner, id])
    try enqueue(
      db, body: replacement, op: newID, kind: replacement.kind,
      save: nil, meal: replacement.decision.mealId, atMs: atMs,
      items: liveItemKeys(db, meal: replacement.decision.mealId))
    try db.execute(
      sql: "DELETE FROM outbox WHERE account_id = ? AND op = ?", arguments: [owner, id])
    // Keep the original choice when another body's published ancestry or shown decision names it.
    try db.execute(
      sql: """
        DELETE FROM place_decisions AS d WHERE account_id = ? AND decision_id = ?
        AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = d.account_id
          AND m.shown_decision_id = d.decision_id)
        AND NOT EXISTS (SELECT 1 FROM place_decisions child WHERE child.account_id = d.account_id
          AND child.previous_id = d.decision_id)
        """, arguments: [owner, id])
  }

  /// Removes empty meal history only after all pending consumers have released it.
  func pruneUnusedPlaces(_ db: Database) throws {
    try db.execute(
      sql: """
        WITH RECURSIVE needed(decision_id) AS (
          SELECT d.decision_id FROM place_decisions d WHERE d.account_id = ? AND (
            EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = d.account_id
              AND (m.meal_id = d.meal_id OR m.shown_decision_id = d.decision_id))
            OR EXISTS (SELECT 1 FROM outbox b WHERE b.account_id = d.account_id
              AND (b.meal_id = d.meal_id OR b.op = d.decision_id))
          )
          UNION
          SELECT d.previous_id FROM place_decisions d JOIN needed n USING (decision_id)
          WHERE d.account_id = ? AND d.previous_id IS NOT NULL
        )
        DELETE FROM place_decisions WHERE account_id = ?
          AND decision_id NOT IN (SELECT decision_id FROM needed)
        """, arguments: [owner, owner, owner])
    try db.execute(
      sql: """
        UPDATE inbox AS b SET raw = NULL, reason = NULL WHERE account_id = ? AND kind = 'place' AND applied = 1
        AND NOT EXISTS (SELECT 1 FROM place_decisions d WHERE d.account_id = b.account_id AND d.decision_id = b.op)
        AND NOT EXISTS (SELECT 1 FROM outbox o WHERE o.account_id = b.account_id AND o.op = b.op)
        """, arguments: [owner])
    try db.execute(
      sql: """
        DELETE FROM shops AS s WHERE account_id = ?
        AND NOT EXISTS (SELECT 1 FROM place_decisions d WHERE d.account_id = s.account_id AND d.shop_id = s.shop_id)
        AND NOT EXISTS (SELECT 1 FROM outbox b WHERE b.account_id = s.account_id AND b.kind IN ('save', 'place')
          AND CASE WHEN json_valid(CAST(b.body AS TEXT)) THEN coalesce(
            json_extract(CAST(b.body AS TEXT), '$.shop.shopId'),
            json_extract(CAST(b.body AS TEXT), '$.shownShop.shopId')) = s.shop_id ELSE 0 END)
        """, arguments: [owner])
    try db.execute(
      sql: """
        DELETE FROM meals AS q WHERE account_id = ?
        AND NOT EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = q.account_id AND m.meal_id = q.meal_id)
        AND NOT EXISTS (SELECT 1 FROM place_decisions d WHERE d.account_id = q.account_id AND d.meal_id = q.meal_id)
        AND NOT EXISTS (SELECT 1 FROM outbox b WHERE b.account_id = q.account_id AND b.meal_id = q.meal_id)
        """, arguments: [owner])
  }

  /// Drops received record bytes without removing their cursor position or unrelated place history.
  private func purgeRemovedInbox(_ db: Database, item: String, photos: [UUID]) throws {
    try db.execute(
      sql: """
        UPDATE inbox SET raw = NULL, reason = NULL WHERE account_id = ?
        AND kind IN ('save', 'locate') AND CASE WHEN json_valid(CAST(raw AS TEXT)) THEN
          coalesce(json_extract(CAST(raw AS TEXT), '$.item.itemId'), json_extract(CAST(raw AS TEXT), '$.itemId'))
          = ? ELSE 0 END
        """, arguments: [owner, item])
    for photo in photos {
      try db.execute(
        sql: """
          UPDATE inbox SET raw = NULL, reason = NULL WHERE account_id = ? AND kind = 'roll'
          AND CASE WHEN json_valid(CAST(raw AS TEXT)) THEN
            json_extract(CAST(raw AS TEXT), '$.photoId') = ? ELSE 0 END
          """, arguments: [owner, photo.recordKey])
    }
  }

  /// Deletes file copies only after the database released its final reference.
  private func finishRemovedPhoto(item: UUID, photo: UUID) throws {
    try removeReceivedPhoto(photo)
    try finishDiscard(.init(itemID: item, photoID: photo), in: captures)
  }

  /// Restarts interrupted removal of downloaded originals before the active capture scan.
  func removeReceivedTombstones() throws -> [String] {
    let keys = try read { db, _ in
      try String.fetchAll(
        db, sql: "SELECT photo_id FROM local_photos WHERE account_id = ? AND state = 'cleanup'",
        arguments: [owner])
    }
    for key in keys {
      guard let id = UUID(uuidString: key) else { continue }
      try removeReceivedPhoto(id)
    }
    return keys
  }

  /// Removes the received copy and durably records the directory change.
  private func removeReceivedPhoto(_ photo: UUID) throws {
    let url = try receivedOriginalURL(photoID: photo)
    try DurableRecordFiles.remove(url)
    let folder = url.deletingLastPathComponent()
    if FileManager.default.fileExists(atPath: folder.path) {
      try DurableRecordFiles.syncDirectory(folder)
    }
  }
}
