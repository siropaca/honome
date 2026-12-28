import Foundation
import GRDB
import HONOMEAPI

/// Result for closing the sheet, updating the band and canceling obsolete transfers.
public struct RecordRemoval: Sendable {
  public let snapshot: RecordSnapshot
  public let closedMeal: Bool
  public let wasInCameraRoll: Bool
  public let cancelledTransfers: [UUID]
  public let committedRemoval: Bool
  public let retiredPhotos: [UUID]
}

public struct RecordRemovalContext: Equatable, Sendable {
  public let mealID: UUID
  public let isCurrentMeal: Bool
  public let isLastItem: Bool
  public let hasMealMemo: Bool
}

enum RecordMutationBoundary: Codable, CaseIterable, Sendable {
  case beforeCommit, afterCommit
}

extension RecordStorage {
  public func removalContext(_ itemID: UUID, request: RecordReadRequest) throws
    -> RecordRemovalContext?
  {
    try access { store in
      try store.read { db, _ in
        try store.removalContext(db, item: itemID.recordKey, request: request)
      }
    }
  }

  /// Removes the selected item and returns the next band state from the committed transaction.
  public func removeItem(
    _ itemID: UUID, request: RecordReadRequest, expected: RecordRemovalContext? = nil
  ) throws -> RecordRemoval {
    let removal = try access { try $0.removeItem(itemID, request: request, expected: expected) }
    notifyLocation(.cancelled(itemID))
    return removal
  }
}

