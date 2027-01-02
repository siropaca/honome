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
  fileprivate let removedItemIDs: [UUID]
}

public struct RecordRemovalContext: Equatable, Sendable {
  public let mealID: UUID
  public let isCurrentMeal: Bool
  public let isLastItem: Bool
  public let hasMealMemo: Bool
  fileprivate let confirmation: RecordRemovalConfirmation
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
    public let atMs: Int64
    public let photos: [Photo]
    public let memberIDs: [UUID]
    public let writtenWithoutPhotoCount: Int
    fileprivate let pairOp: UUID?
    fileprivate let writtenMemberNames: [UUID: Data]

    public var memberCount: Int { memberIDs.count }
    public var hasWrittenWithoutPhoto: Bool { writtenWithoutPhotoCount > 0 }
    public var isWrittenWithoutPhoto: Bool { writtenWithoutPhotoCount == memberCount }
  }

  public struct Photo: Hashable, Sendable {
    public let id: UUID
    public let itemID: UUID
    public let itemAtMs: Int64
    public let isInCameraRoll: Bool
  }

  public let target: RecordRemovalTarget
  public let mealID: UUID
  public let items: [Item]
  public let allItemsKnown: Bool
  fileprivate let mealItemIDs: Set<UUID>
  fileprivate let sourceMeals: [String]
  fileprivate let mealMemos: [String: MealMemoEdit]
  fileprivate let itemMemoOps: Set<String>
  fileprivate let ticket: SessionTicket

  public var latestMemoOp: String? { mealMemos[mealID.recordKey]?.op }
  public var hasMealMemo: Bool { mealMemos.values.contains { $0.value != nil } }
  public var photoCount: Int { items.reduce(0) { $0 + $1.photos.count } }
  public var memberCount: Int { items.reduce(0) { $0 + $1.memberCount } }
  public var writtenWithoutPhotoCount: Int { items.reduce(0) { $0 + $1.writtenWithoutPhotoCount } }
  public var isWrittenOnly: Bool { writtenWithoutPhotoCount == memberCount }

  public struct Preview: Sendable {
    public let item: Item
    public let photo: Photo?

    fileprivate var order: (Int64, String) {
      (photo?.itemAtMs ?? item.atMs, (photo?.itemID ?? item.id).recordKey)
    }
  }

  /// Previews in item order, interleaving the photos of grouped dishes with the other dishes.
  public var previews: [Preview] {
    items.flatMap { item in
      item.photos.isEmpty
        ? [Preview(item: item, photo: nil)]
        : item.photos.map { Preview(item: item, photo: $0) }
    }.sorted { $0.order < $1.order }
  }

  public var photos: [Photo] { previews.compactMap(\.photo) }

  public var clearsMealMemo: Bool {
    if case .meal = target { return true }
    return mealItemIDs.count == 1
  }
  public var canRemove: Bool { allItemsKnown || !clearsMealMemo }

  fileprivate var originalIDs: Set<UUID> { Set(items.flatMap(\.memberIDs)) }

  fileprivate func matches(_ shown: Self) -> Bool {
    mealID == shown.mealID && mealItemIDs == shown.mealItemIDs && sourceMeals == shown.sourceMeals
      && mealMemos == shown.mealMemos && itemMemoOps == shown.itemMemoOps && items == shown.items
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
    if case .removed(let removal) = outcome {
      for item in removal.removedItemIDs { notifyLocation(.cancelled(item)) }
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
    for item in removal.removedItemIDs { notifyLocation(.cancelled(item)) }
    return removal
  }
}

