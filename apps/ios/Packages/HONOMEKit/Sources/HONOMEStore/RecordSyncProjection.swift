import Foundation
import GRDB
import HONOMEAPI

extension RecordStore {
  /// Applies a validated body without changing either the cursor or the raw body.
  func materializeSyncRecord(
    _ db: Database, body: SyncRecordBody, seq: Int, atMs: Int64 = recordMilliseconds(.now),
    removals: inout SyncRemovals, batch: ArrangementProjectionBatch? = nil
  ) throws {
    if let meal = body.creationMealID, let item = body.directItem, let save = body.saveID {
      guard try !isSyncRemoved(db, item: item) else {
        try purgeRemovedInbox(db, item: item, photos: [])
        return
      }
      try requirePairedSyncDecision(db, pair: body.pairedPlaceID, save: save, meal: meal)
    }
    switch body {
    case .save(let value):
      try receiveSyncSave(db, value, atMs: atMs, batch: batch)
    case .pick(let value):
      try receiveSyncPick(db, value, atMs: atMs, batch: batch)
    case .attach(let value):
      try receiveSyncAttach(db, value, seq: seq)
    case .write(let value, let name):
      try receiveSyncWrite(db, value, name: name, atMs: atMs, batch: batch)
    case .edit(let value):
      if try isSyncRemoved(db, item: value.itemId) {
        try purgeRemovedInbox(db, item: value.itemId, photos: [])
        return
      }
      guard try liveItemSavedMeal(db, item: value.itemId) != nil
      else { throw RecordSyncError.missingDependency }
      try projectItemEdit(db, value)
    case .arrange(let operation, let raw):
      try projectArrangement(db, operation: operation, raw: raw, madeHere: false, batch: batch)
      try releaseSyncMealWork(
        db, arrangement: operation, atMs: atMs, links: batch?.history?.mealLinks())
      try recheckPlaceAfterArrangement(db, operation: operation, seq: seq, atMs: atMs)
    case .mealMemo(let value):
      try projectMealMemo(db, value)
    case .place(let value):
      try receiveSyncPlace(db, value, seq: seq)
    case .locate(let value):
      guard try !isSyncRemoved(db, item: value.itemId) else {
        try purgeRemovedInbox(db, item: value.itemId, photos: [])
        return
      }
      guard
        let meal = try String.fetchOne(
          db,
          sql:
            "SELECT meal_id FROM memberships WHERE account_id = ? AND item_id = ? AND save_id = ?",
          arguments: [owner, value.itemId, value.saveId])
      else { throw RecordSyncError.missingDependency }
      try requirePairedSyncDecision(db, pair: value.pairedPlaceId, save: value.saveId, meal: meal)
      try receiveSyncLocation(db, value)
      try reconcileSplitLocations(db, save: value.saveId, atMs: recordMilliseconds(.now))
    case .roll(let value):
      try receiveSyncRoll(db, value)
    case .remove(let value):
      try receiveSyncRemoval(db, value, removals: &removals, batch: batch)
    case .voidRemove(let value):
      try db.execute(
        sql: "DELETE FROM removed_items WHERE account_id = ? AND item_id = ? AND op = ?",
        arguments: [owner, value.itemId, value.op])
      let lifted = db.changesCount > 0
      let groups = try Optional<String>.fetchAll(
        db,
        sql: """
          DELETE FROM outbox AS o WHERE account_id = ? AND kind = 'remove' AND op = ?
            AND EXISTS (SELECT 1 FROM outbox_items x WHERE x.account_id = o.account_id
              AND x.op = o.op AND x.item_id = ?)
          RETURNING save_group
          """, arguments: [owner, value.op, value.itemId])
      removals.saveGroups.formUnion(groups.compactMap { $0 })
      guard lifted else { return }
      try refreshArrangements(db, items: [value.itemId], batch: batch)
      // Retain only sequence and item identity while the deletion is in effect.
      try db.execute(
        sql: """
          UPDATE inbox SET restore_requested = 1
          WHERE account_id = ? AND suppressed_item_id = ? AND reason IS NOT ?
          """, arguments: [owner, value.itemId, Self.saveReceiptAwaitingList])
    }
  }