extension RecordStore {
  /// Commits the tombstone and unlink before cleaning any original files.
  func removeItem(
    _ itemID: UUID, request: RecordReadRequest,
    expected: RecordRemovalContext? = nil,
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
        guard let meal, let context = try removalContext(db, item: item, request: request)
        else { throw RecordStoreError.notFound }
        if let expected {
          guard expected == context else { throw RecordMemoError.removalConfirmationChanged }
        } else if context.isLastItem && context.hasMealMemo {
          throw RecordMemoError.removalConfirmationChanged
        }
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
          db, body: body, op: op, kind: body.kind, save: nil, meal: meal, atMs: request.nowMs,
          items: [item])
        try relinkMealMemoOutbox(db, meal: meal)
        if context.isLastItem {
          let memo = try latestMealMemo(db, meal: meal)
          try writeMealMemo(
            db, meal: meal, value: nil, after: memo?.changedAt, atMs: request.nowMs,
            offsetMinutes: request.offsetMinutes ?? 0, items: [])
          let draft = try mealMemoDraftRow(db, meal: meal)
          let revision: Int64 = draft?["revision"] ?? 0
          let next = try nextMealMemoRevision(draft, expected: revision, allowUnreadable: true)
          try setMealMemoDraft(db, meal: meal, revision: next, atMs: request.nowMs, payload: nil)
        }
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
          cancelledTransfers: transfers, committedRemoval: !removed, retiredPhotos: photos), photos
      )
    }
    try probe(.afterCommit)
    for photo in photos {
      // The committed tombstone and cleanup rows let the next launch finish any interrupted unlink.
      try? finishRemovedPhoto(item: itemID, photo: photo)
    }
    return result
  }

  func removalContext(
    _ db: Database, item: String, request: RecordReadRequest
  ) throws -> RecordRemovalContext? {
    guard let meal = try liveItemMeal(db, item: item), let id = UUID(uuidString: meal)
    else { return nil }
    let displayed = try latestMealKey(db, through: .max)
    let current = try currentBandMeal(
      db, displayed: displayed, nowMs: request.nowMs, offset: request.offsetMinutes)
    return try .init(
      mealID: id, isCurrentMeal: current == meal,
      isLastItem: liveItemKeys(db, meal: meal).count == 1,
      hasMealMemo: latestMealMemo(db, meal: meal)?.value != nil)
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
  func retireLocalPhoto(_ db: Database, key: String) throws -> UUID? {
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
  func dropItemWork(_ db: Database, item: String, inFlight: Bool, atMs: Int64) throws {
    try db.execute(
      sql: "DELETE FROM item_edits WHERE account_id = ? AND item_id = ?", arguments: [owner, item])
    let pending = try Row.fetchAll(
      db,
      sql: """
        SELECT b.op, b.kind, b.body, b.attempts, b.accepted_seq FROM outbox b JOIN outbox_items x USING (account_id, op)
        WHERE b.account_id = ? AND x.item_id = ? AND b.kind IN ('save', 'locate', 'roll', 'edit')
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

  /// Redacts unused shop coordinates while preserving late items' decision and name history.
  func pruneUnusedPlaces(_ db: Database) throws {
    let drafts = try Row.fetchAll(
      db,
      sql: """
        SELECT metadata, revision FROM drafts WHERE account_id = ? AND status IN ('editing', 'recovered')
        """, arguments: [owner])
    var draftShops: Set<String> = []
    for row in drafts {
      // A draft whose choices cannot be decoded may still need a registration.
      guard let intent = try? decodeDraft(row).previewIntent() else { return }
      switch intent.selectedPlace {
      case .shop(let id), .newShop(let id, _): draftShops.insert(id.recordKey)
      default: break
      }
    }
    let draftKeys = String(decoding: try JSONEncoder().encode(draftShops.sorted()), as: UTF8.self)
    let redacted = try String.fetchAll(
      db,
      sql: """
        UPDATE shops AS s SET lat = NULL, lon = NULL, accuracy_m = NULL, measured_at = NULL,
          source = NULL, reduced = NULL
        WHERE account_id = ? AND lat IS NOT NULL
        AND shop_id NOT IN (SELECT value FROM json_each(?))
        AND NOT EXISTS (SELECT 1 FROM place_decisions d JOIN memberships m ON m.account_id = d.account_id
          AND (m.meal_id = d.meal_id OR m.shown_decision_id = d.decision_id)
          WHERE d.account_id = s.account_id AND d.shop_id = s.shop_id)
        AND NOT EXISTS (SELECT 1 FROM outbox b WHERE b.account_id = s.account_id AND b.kind IN ('save', 'place')
          AND b.shop_id = s.shop_id)
        RETURNING shop_id
        """, arguments: [owner, draftKeys])
    for shop in redacted {
      try db.execute(
        sql: """
          UPDATE inbox SET raw = NULL, redacted_shop_id = ?, restore_requested = 0
          WHERE account_id = ? AND precise_shop_id = ? AND kind = 'place' AND applied = 1
          """, arguments: [shop, owner, shop])
    }
  }

  /// Drops record bytes while keeping the position needed to reread a corrected deletion.
  func purgeRemovedInbox(_ db: Database, item: String, photos: [UUID]) throws {
    let redact = """
      raw = NULL, restore_requested = 0,
      applied = CASE WHEN kind = 'edit' OR reason = 'dependency' THEN 1 ELSE applied END,
      reason = CASE WHEN kind = 'edit' OR reason = 'dependency' THEN NULL ELSE reason END
      """
    try db.execute(
      sql: """
        UPDATE inbox SET \(redact)
        WHERE account_id = ? AND suppressed_item_id = ?
        """, arguments: [owner, item])
    try db.execute(
      sql: """
        UPDATE inbox SET \(redact), suppressed_item_id = ?
        WHERE account_id = ? AND item_id = ? AND kind IN ('save', 'locate', 'edit')
        """, arguments: [item, owner, item])
    try dropRetainedRemovedEdits(db, item: item)
    for photo in photos {
      try db.execute(
        sql: """
          UPDATE inbox SET \(redact), digest = NULL, suppressed_item_id = ?
          WHERE account_id = ? AND kind = 'roll' AND photo_id = ?
          """, arguments: [item, owner, photo.recordKey])
    }
  }

  /// Cleans older decoders' retained bytes at upgrade without touching photo or save work.
  func suppressRemovedEdits(_ db: Database, item: String) throws {
    try db.execute(
      sql: """
        UPDATE inbox SET suppressed_item_id = ?, raw = NULL, applied = 1, reason = NULL,
          restore_requested = 0
        WHERE account_id = ? AND kind = 'edit' AND item_id = ?
        """, arguments: [item, owner, item])
    try dropRetainedRemovedEdits(db, item: item)
    try db.execute(
      sql: "DELETE FROM item_edits WHERE account_id = ? AND item_id = ?", arguments: [owner, item])
    try db.execute(
      sql: """
        DELETE FROM outbox WHERE account_id = ? AND kind = 'edit'
        AND op IN (SELECT op FROM outbox_items WHERE account_id = ? AND item_id = ?)
        """, arguments: [owner, owner, item])
  }

  private func dropRetainedRemovedEdits(_ db: Database, item: String) throws {
    try db.execute(
      sql: """
        DELETE FROM retained_changes WHERE account_id = ? AND kind = 'edit'
          AND CASE WHEN json_valid(CAST(raw AS TEXT)) THEN
            json_extract(CAST(raw AS TEXT), '$.itemId') = ?
          END
        """, arguments: [owner, item])
  }

  /// Discards decoded dependencies from an older stream once the server confirms their item is gone.
  func dropRetainedRemovedDependencies(_ db: Database, item: String) throws {
    let held = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, raw, digest FROM retained_changes
        WHERE account_id = ? AND reason = 'dependency' AND kind IN ('save', 'locate')
        AND CASE WHEN json_valid(CAST(raw AS TEXT)) THEN coalesce(
          json_extract(CAST(raw AS TEXT), '$.item.itemId'), json_extract(CAST(raw AS TEXT), '$.itemId')
        ) END = ?
        """, arguments: [owner, item])
    for row in held {
      let raw: Data = row["raw"]
      let op: String = row["op"]
      guard OriginalPhoto.digest(raw) == row["digest"] as String?,
        let body = try? SyncRecordBody(kind: row["kind"], op: op, body: raw, owner: owner),
        body.directItem == item
      else { continue }
      try db.execute(
        sql: "DELETE FROM retained_changes WHERE account_id = ? AND op = ?", arguments: [owner, op])
    }
  }

  /// Deletes file copies only after the database released its final reference.
  func finishRemovedPhoto(item: UUID, photo: UUID) throws {
    try removeRecordThumbnails(photo)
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
      try removeRecordThumbnails(id)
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
