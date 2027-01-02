import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

public enum RecordPickSaveResult: Equatable, Sendable {
  case saved(RecordPickCompletion)
  case dayChanged
  case alreadyRecorded([UUID: RecordedPhotoMatch])
}

public struct RecordPickCompletion: Equatable, Sendable {
  public struct Item: Equatable, Sendable {
    public let copyID: UUID
    public let itemID: UUID
    public let photoID: UUID
    public let mealID: UUID
    public let shownMealID: UUID?
    public let replacedRemovedMeal: Bool
  }

  public let saveGroup: UUID
  public let items: [Item]
  public let places: [UUID: RecordMealPlace]
  public let revision: Int64
}

extension RecordStorage {
  /// Saves the checkpoint shown by the page. An outdated checkpoint cannot save a second time.
  /// Confirmation of unread photos applies only to this attempt and never changes the checkpoint.
  public func completePickDraft(
    expectedRevision: Int64, atMs: Int64, offsetMinutes: Int,
    confirmedUnreadCopyIDs: Set<UUID> = [],
    usage: RecordEditUsageConsent? = nil
  ) throws -> RecordPickSaveResult {
    let result = try access {
      try $0.completePickDraft(
        expectedRevision: expectedRevision, atMs: atMs, offsetMinutes: offsetMinutes,
        confirmedUnreadCopyIDs: confirmedUnreadCopyIDs, usage: usage)
    }
    if case .saved = result {
      try? pruneUnreferencedPickedPhotos()
      requestPreviewBackfill()
      requestOriginalRetention()
    }
    return result
  }
}

enum PickSavePoint: String, Codable, Sendable {
  case afterSaveFile, afterCommit
}

private struct PickMealWrites {
  let meal: PickSaveMeal
  let mealID: UUID
  let entries: [(item: PickSaveItem, save: String)]

  var registersShop: Bool {
    if case .selected(.newShop) = meal.place { return true }
    return false
  }
}

extension RecordStore {
  func completePickDraft(
    expectedRevision: Int64, atMs: Int64, offsetMinutes: Int,
    confirmedUnreadCopyIDs: Set<UUID> = [], usage: RecordEditUsageConsent? = nil,
    probe: (PickSavePoint) throws -> Void = { _ in }
  ) throws -> RecordPickSaveResult {
    guard SyncRecordBody.safeDate(recordDate(atMs)),
      recordOffsetMinuteRange.contains(offsetMinutes)
    else { throw RecordStoreError.invalidSave }

    return try database.recordsLock.withLock {
      var fileAttempt: String?
      let result: RecordPickSaveResult
      do {
        result = try writeWithEditUsage(usage) { db, usage in
          let row = try pickDraftRow(db)
          _ = try checkedDraftRevision(row, expected: expectedRevision)
          guard let row, (row["payload"] as Data?) != nil else {
            throw RecordEditError.staleDraftRevision
          }
          let payload = try StoredPickDraft.read(row).payload
          let timing = try pickSaveTiming(
            db, payload: payload, atMs: atMs, offsetMinutes: offsetMinutes)
          let photos = payload.photos.compactMap { timing.photo($0) }
          if payload.needsPickDayRefresh(timing, photos: photos) { return .dayChanged }

          let duplicates = try recordedPhotos(
            db, matching: photos.map { RecordedPhotoLookup($0.selection) })
          if !duplicates.isEmpty { return .alreadyRecorded(duplicates) }

          let unread = Set(payload.photos.filter(needsUnreadConfirmation).map(\.copyID))
          guard unread == confirmedUnreadCopyIDs else { throw RecordEditError.staleDraftRevision }
          guard !photos.isEmpty,
            let build, (1...syncMaxNumber).contains(build.number), !build.version.isEmpty
          else { throw RecordStoreError.invalidSave }

          let install = try saveFileInstallID(db)
          let meals = try pickSaveMeals(db, payload: payload, timing: timing, photos: photos)
          let group = try UUID.recordID(atMs: atMs)
          let completion = try insertPickPage(
            db, meals: meals, payload: payload, group: group, install: install, build: build,
            atMs: atMs, offsetMinutes: offsetMinutes)
          try recordEditUsage(
            db, events: [.pickSave(added: payload.entry.meal != nil)], atMs: atMs, consent: usage)
          let revision = try retirePickDraft(db, row: row, atMs: atMs)
          fileAttempt = group.recordKey
          try writeSaveFile(db, saveGroup: group.recordKey)
          try probe(.afterSaveFile)
          return .saved(
            .init(
              saveGroup: group, items: completion.items, places: completion.places,
              revision: revision))
        }
      } catch {
        if let fileAttempt {
          try? read { db, _ in try writeSaveFile(db, saveGroup: fileAttempt) }
        }
        throw error
      }
      if case .saved(let completion) = result {
        try probe(.afterCommit)
        try? rememberPendingPhotoUploads(completion.items.map(\.photoID))
      }
      return result
    }
  }