extension RecordStore {
  func remove(
    _ shown: RecordRemovalConfirmation, request: RecordReadRequest,
    probe: (RecordMutationBoundary) throws -> Void = { _ in }
  ) throws -> RecordConfirmedRemoval {
    let (outcome, work) = try writeWithSaveFiles {
      db, _, groups
        -> (RecordConfirmedRemoval, RemovedItemWork?) in
      try Task.checkCancellation()
      guard shown.ticket == ticket else { throw RecordStoreError.wrongSession }
      guard let current = try refreshedRemovalConfirmation(db, shown: shown),
        !shown.originalIDs.isDisjoint(with: current.originalIDs)
      else { return (.noTarget, nil) }
      guard shown.canRemove, current.canRemove, current.matches(shown) else {
        return (.confirmationChanged(current), nil)
      }
      let (result, work) = try commitRemoval(
        db, confirmation: current, request: request, saveGroups: &groups)
      return (.removed(result), work)
    } beforeCommit: { _, work in
      if work != nil { try probe(.beforeCommit) }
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
    let (result, work) = try writeWithSaveFiles {
      db, _, groups -> (RecordRemoval, RemovedItemWork?) in
      if try isSyncRemoved(db, item: item) {
        let snapshot = try snapshot(db, request: request)
        let closed = try request.mealID.map { try !hasRemovalMealItems(db, meal: $0.recordKey) }
        return (
          .init(
            snapshot: snapshot, closedMeal: closed ?? false, wasInCameraRoll: false,
            cancelledTransfers: [], committedRemoval: false, retiredPhotos: [], removedItemIDs: []),
          nil
        )
      }
      guard let context = try removalContext(db, item: item, request: request) else {
        throw RecordStoreError.notFound
      }
      let grouped = context.confirmation.originalIDs.count > 1
      if let expected {
        guard expected == context, !grouped || context.confirmation.canRemove else {
          throw RecordMemoError.removalConfirmationChanged
        }
      } else if grouped || context.isLastItem && context.hasMealMemo {
        throw RecordMemoError.removalConfirmationChanged
      }
      return try commitRemoval(
        db, confirmation: context.confirmation, request: request, saveGroups: &groups)
    } beforeCommit: { _, work in
      if work != nil { try probe(.beforeCommit) }
    }
    try probe(.afterCommit)
    if let work { finishRemoval(work) }
    return result
  }

  fileprivate func removalConfirmation(_ db: Database, target: RecordRemovalTarget) throws
    -> RecordRemovalConfirmation?
  {
    let meal: String
    let lead: UUID?
    let targets = try Self.arrangementMealTargets(db, owner: owner)
    switch target {
    case .item(let id):
      guard let dish = try displayedItem(db, item: id.recordKey),
        let id = UUID(uuidString: dish.lead)
      else { return nil }
      meal = dish.meal
      lead = id
    case .meal(let id):
      meal = targets[id.recordKey] ?? id.recordKey
      lead = nil
    }
    let views = try recordItems(db, meal: meal)
    let selected = views.filter { lead == nil || $0.id == lead }
    guard !selected.isEmpty, let mealID = UUID(uuidString: meal) else { return nil }
    let sources = [meal] + targets.keys.filter { targets[$0] == meal }.sorted()
    let sourceMemos = try sources.compactMap { source in
      try latestMealMemo(db, meal: source).map { (source, $0) }
    }
    let originals = try arrangementKeys(selected.flatMap(\.arrangementOriginals).map(\.recordKey))
    let itemMemoOps = try String.fetchAll(
      db,
      sql: """
        SELECT e.op FROM json_each(?) originals
        CROSS JOIN item_edits e ON e.account_id = ? AND e.item_id = originals.value
        WHERE e.field = 'memo' AND e.op = (
          SELECT latest.op FROM item_edits latest
          WHERE latest.account_id = e.account_id AND latest.item_id = e.item_id
            AND latest.field = 'memo' AND latest.pair_op IS e.pair_op
          ORDER BY latest.changed_at DESC, latest.op DESC LIMIT 1
        )
        """, arguments: [originals, owner])
    return .init(
      target: target, mealID: mealID,
      items: removalItems(selected),
      allItemsKnown: try allMealItemsKnown(db, meals: sources),
      mealItemIDs: Set(views.map(\.id)), sourceMeals: sources,
      mealMemos: Dictionary(uniqueKeysWithValues: sourceMemos),
      itemMemoOps: Set(itemMemoOps), ticket: ticket)
  }

  private func refreshedRemovalConfirmation(
    _ db: Database, shown: RecordRemovalConfirmation
  ) throws -> RecordRemovalConfirmation? {
    if let current = try removalConfirmation(db, target: shown.target) { return current }
    // The lead may have been removed on another phone while a photo of the group survives.
    guard case .item = shown.target else { return nil }
    for id in shown.items.flatMap(\.memberIDs) {
      if let current = try removalConfirmation(db, target: .item(id)) { return current }
    }
    return nil
  }

  func allMealItemsKnown(_ db: Database, meals: [String]) throws -> Bool {
    let position = try syncPosition(db)
    if position.initialDone && position.mode != .compare { return true }
    return try meals.allSatisfy {
      try isKnownMeal(db, meal: $0, hasEpoch: position.epoch != nil)
    }
  }

  private func isKnownMeal(_ db: Database, meal: String, hasEpoch: Bool) throws -> Bool {
    // A locally created meal that has never been sent cannot yet have remote members.
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
          JOIN outbox b ON b.account_id = i.account_id AND b.op = i.save_id
          WHERE m.account_id = ? AND m.meal_id = ? AND m.action = 'new'
            AND i.install_id = (SELECT install_id FROM install WHERE id = 1)
            AND b.kind IN (\(Self.itemCreationKindsSQL)) AND b.attempts = 0 AND b.accepted_seq IS NULL
        ) OR EXISTS (
          SELECT 1 FROM outbox b WHERE b.account_id = ? AND b.meal_id = ? AND b.kind = 'arrange'
            AND b.attempts = 0 AND b.accepted_seq IS NULL
            AND json_extract(CAST(b.body AS TEXT), '$.action') = 'split'
            AND NOT EXISTS (
              SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
              WHERE m.account_id = b.account_id AND m.meal_id = b.meal_id AND NOT EXISTS (
                SELECT 1 FROM outbox s WHERE s.account_id = i.account_id AND s.op = i.save_id
                  AND s.kind IN (\(Self.itemCreationKindsSQL)) AND s.attempts = 0 AND s.accepted_seq IS NULL
              )
            )
        ) OR (? AND NOT EXISTS (
          SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
          WHERE m.account_id = ? AND m.meal_id = ?
            AND i.install_id <> (SELECT install_id FROM install WHERE id = 1)
        ))
        """, arguments: [owner, meal, owner, meal, !hasEpoch, owner, meal]) == true
  }

  private func removalItems(_ selected: [RecordItemView]) -> [RecordRemovalConfirmation.Item] {
    selected.map { view in
      let linked = view.photos.map {
        RecordRemovalConfirmation.Photo(
          id: $0.photoID, itemID: $0.itemID, itemAtMs: $0.itemAtMs,
          isInCameraRoll: $0.isInCameraRoll)
      }
      return .init(
        id: view.id, name: view.name, atMs: view.atMs, photos: linked,
        memberIDs: view.arrangementOriginals,
        writtenWithoutPhotoCount: view.writtenMembersWithoutPhoto.count, pairOp: view.pairOp,
        writtenMemberNames: view.writtenMemberNames)
    }
  }

  private func hasRemovalMealItems(_ db: Database, meal: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM record_meal_items m WHERE m.account_id = ? AND m.meal_id = ?
          AND NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = m.account_id AND r.item_id = m.item_id))
        """, arguments: [owner, meal]) == true
  }

  private func commitRemoval(
    _ db: Database, confirmation: RecordRemovalConfirmation,
    request: RecordReadRequest, saveGroups: inout Set<String>
  ) throws -> (RecordRemoval, RemovedItemWork) {
    let meal = confirmation.mealID.recordKey
    var work = RemovedItemWork()
    var removed: [UUID] = []
    for item in confirmation.items {
      let photos = Dictionary(grouping: item.photos, by: \.itemID)
      for original in item.memberIDs {
        try removeConfirmedItem(
          db, item: original, lead: item.id, photos: photos[original] ?? [], meal: meal,
          atMs: request.nowMs, work: &work, saveGroups: &saveGroups)
        removed.append(original)
      }
    }
    try refreshArrangements(db, items: Set(removed.map(\.recordKey)))
    let closed = try !hasRemovalMealItems(db, meal: meal)
    for source in confirmation.sourceMeals {
      try relinkMealMemoOutbox(db, meal: source)
      guard closed else { continue }
      try writeMealMemo(
        db, meal: source, value: nil, after: confirmation.mealMemos[source]?.changedAt,
        atMs: request.nowMs,
        offsetMinutes: request.offsetMinutes ?? 0, items: [])
      let draft = try mealMemoDraftRow(db, meal: source)
      let revision: Int64 = draft?["revision"] ?? 0
      let next = try nextMealMemoRevision(draft, expected: revision, allowUnreadable: true)
      try setMealMemoDraft(db, meal: source, revision: next, atMs: request.nowMs, payload: nil)
    }
    try pruneUnusedPlaces(db)
    _ = try Self.refreshSyncTiming(db, owner: owner, atMs: request.nowMs)
    let snapshot = try snapshot(db, request: request)
    try Task.checkCancellation()
    let result = RecordRemoval(
      snapshot: snapshot, closedMeal: closed,
      wasInCameraRoll: confirmation.items.contains { $0.photos.contains(where: \.isInCameraRoll) },
      cancelledTransfers: work.transfers, committedRemoval: true, retiredPhotos: work.photos,
      removedItemIDs: removed)
    return (result, work)
  }

  private func removeConfirmedItem(
    _ db: Database, item: UUID, lead: UUID, photos: [RecordRemovalConfirmation.Photo],
    meal: String, atMs: Int64,
    work: inout RemovedItemWork, saveGroups: inout Set<String>
  ) throws {
    let key = item.recordKey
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
    for photo in photos {
      work.files.append(.init(itemID: item, photoID: photo.id))
      let photoKey = photo.id.recordKey
      guard try !hasOtherOriginalReference(db, photo: photoKey, item: key) else { continue }
      retired.append(photo.id)
    }
    let op = try UUID.recordID(atMs: atMs).recordKey
    let now = recordDate(atMs)
    let creationPhoto = try creationPhotoToRemove(db, item: key, retired: retired)
    let body = RemoveRecordBody(
      owner: owner, op: op, changedAt: now, itemId: key, removedAt: now,
      photoId: creationPhoto, leadId: lead == item ? nil : lead.recordKey)
    try db.execute(
      sql: """
        INSERT INTO removed_items (account_id, item_id, op, removed_at, photo_id) VALUES (?, ?, ?, ?, ?)
        """, arguments: [owner, key, op, atMs, body.photoId])
    let originalGroup = try collectRemovalSaveGroups(db, item: key, into: &saveGroups)
    try dropItemWork(
      db, item: key, inFlight: inFlight, atMs: atMs, saveGroups: &saveGroups)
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
    try enqueue(
      db, body: body, op: op, kind: body.kind, save: nil, meal: meal, atMs: atMs, items: [key],
      saveGroup: originalGroup)
    for photo in retired {
      if let transfer = try retireLocalPhoto(db, key: photo.recordKey) {
        work.transfers.append(transfer)
      }
    }
    work.photos.append(contentsOf: retired)
  }

  /// A written item's removal names the item alone, even if attachments have arrived.
  func creationPhotoForRemoval(_ db: Database, item: String) throws -> String? {
    try String.fetchOne(
      db,
      sql: """
        SELECT p.photo_id FROM item_photos p JOIN items i USING (account_id, item_id, save_id)
        WHERE p.account_id = ? AND p.item_id = ? AND i.method <> 'written'
        ORDER BY p.ordinal LIMIT 1
        """, arguments: [owner, item])
  }

  private func creationPhotoToRemove(_ db: Database, item: String, retired: [UUID]) throws
    -> String?
  {
    guard let photo = try creationPhotoForRemoval(db, item: item),
      let id = UUID(uuidString: photo), retired.contains(id)
    else { return nil }
    return photo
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
    guard let id = UUID(uuidString: item),
      let confirmation = try removalConfirmation(db, target: .item(id))
    else { return nil }
    let meal = confirmation.mealID.recordKey
    let displayed = try latestMealAnchor(db, through: .max)
    let current = currentBandMeal(displayed, nowMs: request.nowMs, offset: request.offsetMinutes)
    return .init(
      mealID: confirmation.mealID, isCurrentMeal: current == meal,
      isLastItem: confirmation.clearsMealMemo, hasMealMemo: confirmation.hasMealMemo,
      confirmation: confirmation)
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
          confirmed_epoch = NULL, first_upload = NULL
        """, arguments: [owner, key])
    return work
  }

  /// Collects the affected saves before their links disappear, preferring the item's creation save.
  func collectRemovalSaveGroups(_ db: Database, item: String, into groups: inout Set<String>)
    throws -> String?
  {
    let itemGroups = try String.fetchAll(
      db,
      sql: """
        SELECT save_group FROM (
          SELECT b.save_group, CASE WHEN b.op = i.save_id THEN 0 ELSE 2 END AS priority
          FROM outbox_items x JOIN outbox b USING (account_id, op)
          LEFT JOIN items i USING (account_id, item_id)
          WHERE x.account_id = :owner AND x.item_id = :item AND b.save_group IS NOT NULL
          UNION ALL
          SELECT l.save_group, CASE WHEN p.save_id = i.save_id THEN 0 ELSE 1 END AS priority
          FROM item_photos p JOIN local_photos l USING (account_id, photo_id)
          LEFT JOIN items i USING (account_id, item_id)
          WHERE p.account_id = :owner AND p.item_id = :item AND l.save_group IS NOT NULL
        )
        GROUP BY save_group ORDER BY min(priority), save_group
        """, arguments: ["owner": owner, "item": item])
    groups.formUnion(itemGroups)
    return itemGroups.first
  }

  /// Leaves the meal's decisions intact and separates their pending work from the removed item.
  func dropItemWork(
    _ db: Database, item: String, inFlight: Bool, atMs: Int64, saveGroups: inout Set<String>
  ) throws {
    try db.execute(
      sql: "DELETE FROM item_edits WHERE account_id = ? AND item_id = ?", arguments: [owner, item])
    let pending = try Row.fetchAll(
      db,
      sql: """
        SELECT b.op, b.kind, b.paired_place_id, b.attempts, b.accepted_seq, b.save_group
        FROM outbox b JOIN outbox_items x USING (account_id, op)
        WHERE b.account_id = ? AND x.item_id = ?
          AND b.kind IN (\(Self.itemCreationKindsSQL), 'attach', 'locate', 'roll', 'edit')
        """, arguments: [owner, item])
    for row in pending {
      if let placeID: String = row["paired_place_id"],
        row["attempts"] as Int == 0, row["accepted_seq"] as Int64? == nil,
        // A picked original cannot be in flight before its metadata has been attempted.
        !inFlight || row["kind"] as String == "pick"
      {
        if let group = try detachQueuedPlace(
          db, id: placeID, rootGroup: row["save_group"], atMs: atMs)
        {
          saveGroups.insert(group)
        }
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
  private func detachQueuedPlace(
    _ db: Database, id: String, rootGroup: String?, atMs: Int64
  ) throws -> String? {
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT body, save_group FROM outbox WHERE account_id = ? AND op = ? AND kind = 'place'
          AND attempts = 0 AND accepted_seq IS NULL
          """, arguments: [owner, id]),
      let value = try? APICodec.decoder().decode(PlaceRecordBody.self, from: row["body"])
    else { return nil }
    let group = (row["save_group"] as String?) ?? rootGroup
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
      items: liveItemKeys(db, meal: replacement.decision.mealId), saveGroup: group)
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
    return group
  }

  /// Redacts unused shop coordinates while preserving late items' decision and name history.
  func pruneUnusedPlaces(_ db: Database, mealTargets: String? = nil) throws {
    var draftShops: Set<String> = []
    for table in recordDraftTables {
      switch table {
      case .capture:
        let drafts = try Row.fetchAll(
          db,
          sql: """
            SELECT metadata, revision FROM \(table.rawValue)
            WHERE account_id = ? AND status IN ('editing', 'recovered')
            """, arguments: [owner])
        for row in drafts {
          // A draft whose choices cannot be decoded may still need a registration.
          guard let intent = try? decodeDraft(row).previewIntent() else { return }
          switch intent.selectedPlace {
          case .shop(let id), .newShop(let id, _): draftShops.insert(id.recordKey)
          default: break
          }
        }
      case .write:
        if let row = try writeDraftRow(db), (row["payload"] as Data?) != nil {
          guard let draft = try? StoredWriteDraft.read(row) else { return }
          draftShops.formUnion(draft.payload.shopReferences)
        }
      case .pick:
        if let row = try pickDraftRow(db), (row["payload"] as Data?) != nil {
          guard let draft = try? StoredPickDraft.read(row) else { return }
          draftShops.formUnion(draft.payload.shopReferences)
        }
      case .itemEdit, .mealMemo:
        break
      }
    }
    let draftKeys = String(decoding: try JSONEncoder().encode(draftShops.sorted()), as: UTF8.self)
    let redacted = try String.fetchAll(
      db,
      sql: """
        UPDATE shops AS s SET lat = NULL, lon = NULL, accuracy_m = NULL, measured_at = NULL,
          source = NULL, reduced = NULL
        WHERE account_id = :owner AND lat IS NOT NULL
        AND shop_id NOT IN (SELECT value FROM json_each(:draftKeys))
        AND NOT EXISTS (\(Self.liveSyncShopReferenceSQL(shop: "s.shop_id")))
        AND NOT EXISTS (SELECT 1 FROM outbox b WHERE b.account_id = s.account_id
          AND b.kind IN (\(Self.itemCreationKindsSQL), 'place')
          AND b.shop_id = s.shop_id)
        RETURNING shop_id
        """,
      arguments: [
        "owner": owner, "draftKeys": draftKeys,
        "mealTargets": mealTargets ?? syncShopMealTargets(db),
      ])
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
      applied = CASE WHEN kind IN ('edit', 'write') OR reason = 'dependency' THEN 1 ELSE applied END,
      reason = CASE WHEN kind IN ('edit', 'write') OR reason = 'dependency' THEN NULL ELSE reason END
      """
    try db.execute(
      sql: """
        UPDATE inbox SET \(redact)
        WHERE account_id = ? AND suppressed_item_id = ?
        """, arguments: [owner, item])
    try db.execute(
      sql: """
        UPDATE inbox SET \(redact), suppressed_item_id = ?
        WHERE account_id = ? AND item_id = ? AND kind IN (\(Self.itemCreationKindsSQL), 'attach', 'locate', 'edit')
        """, arguments: [item, owner, item])
    try dropRetainedRemovedItemText(db, item: item)
    for photo in photos {
      try db.execute(
        sql: """
          UPDATE inbox SET \(redact), digest = NULL, suppressed_item_id = ?
          WHERE account_id = ? AND kind = 'roll' AND photo_id = ?
          """, arguments: [item, owner, photo.recordKey])
    }
  }

  /// Clears text older decoders could not associate with a tombstone.
  func suppressRemovedText(_ db: Database, item: String) throws {
    try db.execute(
      sql: """
        UPDATE inbox SET suppressed_item_id = ?, raw = NULL, applied = 1, reason = NULL,
          restore_requested = 0
        WHERE account_id = ? AND kind IN ('edit', 'write') AND item_id = ?
        """, arguments: [item, owner, item])
    try dropRetainedRemovedItemText(db, item: item)
    try db.execute(
      sql: "DELETE FROM item_edits WHERE account_id = ? AND item_id = ?", arguments: [owner, item])
    try db.execute(
      sql: """
        DELETE FROM outbox WHERE account_id = ? AND kind = 'edit'
        AND op IN (SELECT op FROM outbox_items WHERE account_id = ? AND item_id = ?)
        """, arguments: [owner, owner, item])
  }

  private func dropRetainedRemovedItemText(_ db: Database, item: String) throws {
    try db.execute(
      sql: """
        DELETE FROM retained_changes WHERE account_id = ? AND kind IN ('edit', 'write')
          AND CASE WHEN json_valid(CAST(raw AS TEXT)) THEN
            json_extract(CAST(raw AS TEXT), CASE kind WHEN 'write' THEN '$.item.itemId' ELSE '$.itemId' END) = ?
          END
        """, arguments: [owner, item])
  }

  /// Discards decoded dependencies from an older stream once the server confirms their item is gone.
  func dropRetainedRemovedDependencies(_ db: Database, item: String) throws {
    let held = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, raw, digest FROM retained_changes
        WHERE account_id = ? AND reason = 'dependency' AND kind IN (\(Self.itemCreationKindsSQL), 'locate')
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
    let state = try read { db, _ in
      try String.fetchOne(
        db, sql: "SELECT state FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, photo.recordKey])
    }
    // One removed item may already have cleaned the shared row while another still has camera files.
    guard state == nil || state == "cleanup" else { return }
    try removeRecordThumbnails(photo)
    try removeOriginalFile(receivedOriginalDestination(photo: photo.recordKey))
    try finishDiscard(.init(itemID: item, photoID: photo), in: captures)
  }

  /// Restarts interrupted removal of tracked originals before the active capture scan.
  func removeRetiredOriginals() throws -> [String] {
    let pending = try read { db, _ in
      try String.fetchAll(
        db, sql: "SELECT photo_id FROM local_photos WHERE account_id = ? AND state = 'cleanup'",
        arguments: [owner]
      ).map { ($0, try localOriginalURL(db, photo: $0)) }
    }
    for (key, original) in pending {
      guard let id = UUID(uuidString: key) else { continue }
      try removeRecordThumbnails(id)
      if let original { try removeOriginalFile(original) }
      try removeOriginalFile(receivedOriginalDestination(photo: key))
    }
    return pending.map(\.0)
  }
}
