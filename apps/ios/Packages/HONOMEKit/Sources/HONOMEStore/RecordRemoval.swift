import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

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

public enum RecordRemovalTarget: Equatable, Sendable {
  case item(UUID)
  case meal(UUID)
}

/// The exact selection shown before a destructive action. Items are newest first.
public struct RecordRemovalConfirmation: Equatable, Sendable {
  public struct Item: Equatable, Sendable {
    public let id: UUID
    public let name: String?
    public let photos: [Photo]
  }

  public struct Photo: Hashable, Sendable {
    public let id: UUID
    public let isInCameraRoll: Bool
  }

  public let target: RecordRemovalTarget
  public let mealID: UUID
  public let items: [Item]
  public let latestMemoOp: String?
  public let hasMealMemo: Bool
  public let allItemsKnown: Bool
  fileprivate let mealItemKeys: Set<String>
  fileprivate let ticket: SessionTicket

  public var clearsMealMemo: Bool {
    if case .meal = target { return true }
    return mealItemKeys.count == 1
  }
  public var canRemove: Bool { allItemsKnown || !clearsMealMemo }

  fileprivate var itemIDs: Set<UUID> { Set(items.map(\.id)) }

  fileprivate func matches(_ shown: Self) -> Bool {
    mealItemKeys == shown.mealItemKeys && latestMemoOp == shown.latestMemoOp
      && photosByItem == shown.photosByItem
  }

  private var photosByItem: [UUID: Set<Photo>] {
    items.reduce(into: [:]) { $0[$1.id] = Set($1.photos) }
  }
}

public enum RecordConfirmedRemoval: Sendable {
  case removed(RecordRemoval)
  case confirmationChanged(RecordRemovalConfirmation)
  case noTarget
}

private struct RemovedItemWork {
  var files: [CaptureFileName] = []
  var photos: [UUID] = []
  var transfers: [UUID] = []
}

enum RecordMutationBoundary: Codable, CaseIterable, Sendable {
  case beforeCommit, afterCommit
}

extension RecordStorage {
  /// Reads the pinned item's meal or the selected meal, including links to photos still in transit.
  public func removalConfirmation(for target: RecordRemovalTarget) throws
    -> RecordRemovalConfirmation?
  {
    try access { store in
      try store.read { db, _ in try store.removalConfirmation(db, target: target) }
    }
  }

  /// Commits only the selection the caller showed. A refreshed selection needs another confirmation.
  public func remove(_ shown: RecordRemovalConfirmation, request: RecordReadRequest) throws
    -> RecordConfirmedRemoval
  {
    let outcome = try access { try $0.remove(shown, request: request) }
    if case .removed = outcome {
      for item in shown.items { notifyLocation(.cancelled(item.id)) }
    }
    return outcome
  }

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
    if removal.committedRemoval { notifyLocation(.cancelled(itemID)) }
    return removal
  }
}

extension RecordStore {
  func remove(
    _ shown: RecordRemovalConfirmation, request: RecordReadRequest,
    probe: (RecordMutationBoundary) throws -> Void = { _ in }
  ) throws -> RecordConfirmedRemoval {
    let (outcome, work) = try write { db, _ -> (RecordConfirmedRemoval, RemovedItemWork?) in
      try Task.checkCancellation()
      guard shown.ticket == ticket else { throw RecordStoreError.wrongSession }
      guard let current = try removalConfirmation(db, target: shown.target),
        current.mealID == shown.mealID,
        !shown.itemIDs.isDisjoint(with: current.itemIDs)
      else { return (.noTarget, nil) }
      guard shown.canRemove, current.canRemove, current.matches(shown) else {
        return (.confirmationChanged(current), nil)
      }
      let (result, work) = try commitRemoval(
        db, items: shown.items, meal: current.mealID.recordKey, request: request)
      try probe(.beforeCommit)
      return (.removed(result), work)
    }
    if let work {
      try probe(.afterCommit)
      finishRemoval(work)
    }
    return outcome
  }