  private func insertPickPage(
    _ db: Database, meals: [PickSaveMeal], payload: RecordPickDraftPayload,
    group: UUID, install: String, build: RecordBuild, atMs: Int64, offsetMinutes: Int
  ) throws -> (items: [RecordPickCompletion.Item], places: [UUID: RecordMealPlace]) {
    var receipts: [RecordPickCompletion.Item] = []
    var places: [UUID: RecordMealPlace] = [:]
    var shownMeals: [UUID: UUID] = [:]
    for meal in payload.meals {
      guard case .recorded(let snapshot) = meal.destination else { continue }
      for assignment in meal.assignments { shownMeals[assignment.copyID] = snapshot.mealID }
    }
    let files = PickedPhotoFiles(root: root, owner: ownerID)
    let earliestFirst = meals.sorted {
      ($0.firstAt, $0.items.map(\.photo.id).min() ?? "") < (
        $1.firstAt, $1.items.map(\.photo.id).min() ?? ""
      )
    }
    let names = try PickSaveNames(meals: meals, groups: payload.groups)
    var nextSaveAt = atMs
    let plans = try earliestFirst.map { meal -> PickMealWrites in
      guard let mealID = UUID(uuidString: meal.id), mealID.isRecordID else {
        throw RecordStoreError.invalidSave
      }
      try ensureSavedMeal(db, meal: meal.id)
      let entries = try meal.orderedItems.map { item in
        let save = try UUID.recordID(atMs: nextSaveAt).recordKey
        nextSaveAt += 1
        return (item, save)
      }
      return .init(meal: meal, mealID: mealID, entries: entries)
    }
    var registeredShops: Set<UUID> = []
    var writtenPlaces: [UUID: PlaceRecordBody] = [:]
    // A split meal can precede the meal where the new shop was selected.
    for plan in plans.filter(\.registersShop) + plans.filter({ !$0.registersShop }) {
      writtenPlaces[plan.mealID] = try writePickPlace(
        db, plan: plan, registeredShops: &registeredShops, atMs: atMs)
    }
    for plan in plans {
      let meal = plan.meal
      let mealID = plan.mealID
      let place = writtenPlaces[mealID]
      let displayed = try place ?? displayedPlaceDecision(db, meal: meal.id)
      let saveByCopy = Dictionary(
        uniqueKeysWithValues: plan.entries.map {
          ($0.item.photo.selection.copyID, $0.save)
        })
      let items = try plan.entries.enumerated().map { index, planned in
        let (entry, save) = planned
        let copy = entry.photo.selection.copyID
        let original = files.original(copy)
        try checkPickOriginal(original, metadata: entry.photo.metadata.original)
        let itemID = try nextAddedItemID(db, meal: meal.id, atMs: entry.clock.atMs, nowMs: atMs)
        let photoID = try UUID.recordID(atMs: atMs)
        let body = try makePickBody(
          entry, meal: meal, itemID: itemID, save: save, photoID: photoID, app: build,
          install: install, name: names.originals[copy], viewed: displayed,
          pairedPlace: place.flatMap { $0.saveId == save ? $0 : nil },
          firstInNewMeal: meal.existingStart == nil && index == 0, atMs: atMs)
        try insertPickBody(db, body: body, original: original, group: group.recordKey, atMs: atMs)
        return RecordPickCompletion.Item(
          copyID: copy, itemID: itemID,
          photoID: photoID, mealID: mealID,
          shownMealID: payload.entry.meal?.mealID ?? shownMeals[copy],
          replacedRemovedMeal: meal.replacedRemovedMeal)
      }
      if let place {
        try enqueue(
          db, body: place, op: place.op, kind: place.kind, save: place.saveId, meal: meal.id,
          atMs: atMs, items: items.map { $0.itemID.recordKey }, saveGroup: group.recordKey)
      }
      try writePickDishes(
        db, dishes: names.dishes[meal.id] ?? [], items: items, saves: saveByCopy, meal: meal.id,
        group: group.recordKey, atMs: atMs, offsetMinutes: offsetMinutes)
      receipts.append(contentsOf: items)
      places[mealID] = displayed.map { .decided($0.decision, shop: $0.shop) } ?? .unknown
    }
    try refreshArrangements(db, items: Set(receipts.map { $0.itemID.recordKey }))
    for meal in earliestFirst { try relinkMealMemoOutbox(db, meal: meal.id) }
    return (receipts, places)
  }

