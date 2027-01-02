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
        result = try authenticatedWrite { db, _ in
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

          // Keep entered data in the draft until the grouped item and place writer can persist it.
          guard payload.groups.isEmpty,
            photos.allSatisfy({ recordTrim($0.selection.name).isEmpty }),
            payload.meals.allSatisfy({ $0.selectedPlace == nil && $0.defaultPlace.selection == nil }
            )
          else { throw RecordStoreError.invalidSave }

          let install = try saveFileInstallID(db)
          let meals = try pickSaveMeals(db, payload: payload, timing: timing, photos: photos)
          let group = try UUID.recordID(atMs: atMs)
          let completion = try insertPickPage(
            db, meals: meals, payload: payload, group: group, install: install, build: build,
            atMs: atMs)
          try recordEditUsage(
            db, events: [.pickSave(added: payload.entry.meal != nil)], atMs: atMs, consent: usage,
            mustCommit: true)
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
      if case .saved = result { try probe(.afterCommit) }
      return result
    }
  }

  private func insertPickPage(
    _ db: Database, meals: [PickSaveMeal], payload: RecordPickDraftPayload,
    group: UUID, install: String, build: RecordBuild, atMs: Int64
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
    for meal in earliestFirst {
      guard let mealID = UUID(uuidString: meal.id), mealID.isRecordID else {
        throw RecordStoreError.invalidSave
      }
      try ensureSavedMeal(db, meal: meal.id)
      let restored = try restorePickOpeningPlace(db, meal: meal, atMs: atMs)
      let viewed = try displayedPlaceDecision(db, meal: meal.id)
      let items = try meal.orderedItems.enumerated().map { index, entry in
        let original = files.original(entry.photo.selection.copyID)
        try checkPickOriginal(original, metadata: entry.photo.metadata.original)
        let itemID = try nextAddedItemID(db, meal: meal.id, atMs: entry.clock.atMs, nowMs: atMs)
        let photoID = try UUID.recordID(atMs: atMs)
        let body = try makePickBody(
          entry, meal: meal, itemID: itemID,
          saveID: UUID.recordID(atMs: atMs + Int64(receipts.count + index)),
          photoID: photoID, app: build, install: install,
          viewed: viewed, firstInNewMeal: meal.existingStart == nil && index == 0, atMs: atMs)
        try insertPickBody(db, body: body, original: original, group: group.recordKey, atMs: atMs)
        return RecordPickCompletion.Item(
          copyID: entry.photo.selection.copyID, itemID: itemID,
          photoID: photoID, mealID: mealID,
          shownMealID: payload.entry.meal?.mealID ?? shownMeals[entry.photo.selection.copyID],
          replacedRemovedMeal: meal.replacedRemovedMeal)
      }
      if let restored {
        try enqueue(
          db, body: restored, op: restored.op, kind: restored.kind, save: nil, meal: meal.id,
          atMs: atMs, items: items.map { $0.itemID.recordKey }, saveGroup: group.recordKey)
      }
      receipts.append(contentsOf: items)
      places[mealID] = viewed.map { .decided($0.decision, shop: $0.shop) } ?? .unknown
    }
    try refreshArrangements(db, items: Set(receipts.map { $0.itemID.recordKey }))
    for meal in earliestFirst { try relinkMealMemoOutbox(db, meal: meal.id) }
    return (receipts, places)
  }

  /// Keeps the place the person saw when a chosen meal is now empty.
  private func restorePickOpeningPlace(_ db: Database, meal: PickSaveMeal, atMs: Int64) throws
    -> PlaceRecordBody?
  {
    guard let snapshot = meal.openingPlace else { return nil }
    let winner = try decisionWinner(db, meal: meal.id)
    if winner?.op == snapshot.decision?.decisionId { return nil }
    guard let place = snapshot.place.selection ?? (winner != nil ? .noPlace : nil) else {
      return nil
    }
    return try writePlace(
      db, place: place, meal: meal.id, save: nil, parent: winner?.decision,
      automatic: winner == nil && snapshot.decision?.origin == .auto,
      surface: .sheet, position: nil, atMs: atMs)
  }

  private func makePickBody(
    _ entry: PickSaveItem, meal: PickSaveMeal, itemID: UUID, saveID: UUID, photoID: UUID,
    app: RecordBuild, install: String, viewed: PlaceRecordBody?, firstInNewMeal: Bool, atMs: Int64
  ) throws -> PickRecordBody {
    let metadata = entry.photo.metadata
    let original = metadata.original
    let clock = entry.clock
    let now = recordDate(atMs)
    let item = itemID.recordKey
    let save = saveID.recordKey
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
      name: nil,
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
      pairedPlaceId: nil,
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
        choice: viewed == nil ? .automatic : .kept, decidedAt: now,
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