  /// Preserves the single-item entry point while using the same local transaction as batch removal.
  func removeItem(
    _ itemID: UUID, request: RecordReadRequest,
    expected: RecordRemovalContext? = nil,
    probe: (RecordMutationBoundary) throws -> Void = { _ in }
  ) throws -> RecordRemoval {
    let item = itemID.recordKey
    let (result, work) = try write { db, _ -> (RecordRemoval, RemovedItemWork?) in
      if try isSyncRemoved(db, item: item) {
        let snapshot = try snapshot(db, request: request)
        let closed = try request.mealID.map { try liveItemKeys(db, meal: $0.recordKey).isEmpty }
        return (
          .init(
            snapshot: snapshot, closedMeal: closed ?? false, wasInCameraRoll: false,
            cancelledTransfers: [], committedRemoval: false, retiredPhotos: []), nil
        )
      }
      guard let context = try removalContext(db, item: item, request: request) else {
        throw RecordStoreError.notFound
      }
      if let expected {
        guard expected == context else { throw RecordMemoError.removalConfirmationChanged }
      } else if context.isLastItem && context.hasMealMemo {
        throw RecordMemoError.removalConfirmationChanged
      }
      let meal = context.mealID.recordKey
      let items = try removalItems(db, meal: meal, item: item)
      let committed = try commitRemoval(db, items: items, meal: meal, request: request)
      try probe(.beforeCommit)
      return committed
    }
    try probe(.afterCommit)
    if let work { finishRemoval(work) }
    return result
  }

  fileprivate func removalConfirmation(_ db: Database, target: RecordRemovalTarget) throws
    -> RecordRemovalConfirmation?
  {
    let meal: String
    let item: String?
    switch target {
    case .item(let id):
      guard let key = try liveItemMeal(db, item: id.recordKey) else { return nil }
      meal = key
      item = id.recordKey
    case .meal(let id):
      meal = id.recordKey
      item = nil
    }
    let keys = Set(try liveItemKeys(db, meal: meal))
    guard !keys.isEmpty, let mealID = UUID(uuidString: meal) else { return nil }
    let items = try removalItems(db, meal: meal, item: item)
    guard !items.isEmpty else { return nil }
    let memo = try latestMealMemo(db, meal: meal)
    let allItemsKnown =
      try allRemovalItemsKnown(db, meal: meal)
      && (item != nil || Set(items.map { $0.id.recordKey }) == keys)
    return .init(
      target: target, mealID: mealID, items: items, latestMemoOp: memo?.op,
      hasMealMemo: memo?.value != nil, allItemsKnown: allItemsKnown,
      mealItemKeys: keys, ticket: ticket)
  }