  private func writePickDishes(
    _ db: Database, dishes: [PickSaveNames.Dish], items: [RecordPickCompletion.Item],
    saves: [UUID: String], meal: String, group: String, atMs: Int64, offsetMinutes: Int
  ) throws {
    let itemByCopy = Dictionary(
      uniqueKeysWithValues: items.map { ($0.copyID, $0.itemID.recordKey) })
    let dishByLead = Dictionary(
      uniqueKeysWithValues: dishes.compactMap { dish in
        dish.members.first.map { ($0, dish) }
      })
    for dish in items.compactMap({ dishByLead[$0.copyID] }) {
      let members = dish.members.compactMap { itemByCopy[$0] }
      guard let first = members.first, members.count == dish.members.count else {
        throw RecordStoreError.invalidSave
      }
      let op = try UUID.recordID(atMs: atMs).recordKey
      let pairAt = try arrangementChangedAt(db, items: Set(members), meals: [meal], now: atMs)
      let body = ArrangeRecordBody.pair(
        .init(
          owner: owner, op: op, changedAt: recordDate(pairAt), from: meal, itemId: first,
          items: members, nameOp: dish.nameSource.flatMap { saves[$0] }, feelingOp: nil))
      try writeArrangement(db, body: body, meal: meal, items: members, atMs: atMs, saveGroup: group)
      if let replacement = dish.replacement {
        let edit = try ItemEdit(
          op: UUID.recordID(atMs: atMs).recordKey,
          changedAt: nextItemEditChangedAt(nowMs: atMs, observedChangedAt: [pairAt]),
          name: replacement)
        try writeItemEdit(
          db, item: first, edit: edit, atMs: atMs, offsetMinutes: offsetMinutes, pairOp: op,
          saveGroup: group)
      }
    }
  }

  private func writePickPlace(
    _ db: Database, plan: PickMealWrites,
    registeredShops: inout Set<UUID>, atMs: Int64
  ) throws -> PlaceRecordBody? {
    guard let first = plan.entries.first else { throw RecordStoreError.invalidSave }
    let located = plan.entries.first { $0.item.photo.metadata.position?.source == .photo }
    let anchor = located ?? first
    let meal = plan.meal
    switch meal.place {
    case .kept:
      return nil
    case .opening(let snapshot):
      return try restorePickOpeningPlace(db, meal: meal.id, snapshot: snapshot, atMs: atMs)
    case .automatic(let shown):
      let fromPhoto = try located?.item.photo.metadata.region.map { region in
        RecordPlace.region(try recordWireCopy(region))
      }
      guard case .region(let region) = shown ?? fromPhoto else { return nil }
      return try writePlace(
        db, place: .region(region), meal: meal.id, save: anchor.save, parent: nil,
        automatic: true, surface: .location, position: nil, atMs: atMs)
    case .selected(let place), .inherited(let place):
      let save: String?
      let position: SaveRecordBodyLocationPosition?
      if case .selected = meal.place {
        save = anchor.save
        position = located?.item.photo.metadata.position?.wirePosition
      } else {
        save = nil
        position = nil
      }
      let selection: RecordPlace
      if case .newShop(let id, let name) = place, !registeredShops.insert(id).inserted {
        guard try sameItemText(readShop(db, id: id.recordKey).name, shopName(name)) else {
          throw RecordStoreError.staleRevision
        }
        selection = .shop(id)
      } else {
        selection = place
      }
      let automatic: Bool
      if case .region = selection { automatic = save == nil } else { automatic = false }
      return try writePlace(
        db, place: selection, meal: meal.id, save: save, parent: nil,
        automatic: automatic, surface: .sheet, position: position, atMs: atMs)
    }
  }

  /// Keeps the place the person saw when a chosen meal is now empty.
  private func restorePickOpeningPlace(
    _ db: Database, meal: String, snapshot: RecordWriteMealSnapshot, atMs: Int64
  ) throws -> PlaceRecordBody? {
    let winner = try decisionWinner(db, meal: meal)
    guard let place = snapshot.place.selection ?? (winner != nil ? .noPlace : nil) else {
      return nil
    }
    // The server may already have purged the old place when the last item was removed.
    let automatic = snapshot.decision?.origin == .auto && winner?.decision.origin != .user
    return try writePlace(
      db, place: place, meal: meal, save: nil, parent: automatic ? nil : winner?.decision,
      automatic: automatic, surface: .sheet, position: nil, atMs: atMs)
  }