  /// Defers a primary operation until its paired choice is in the same local transaction.
  func requirePairedSyncDecision(
    _ db: Database, pair: String?, save: String, meal: String
  ) throws {
    guard let pair else { return }
    guard
      let row = try Row.fetchOne(
        db, sql: "SELECT kind, raw, digest, applied FROM inbox WHERE account_id = ? AND op = ?",
        arguments: [owner, pair])
    else { throw RecordSyncError.missingDependency }
    if row["kind"] as String == "purged" { return }
    if row["kind"] as String == "place", row["applied"] as Bool,
      (row["raw"] as Data?) == nil,
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM place_decisions
            WHERE account_id = ? AND decision_id = ? AND save_id = ? AND meal_id = ?)
          """, arguments: [owner, pair, save, meal]) == true
    {
      return
    }

    guard let raw: Data = row["raw"], OriginalPhoto.digest(raw) == row["digest"] as String?,
      let decoded = try? SyncRecordBody(kind: row["kind"], op: pair, body: raw, owner: owner),
      case .place(let place) = decoded,
      place.saveId == save, place.decision.mealId == meal
    else { throw RecordSyncError.missingDependency }
    try validateSyncPlace(db, place)
  }

  /// Installs a first save and reuses the local competing-save transaction when applicable.
  func receiveSyncSave(
    _ db: Database, _ value: SaveRecordBody, atMs: Int64, batch: ArrangementProjectionBatch? = nil
  ) throws {
    let record = PhotoRecord(value)
    let item = record.itemID
    try validateReceivedPhoto(db, record)
    let priorSave = try String.fetchOne(
      db, sql: "SELECT save_id FROM items WHERE account_id = ? AND item_id = ?",
      arguments: [owner, item])
    if let priorSave {
      if priorSave != record.saveID {
        try adoptCompetingSave(db, accepted: value, atMs: recordMilliseconds(.now), batch: batch)
      }
      let canonical = try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM items i JOIN item_photos p USING (account_id, item_id)
            JOIN memberships m USING (account_id, item_id)
            WHERE i.account_id = ? AND i.item_id = ? AND i.save_id = ?
              AND p.photo_id = ? AND m.meal_id = ?
          )
          """,
        arguments: [owner, item, record.saveID, record.photo.photoId, value.membership.mealId])
      guard canonical == true else { throw RecordSyncError.invalidBody }
    } else {
      try ensureSavedMeal(db, meal: value.membership.mealId)
      try preserveShownPlace(db, accepted: value)
      try insertSave(db, body: value, batch: batch)
    }
    try releaseSyncMealWork(db, item: item, savedMeal: value.membership.mealId, atMs: atMs)
    try projectAwaitingSyncPhoto(db, record, itemAt: value.item.at)
  }

  /// Photo contents may match across devices, but each selection creates a separate item.
  func receiveSyncPick(
    _ db: Database, _ value: PickRecordBody, atMs: Int64, batch: ArrangementProjectionBatch? = nil
  ) throws {
    let record = PhotoRecord(value)
    let item = record.itemID
    let meal = value.membership.mealId
    let photo = record.photo.photoId
    try validateReceivedPhoto(db, record)
    if let prior = try Row.fetchOne(
      db,
      sql: """
        SELECT i.save_id, i.method, m.meal_id, m.counts_as_latest, p.photo_id, e.value AS name
        FROM items i LEFT JOIN memberships m USING (account_id, item_id, save_id)
        LEFT JOIN item_photos p USING (account_id, item_id, save_id)
        LEFT JOIN item_edits e ON e.account_id = i.account_id AND e.item_id = i.item_id
          AND e.op = i.save_id AND e.field = 'name'
        WHERE i.account_id = ? AND i.item_id = ?
        """, arguments: [owner, item])
    {
      let name: String? = prior["name"]
      guard prior["save_id"] as String == record.saveID,
        prior["method"] as String == value.item.method,
        prior["meal_id"] as String? == meal, prior["photo_id"] as String? == photo,
        prior["counts_as_latest"] as Bool? == value.membership.countsAsLatest,
        name.map({ Data($0.utf8) }) == value.name?.value.map({ Data($0.utf8) })
      else { throw RecordSyncError.invalidBody }
    } else {
      guard
        try Bool.fetchOne(
          db,
          sql: "SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ?)",
          arguments: [owner, photo]) == false
      else { throw RecordSyncError.invalidBody }
      try ensureSavedMeal(db, meal: meal)
      try insertSavedItem(db, value.item)
      try insertRecordPhoto(db, record, ordinal: 0, itemAt: value.item.at)
      try insertSavedMembership(
        db, value.membership, countsAsLatest: value.membership.countsAsLatest)
      try insertLocation(db, recordWireCopy(value.location))
      try insertPickedPhotoSource(db, record, source: value.source)
      if let name = value.name?.value {
        try insertItemEditField(
          db, op: record.saveID, item: item, field: "name", value: name,
          changedAt: recordMilliseconds(value.changedAt))
      }
      try refreshArrangements(db, items: [item], batch: batch)
    }
    try releaseSyncMealWork(db, item: item, savedMeal: meal, atMs: atMs)
    try projectAwaitingSyncPhoto(db, record, itemAt: value.item.at)
  }

  /// Links the photo to its original item even when the item is displayed in a group.
  func receiveSyncAttach(_ db: Database, _ value: AttachRecordBody, seq: Int?) throws {
    let record = PhotoRecord(value)
    let item = record.itemID
    if try isSyncRemoved(db, item: item) {
      try purgeRemovedInbox(db, item: item, photos: [])
      return
    }
    guard
      let itemAt = try Int64.fetchOne(
        db,
        sql: """
          SELECT i.at FROM items i JOIN memberships USING (account_id, item_id, save_id)
          WHERE i.account_id = ? AND i.item_id = ?
          """, arguments: [owner, item])
    else { throw RecordSyncError.missingDependency }
    try validateReceivedPhoto(db, record)
    let photo = record.photo.photoId
    let prior = try Row.fetchOne(
      db, sql: "SELECT item_id, save_id FROM item_photos WHERE account_id = ? AND photo_id = ?",
      arguments: [owner, photo])
    if let prior {
      guard prior["item_id"] as String == item, prior["save_id"] as String == record.saveID
      else { throw RecordSyncError.invalidBody }
    } else {
      let next =
        try Int.fetchOne(
          db,
          sql:
            "SELECT coalesce(max(ordinal) + 1, 0) FROM item_photos WHERE account_id = ? AND item_id = ?",
          arguments: [owner, item]) ?? 0
      try insertRecordPhoto(db, record, ordinal: next, itemAt: recordDate(itemAt))
      try insertPickedPhotoSource(db, record, source: value.source)
      try insertAttachedPhotoLocation(db, photo: photo, value.photoLocation)
    }
    try orderAttachedPhotos(db, record: record, seq: seq)
    try projectAwaitingSyncPhoto(db, record, itemAt: recordDate(itemAt))
  }

  private func insertAttachedPhotoLocation(
    _ db: Database, photo: String, _ location: AttachRecordBodyPhotoLocation
  ) throws {
    let position = location.position
    let region = location.region
    try db.execute(
      sql: """
        INSERT INTO photo_locations (account_id, photo_id, state, lat, lon, accuracy_m,
          measured_at, reduced, dataset_year, area_code, level, original_name, label,
          dictionary_version, resolved_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, photo, location.state.rawValue, position?.lat, position?.lon, position?.accuracyM,
        position?.measuredAt.map(recordMilliseconds), position?.reduced, region?.datasetYear,
        region?.areaCode, region?.level.rawValue, region?.originalName, region?.label,
        region?.dictionaryVersion, location.resolvedAt.map(recordMilliseconds),
      ])
  }

  private func insertPickedPhotoSource(
    _ db: Database, _ record: PhotoRecord, source: some SelectedPhotoSource
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO photo_sources (account_id, photo_id, install_id, local_id,
          original_sha256, original_type) VALUES (?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, record.photo.photoId, record.installID, source.localId,
        source.originalSha256, source.originalType,
      ])
  }

  private func validateReceivedPhoto(_ db: Database, _ record: PhotoRecord) throws {
    let photo = record.photo
    guard
      let prior = try Row.fetchOne(
        db,
        sql: """
          SELECT sha256, byte_count, media_type, pixel_w, pixel_h, orientation
          FROM photos WHERE account_id = ? AND photo_id = ?
          """, arguments: [owner, photo.photoId])
    else { return }
    guard prior["sha256"] as String == photo.sha256,
      prior["byte_count"] as Int == photo.byteCount,
      prior["media_type"] as String == photo.mediaType.rawValue,
      prior["pixel_w"] as Int == photo.pixelW, prior["pixel_h"] as Int == photo.pixelH,
      prior["orientation"] as Int == photo.orientation
    else { throw RecordSyncError.invalidBody }
  }

  private func projectAwaitingSyncPhoto(_ db: Database, _ record: PhotoRecord, itemAt: Date) throws
  {
    let photo = record.photo.photoId
    try db.execute(
      sql: """
        INSERT INTO local_photos (account_id, photo_id, needs_upload, last_use, state)
        VALUES (?, ?, 0, ?, 'awaiting')
        ON CONFLICT (account_id, photo_id) DO UPDATE SET
          state = 'awaiting' WHERE state = 'cleanup'
        """,
      arguments: [
        owner, photo, recordMilliseconds(itemAt),
      ])
    try protectSyncOriginal(db, photo: photo)
  }

  func receiveSyncWrite(
    _ db: Database, _ value: WriteRecordBody, name: String, atMs: Int64,
    batch: ArrangementProjectionBatch? = nil
  ) throws {
    let item = value.item.itemId
    let meal = value.membership.mealId
    let prior = try Row.fetchOne(
      db,
      sql: """
        SELECT i.save_id, i.method, m.meal_id, e.value AS name
        FROM items i LEFT JOIN memberships m USING (account_id, item_id, save_id)
        LEFT JOIN item_edits e ON e.account_id = i.account_id AND e.item_id = i.item_id
          AND e.op = i.save_id AND e.field = 'name'
        WHERE i.account_id = ? AND i.item_id = ?
        """, arguments: [owner, item])
    if let prior {
      guard prior["save_id"] as String == value.saveId,
        prior["method"] as String == value.item.method,
        prior["meal_id"] as String? == meal, let priorName: String = prior["name"],
        priorName.utf8.elementsEqual(name.utf8)
      else { throw RecordSyncError.invalidBody }
    } else {
      try ensureSavedMeal(db, meal: meal)
      try insertSavedItem(db, value.item)
      try insertSavedMembership(db, value.membership)
      if let location = value.location { try insertLocation(db, recordWireCopy(location)) }
      try insertItemEditField(
        db, op: value.saveId, item: item, field: "name", value: name,
        changedAt: recordMilliseconds(value.changedAt))
      try preserveShownPlace(
        db, decision: try value.shownDecision.map { try recordWireCopy($0) },
        shop: try value.shownShop.map { try recordWireCopy($0) })
      try refreshArrangements(db, items: [item], batch: batch)
    }
    try releaseSyncMealWork(db, item: item, savedMeal: meal, atMs: atMs)
  }

  /// A save entry proves the record exists. Only a verified original can release this local copy.
  func protectSyncOriginal(_ db: Database, photo: String, recordFirst: Bool = false) throws {
    try db.execute(
      sql: """
        UPDATE local_photos SET needs_upload = 1, confirmed_epoch = NULL
        WHERE account_id = ? AND photo_id = ?
          AND ((state IN ('available', 'corrupt') AND nullif(path, '') IS NOT NULL) OR needs_upload = 1)
          AND (needs_upload = 0 OR confirmed_epoch IS NOT NULL)
          AND (? OR needs_upload = 1 OR confirmed_epoch IS NULL
            OR confirmed_epoch IS NOT (SELECT epoch FROM sync_state WHERE account_id = ?))
        """, arguments: [owner, photo, recordFirst, owner])
  }

  /// Checks immutable decision and shop identities before updating a known decision's sequence.
  private func validateSyncPlace(_ db: Database, _ value: PlaceRecordBody) throws {
    let meal = value.decision.mealId
    if let stored = try String.fetchOne(
      db, sql: "SELECT meal_id FROM place_decisions WHERE account_id = ? AND decision_id = ?",
      arguments: [owner, value.op])
    {
      guard stored == meal else { throw RecordSyncError.invalidBody }
      let local = try readDecision(db, id: value.op, meal: meal)
      let wire = try recordWireCopy(local.decision, as: PlaceRecordBodyDecision.self)
      guard wire == value.decision else { throw RecordSyncError.invalidBody }
    }
    if let shop = value.shop,
      try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM shops WHERE account_id = ? AND shop_id = ?)",
        arguments: [owner, shop.shopId]) == true
    {
      let stored = try readShop(db, id: shop.shopId)
      guard stored.name == shop.name, stored.createdOp == shop.createdOp,
        stored.saveId == shop.saveId,
        recordMilliseconds(stored.createdAt) == recordMilliseconds(shop.createdAt)
      else { throw RecordSyncError.invalidBody }
    }
  }

  /// Assigns the server order and uses the same column representation as the save's viewed choice.
  private func receiveSyncPlace(_ db: Database, _ value: PlaceRecordBody, seq: Int) throws {
    try validateSyncPlace(db, value)
    let d = value.decision
    let r = d.region
    try db.execute(
      sql: "INSERT INTO meals VALUES (?, ?) ON CONFLICT DO NOTHING", arguments: [owner, d.mealId])
    if let shop = value.shop {
      let p = shop.position
      try db.execute(
        sql: """
          INSERT INTO shops (account_id, shop_id, name, created_at, created_op, save_id, lat, lon,
            accuracy_m, measured_at, source, reduced)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT (account_id, shop_id) DO UPDATE SET
            lat = excluded.lat, lon = excluded.lon, accuracy_m = excluded.accuracy_m,
            measured_at = excluded.measured_at, source = excluded.source, reduced = excluded.reduced
          WHERE shops.lat IS NULL AND excluded.lat IS NOT NULL
          """,
        arguments: [
          owner, shop.shopId, shop.name, recordMilliseconds(shop.createdAt), shop.createdOp,
          shop.saveId, p?.lat, p?.lon, p?.accuracyM, p?.measuredAt.map(recordMilliseconds),
          p?.source.rawValue, p?.reduced,
        ])
    }
    try db.execute(
      sql: """
        INSERT INTO place_decisions (account_id, decision_id, meal_id, save_id, kind, shop_id,
          dataset_year, area_code, level, original_name, label, dictionary_version,
          origin, surface, selected_at, previous_id, depth, seq)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, decision_id) DO UPDATE SET seq = excluded.seq
        """,
      arguments: [
        owner, d.decisionId, d.mealId, d.saveId, d.kind.rawValue, d.shopId,
        r?.datasetYear, r?.areaCode, r?.level.rawValue, r?.originalName, r?.label,
        r?.dictionaryVersion, d.origin.rawValue, d.surface.rawValue,
        recordMilliseconds(d.selectedAt),
        d.previousId, d.depth, seq,
      ])
  }

  /// Replaces a losing local measurement after the server accepts the one terminal result.
  func receiveSyncLocation(_ db: Database, _ value: LocateRecordBody) throws {
    let pending = try String.fetchAll(
      db,
      sql: """
        SELECT op FROM outbox WHERE account_id = ? AND kind = 'locate' AND save_id = ? AND op <> ?
        """, arguments: [owner, value.saveId, value.op])
    for op in pending {
      // Its place remains an independent operation with the original ID, body and save ID.
      try archiveCompetingOperation(db, op: op, item: value.itemId, adopted: value.saveId)
    }
    try db.execute(
      sql: """
        DELETE FROM item_locations WHERE account_id = ? AND item_id = ? AND save_id = ?
          AND op NOT IN (?, ?)
        """, arguments: [owner, value.itemId, value.saveId, value.saveId, value.op])
    let exists = try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM item_locations WHERE account_id = ? AND item_id = ? AND op = ?)
        """, arguments: [owner, value.itemId, value.op])
    if exists == false {
      try insertLocation(db, recordWireCopy(value.location, as: SaveRecordBodyLocation.self))
    }
    try db.execute(
      sql: "DELETE FROM pending_fixes WHERE account_id = ? AND item_id = ?",
      arguments: [owner, value.itemId])
  }

  /// Applies a camera-roll receipt without modifying this installation's write job.
  private func receiveSyncRoll(_ db: Database, _ value: RollRecordBody) throws {
    let link = try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ? AND save_id = ?)
        """, arguments: [owner, value.photoId, value.saveId])
    if link == false {
      let item = try String.fetchOne(
        db,
        sql: """
          SELECT r.item_id FROM inbox i JOIN removed_items r
            ON r.account_id = i.account_id AND r.item_id = i.suppressed_item_id
          WHERE i.account_id = ? AND i.op = ? AND i.kind IN (\(PhotoRecord.kindsSQL))
          UNION ALL SELECT item_id FROM removed_items WHERE account_id = ? AND photo_id = ?
          LIMIT 1
          """, arguments: [owner, value.saveId, owner, value.photoId])
      if item == nil {
        let purged = try Bool.fetchOne(
          db, sql: "SELECT kind = 'purged' FROM inbox WHERE account_id = ? AND op = ?",
          arguments: [owner, value.saveId])
        guard purged == true else { throw RecordSyncError.missingDependency }
      }
      try db.execute(
        sql: """
          UPDATE inbox SET raw = NULL, digest = NULL, suppressed_item_id = ?, restore_requested = 0
          WHERE account_id = ? AND op = ?
          """, arguments: [item, owner, value.op])
      return
    }
    try db.execute(
      sql: "INSERT INTO roll_results VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING",
      arguments: [
        owner, value.photoId, value.installId, value.op, value.saveId, value.state.rawValue,
        value.localId, value.cloudId, recordMilliseconds(value.finishedAt),
      ])
  }

  /// Checks the local deletion record before any projection can reopen a deleted item.
  func isSyncRemoved(_ db: Database, item: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM removed_items WHERE account_id = ? AND item_id = ?)
        """, arguments: [owner, item]) == true
  }

  /// Applies a deletion and lets the caller clean up files after the transaction commits.
  @discardableResult
  func receiveSyncRemoval(
    _ db: Database, _ value: RemoveRecordBody, confirmed: Bool = true,
    removals: inout SyncRemovals, batch: ArrangementProjectionBatch? = nil
  ) throws -> String? {
    let item = value.itemId
    let meal = try liveItemSavedMeal(db, item: item)
    let displayedMeal = try String.fetchOne(
      db,
      sql: """
        SELECT lead.meal_id FROM record_memberships m
        JOIN record_memberships lead ON lead.account_id = m.account_id AND lead.item_id = m.lead_id
        WHERE m.account_id = ? AND m.item_id = ?
        """, arguments: [owner, item])
    let removedFrom =
      try meal
      ?? String.fetchOne(
        db, sql: "SELECT meal_id FROM outbox WHERE account_id = ? AND op = ? AND kind = 'remove'",
        arguments: [owner, value.op])
    if let removedFrom {
      try db.execute(
        sql:
          "UPDATE inbox SET removal_meal_id = ? WHERE account_id = ? AND op = ? AND kind = 'remove'",
        arguments: [removedFrom, owner, value.op])
    }
    guard let itemID = UUID(uuidString: item) else { throw RecordSyncError.invalidBody }
    let visible =
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ?)
            OR EXISTS (SELECT 1 FROM drafts WHERE account_id = ? AND item_id = ?)
          """, arguments: [owner, item, owner, item]) == true
    let saved = try String.fetchOne(
      db, sql: "SELECT save_id FROM items WHERE account_id = ? AND item_id = ?",
      arguments: [owner, item])
    let creationPhoto = try creationPhotoForRemoval(db, item: item)
    let originalGroup = try collectRemovalSaveGroups(db, item: item, into: &removals.saveGroups)
    let keys = try String.fetchAll(
      db,
      sql: """
        SELECT photo_id FROM item_photos WHERE account_id = ? AND item_id = ?
        UNION SELECT photo_id FROM drafts WHERE account_id = ? AND item_id = ?
        """, arguments: [owner, item, owner, item])
    try db.execute(
      sql: "DELETE FROM item_photos WHERE account_id = ? AND item_id = ?", arguments: [owner, item])
    var retired: [UUID] = []
    for key in keys {
      if try !hasOtherOriginalReference(db, photo: key, item: item),
        let photo = UUID(uuidString: key)
      {
        _ = try retireLocalPhoto(db, key: key)
        retired.append(photo)
        removals.files.append(.init(itemID: itemID, photoID: photo))
      }
    }
    let now = recordMilliseconds(.now)
    try db.execute(
      sql: """
        INSERT INTO removed_items VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, item_id) DO UPDATE SET
          op = excluded.op, removed_at = excluded.removed_at,
          accepted_at = coalesce(removed_items.accepted_at, excluded.accepted_at),
          photo_id = coalesce(excluded.photo_id, removed_items.photo_id)
        """,
      arguments: [
        owner, item, value.op, recordMilliseconds(value.removedAt), confirmed ? now : nil,
        value.photoId
          ?? creationPhoto.flatMap { key in retired.contains { $0.recordKey == key } ? key : nil },
      ])
    if confirmed {
      try dropRetainedRemovedDependencies(db, item: item)
      try db.execute(
        sql: """
          DELETE FROM outbox WHERE account_id = ? AND kind = 'remove'
          AND op IN (SELECT op FROM outbox_items WHERE account_id = ? AND item_id = ?)
          """, arguments: [owner, owner, item])
    }
    try dropItemWork(db, item: item, inFlight: true, atMs: now, saveGroups: &removals.saveGroups)
    try purgeRemovedInbox(db, item: item, photos: retired)
    for table in [
      "pending_fixes", "drafts", "memberships", "item_locations", "superseded", "items",
    ] {
      try db.execute(
        sql: "DELETE FROM \(table) WHERE account_id = ? AND item_id = ?",
        arguments: [owner, item])
    }
    try refreshArrangements(db, items: [item], batch: batch)
    let touchedMeals = Set([meal, displayedMeal, removedFrom].compactMap { $0 })
    var memoMeals: Set<String> = []
    if !touchedMeals.isEmpty {
      var links = try batch?.history?.mealLinks() ?? arrangementMealLinks(db)
      for touched in touchedMeals {
        let target = links.target(touched)
        memoMeals.formUnion(links.sources(for: target).memoOrder)
      }
    }
    for meal in memoMeals {
      try relinkMealMemoOutbox(db, meal: meal)
      try purgeEmptyMealMemo(db, meal: meal)
    }
    if let saved {
      try db.execute(
        sql: "DELETE FROM roll_results WHERE account_id = ? AND save_id = ?",
        arguments: [owner, saved])
    }
    if visible { removals.items.append(itemID) }
    return originalGroup
  }
}