  private func allRemovalItemsKnown(_ db: Database, meal: String) throws -> Bool {
    let position = try syncPosition(db)
    if position.initialDone && position.mode != .compare { return true }
    // A locally created meal that has never been sent cannot yet have remote members.
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
          JOIN outbox b ON b.account_id = i.account_id AND b.op = i.save_id
          WHERE m.account_id = ? AND m.meal_id = ? AND m.action = 'new'
            AND i.install_id = (SELECT install_id FROM install WHERE id = 1)
            AND b.kind = 'save' AND b.attempts = 0 AND b.accepted_seq IS NULL
        ) OR (? AND NOT EXISTS (
          SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
          WHERE m.account_id = ? AND m.meal_id = ?
            AND i.install_id <> (SELECT install_id FROM install WHERE id = 1)
        ))
        """, arguments: [owner, meal, position.epoch == nil, owner, meal]) == true
  }

  private func removalItems(_ db: Database, meal: String, item: String?) throws
    -> [RecordRemovalConfirmation.Item]
  {
    let photos = try Row.fetchAll(
      db,
      sql: """
        SELECT p.item_id, p.photo_id, EXISTS (
          SELECT 1 FROM roll_jobs j WHERE j.account_id = p.account_id AND j.photo_id = p.photo_id
            AND j.install_id = (SELECT install_id FROM install WHERE id = 1) AND j.state = 'written'
            AND j.local_id <> '' AND j.uncertain = 0
        ) AS in_camera_roll
        FROM item_photos p JOIN memberships m USING (account_id, item_id)
        WHERE m.account_id = ? AND m.meal_id = ? AND (? IS NULL OR p.item_id = ?)
        ORDER BY p.item_id, p.ordinal
        """, arguments: [owner, meal, item, item]
    )
    let photosByItem = Dictionary(grouping: photos, by: { $0["item_id"] as String })
    return try recordItems(db, meal: meal).filter { item == nil || $0.id.recordKey == item }.map {
      view in
      let linked = (photosByItem[view.id.recordKey] ?? []).compactMap {
        row -> RecordRemovalConfirmation.Photo? in
        guard let id = UUID(uuidString: row["photo_id"]) else { return nil }
        return .init(id: id, isInCameraRoll: row["in_camera_roll"])
      }
      return .init(id: view.id, name: view.name, photos: linked)
    }
  }

  private func commitRemoval(
    _ db: Database, items: [RecordRemovalConfirmation.Item], meal: String,
    request: RecordReadRequest
  ) throws -> (RecordRemoval, RemovedItemWork) {
    var work = RemovedItemWork()
    for item in items {
      try removeConfirmedItem(db, item: item, meal: meal, atMs: request.nowMs, work: &work)
    }
    try relinkMealMemoOutbox(db, meal: meal)
    let closed = try liveItemKeys(db, meal: meal).isEmpty
    if closed {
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
    _ = try Self.refreshSyncTiming(db, owner: owner, atMs: request.nowMs)
    let snapshot = try snapshot(db, request: request)
    try Task.checkCancellation()
    let result = RecordRemoval(
      snapshot: snapshot, closedMeal: closed,
      wasInCameraRoll: items.contains { $0.photos.contains(where: \.isInCameraRoll) },
      cancelledTransfers: work.transfers, committedRemoval: true, retiredPhotos: work.photos)
    return (result, work)
  }

  private func removeConfirmedItem(
    _ db: Database, item: RecordRemovalConfirmation.Item, meal: String, atMs: Int64,
    work: inout RemovedItemWork
  ) throws {
    let key = item.id.recordKey
    let inFlight =
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM transfers t JOIN item_photos p USING (account_id, photo_id)
            WHERE t.account_id = ? AND p.item_id = ? AND t.direction = 'upload'
          )
          """, arguments: [owner, key]) == true
    var retired: [UUID] = []
    for photo in item.photos {
      work.files.append(.init(itemID: item.id, photoID: photo.id))
      let photoKey = photo.id.recordKey
      let shared =
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ?
                AND item_id <> ?)
              OR EXISTS (SELECT 1 FROM drafts WHERE account_id = ? AND photo_id = ?
                AND item_id <> ? AND status <> 'discarded')
            """, arguments: [owner, photoKey, key, owner, photoKey, key]) == true
      guard !shared else { continue }
      if let path = try String.fetchOne(
        db, sql: "SELECT path FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, photoKey]),
        let file = CaptureFileName(URL(fileURLWithPath: path)),
        file.photoID == photo.id, file.itemID != item.id, try isSyncRemoved(db, item: file.item)
      {
        work.files.append(file)
      }
      retired.append(photo.id)
    }
    let op = try UUID.recordID(atMs: atMs).recordKey
    let now = recordDate(atMs)
    let body = RemoveRecordBody(
      owner: owner, op: op, changedAt: now, itemId: key, removedAt: now,
      photoId: retired.first?.recordKey)
    try db.execute(
      sql: """
        INSERT INTO removed_items (account_id, item_id, op, removed_at, photo_id) VALUES (?, ?, ?, ?, ?)
        """, arguments: [owner, key, op, atMs, body.photoId])
    try dropItemWork(db, item: key, inFlight: inFlight, atMs: atMs)
    try purgeRemovedInbox(db, item: key, photos: retired)
    try db.execute(
      sql: "DELETE FROM item_photos WHERE account_id = ? AND item_id = ?", arguments: [owner, key])
    try db.execute(
      sql: """
        DELETE FROM roll_results WHERE account_id = ? AND save_id IN (
          SELECT save_id FROM items WHERE account_id = ? AND item_id = ?
        )
        """, arguments: [owner, owner, key])
    for table in [
      "pending_fixes", "drafts", "memberships", "item_locations", "superseded", "items",
    ] {
      try db.execute(
        sql: "DELETE FROM \(table) WHERE account_id = ? AND item_id = ?", arguments: [owner, key])
    }
    try refreshArrangements(db, items: [key])
    try enqueue(
      db, body: body, op: op, kind: body.kind, save: nil, meal: meal, atMs: atMs, items: [key])
    for photo in retired {
      if let transfer = try retireLocalPhoto(db, key: photo.recordKey) {
        work.transfers.append(transfer)
      }
    }
    work.photos.append(contentsOf: retired)
  }

  private func finishRemoval(_ work: RemovedItemWork) {
    let retired = Set(work.photos)
    var finished: Set<CaptureFileName> = []
    for file in work.files where retired.contains(file.photoID) && finished.insert(file).inserted {
      // The committed tombstones and cleanup rows let the next launch finish interrupted unlink.
      try? finishRemovedPhoto(item: file.itemID, photo: file.photoID)
    }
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
        ON CONFLICT (account_id, photo_id) DO UPDATE SET needs_upload = 0, state = 'cleanup',
          path = NULL, confirmed_epoch = NULL, first_upload = NULL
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