  private func makePickBody(
    _ entry: PickSaveItem, meal: PickSaveMeal, itemID: UUID, save: String, photoID: UUID,
    app: RecordBuild, install: String, name: String?, viewed: PlaceRecordBody?,
    pairedPlace: PlaceRecordBody?, firstInNewMeal: Bool, atMs: Int64
  ) throws -> PickRecordBody {
    let metadata = entry.photo.metadata
    let original = metadata.original
    let clock = entry.clock
    let now = recordDate(atMs)
    let item = itemID.recordKey
    guard let media = PickRecordBodyPhotoMediaType(rawValue: original.mediaType),
      metadata.position?.source != .device
    else { throw RecordStoreError.invalidSave }
    let position: PickRecordBodyLocationPosition? = try metadata.position.map {
      try recordWireCopy($0.wirePosition)
    }
    let region: PickRecordBodyLocationRegion? = try metadata.region.map { try recordWireCopy($0) }
    let observed = entry.photo.times.photo
    let hasTime = entry.photo.times.photoSource == .exif
    let converted =
      metadata.originalSHA256 != original.sha256 || metadata.originalType != original.mediaType
    return .init(
      owner: owner, op: save, changedAt: now,
      item: .init(
        at: recordDate(clock.atMs), offsetMin: clock.offsetMinutes, zone: nil,
        clockSource: entry.source, wallTime: clock.wallTime, itemId: item, saveId: save,
        savedAt: now, appVersion: app.version, build: app.number, installId: install),
      name: name.map { .init(value: $0) },
      photo: .init(
        at: hasTime && observed.offsetMinutes != nil ? observed.atMs.map(recordDate) : nil,
        offsetMin: hasTime ? observed.offsetMinutes : nil, zone: nil,
        clockSource: hasTime ? .exif : .unknown, wallTime: hasTime ? observed.wallTime : nil,
        photoId: photoID.recordKey, sha256: original.sha256, byteCount: original.byteCount,
        mediaType: media, pixelW: original.pixelWidth, pixelH: original.pixelHeight,
        orientation: original.orientation, saveId: save),
      source: .init(
        installId: install,
        localId: entry.photo.selection.libraryID.flatMap { $0.isEmpty ? nil : $0 },
        originalSha256: converted ? metadata.originalSHA256 : nil,
        originalType: converted ? metadata.originalType : nil),
      pairedPlaceId: pairedPlace?.op,
      location: .init(
        state: position == nil ? .unavailable : .fixed,
        position: position, region: position == nil ? nil : region, resolvedAt: nil,
        itemId: item, op: save, saveId: save),
      membership: .init(
        itemId: item, op: save, mealId: meal.id, saveId: save,
        action: firstInNewMeal ? .new : .add, basis: entry.basis, rule: mealRule,
        dayKey: recordDayKey(
          atMs: clock.atMs, offsetMinutes: clock.offsetMinutes, wallTime: clock.wallTime),
        shownDecisionId: viewed?.decision.mealId == meal.id ? viewed?.op : nil,
        choice: pairedPlace.map { $0.decision.origin == .user ? .selected : .automatic }
          ?? (viewed == nil ? .automatic : .kept), decidedAt: now,
        countsAsLatest: meal.countsAsLatest))
  }

  private func insertPickBody(
    _ db: Database, body: PickRecordBody, original: URL, group: String, atMs: Int64
  ) throws {
    let bytes = try APICodec.encoder().encode(body)
    guard bytes.count <= RecordLimits.operationBytes else {
      throw RecordEditError.operationTooLarge
    }
    _ = try SyncRecordBody(kind: body.kind, op: body.op, body: bytes, owner: owner)
    let record = PhotoRecord(body)
    try insertSavedPhotoItem(
      db, item: body.item, photo: record, membership: body.membership,
      countsAsLatest: body.membership.countsAsLatest, location: recordWireCopy(body.location))
    try insertSavedPhotoSource(db, record, source: body.source)
    if let name = body.name?.value {
      try insertItemEditField(
        db, op: record.saveID, item: record.itemID, field: "name", value: name, changedAt: atMs)
    }
    try trackPickedOriginal(
      db, photo: record.photo.photoId, file: original, saveGroup: group, atMs: atMs)
    try enqueue(
      db, bytes: bytes, op: body.op, kind: body.kind, save: record.saveID,
      meal: body.membership.mealId,
      atMs: atMs, items: [record.itemID], timingAtMs: atMs, saveGroup: group)
  }

  private func checkPickOriginal(_ url: URL, metadata: OriginalPhoto) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard attributes[.type] as? FileAttributeType == .typeRegular,
      (attributes[.size] as? NSNumber)?.intValue == metadata.byteCount
    else { throw RecordStoreError.invalidOriginal }
  }
}

private func needsUnreadConfirmation(_ photo: RecordPickedPhoto) -> Bool {
  if photo.isExcluded { return false }
  switch photo.state {
  case .ready, .alreadyRecorded: return false
  case .loading, .unread: return true
  }
}
