import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation

public struct RecordWriteCompletion: Equatable, Sendable {
  public enum Landing: Equatable, Sendable {
    case source
    case band
    case meal
  }

  public let mealID: UUID
  public let itemID: UUID
  public let name: String
  public let landing: Landing
  /// Whether the band now points to a different meal.
  public let bandChanged: Bool
}

extension RecordStorage {
  /// Consumes the exact draft revision displayed by the editor.
  public func completeWriteDraft(
    expectedRevision: Int64, atMs: Int64, usage: RecordEditUsageConsent? = nil
  ) throws -> RecordWriteCompletion {
    let completed = try access {
      try $0.completeWriteDraft(expectedRevision: expectedRevision, atMs: atMs, usage: usage)
    }
    if activeWriteMeasurement?.itemID == completed.itemID { activeWriteMeasurement = nil }
    closeWriteDraft()
    return completed
  }
}

private struct WriteSaveTarget {
  let meal: String
  let atMs: Int64
  let offsetMinutes: Int?
  let wallTime: String?
  let clock: WriteRecordBodyItemClockSource
  let action: WriteRecordBodyMembershipAction
  let basis: WriteRecordBodyMembershipBasis
  let previous: PlaceRecordBody?
  let selectedPlace: RecordPlace?

  var isAddition: Bool { basis == .chosen }
}

extension RecordStore {
  func completeWriteDraft(
    expectedRevision: Int64, atMs: Int64, usage: RecordEditUsageConsent?
  ) throws -> RecordWriteCompletion {
    let completed = try writeWithEditUsage(usage) { db, usage in
      let draft = try writeDraftForCommit(db, expectedRevision: expectedRevision)
      let payload = draft.payload
      let name = try writeSaveName(payload)
      let now = recordDate(atMs)
      guard SyncRecordBody.safeDate(now), SyncRecordBody.safeDate(recordDate(payload.openedAt)),
        let build, (1...syncMaxNumber).contains(build.number), !build.version.isEmpty,
        let install = try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1"),
        syncID(install, version: 4)
      else { throw RecordStoreError.invalidSave }

      let bandBefore = try latestMealKey(db, through: .max)
      let save = try UUID.recordID(atMs: atMs).recordKey
      let target = try writeSaveTarget(db, payload: payload, newMeal: save, nowMs: atMs)
      guard UUID(uuidString: target.meal)?.isRecordID == true,
        SyncRecordBody.safeDate(recordDate(target.atMs)),
        target.offsetMinutes.map({ (-840...840).contains($0) }) != false
      else { throw RecordStoreError.invalidSave }

      let itemID: UUID
      if target.isAddition {
        itemID =
          try target.clock == .meal
          ? nextAddedItemID(db, meal: target.meal, atMs: target.atMs, nowMs: atMs)
          : .recordID(atMs: atMs)
      } else {
        itemID = try payload.measurementItemID ?? .recordID(atMs: payload.openedAt)
      }
      guard itemID.isRecordID, try !hasRecordedWriteMeasurement(db, item: itemID)
      else { throw RecordStoreError.conflictingCapture }
      let item = itemID.recordKey
      let location =
        try target.isAddition
        ? nil : initialWriteLocation(db, payload: payload, item: item, save: save)
      try ensureSavedMeal(db, meal: target.meal)
      let (viewed, choice, place) = try writeSavePlace(
        db, target: target, location: location, save: save, atMs: atMs)
      let kept = choice == .kept ? viewed : nil
      let body = WriteRecordBody(
        owner: owner, op: save, changedAt: now, saveId: save,
        item: .init(
          at: recordDate(target.atMs), offsetMin: target.offsetMinutes, zone: nil,
          clockSource: target.clock, wallTime: target.wallTime, itemId: item, saveId: save,
          savedAt: now,
          appVersion: build.version, build: build.number, installId: install),
        name: .init(value: name),
        membership: .init(
          itemId: item, op: save, mealId: target.meal, saveId: save,
          action: target.action, basis: target.basis, rule: mealRule,
          dayKey: recordDayKey(
            atMs: target.atMs, offsetMinutes: target.offsetMinutes, wallTime: target.wallTime),
          shownDecisionId: viewed?.op, choice: choice, decidedAt: now),
        location: try location.map { try recordWireCopy($0) },
        pairedPlaceId: place?.op,
        shownDecision: try kept.map { try recordWireCopy($0.decision) },
        shownShop: try kept?.shop.map { try recordWireCopy($0) })
      let bytes = try APICodec.encoder().encode(body)
      guard bytes.count <= RecordLimits.operationBytes else {
        throw RecordEditError.operationTooLarge
      }
      try insertSavedItem(db, body.item)
      try insertSavedMembership(db, body.membership)
      if let location { try insertLocation(db, location) }
      try insertItemEditField(db, op: save, item: item, field: "name", value: name, changedAt: atMs)
      try preserveShownPlace(
        db, decision: kept.map { try recordWireCopy($0.decision) },
        shop: kept?.shop.map { try recordWireCopy($0) })
      try refreshArrangements(db, items: [item])
      guard let displayed = try displayedItemMeal(db, item: item),
        let mealID = UUID(uuidString: displayed)
      else { throw RecordStoreError.invalidSave }
      try relinkMealMemoOutbox(db, meal: target.meal)

      try enqueue(
        db, bytes: bytes, op: save, kind: body.kind, save: save, meal: target.meal,
        atMs: atMs, items: [item])
      if let place {
        try enqueue(
          db, body: place, op: place.op, kind: place.kind, save: save, meal: target.meal,
          atMs: atMs, items: arrangementLiveItemKeys(db, meal: displayed))
      }
      try recordEditUsage(
        db, events: [.writeSave(added: target.isAddition)], atMs: atMs, consent: usage)
      _ = try invalidateWriteDraft(db, expectedRevision: expectedRevision, atMs: atMs)
      let bandAfter = try latestMealKey(db, through: .max)
      try probe(.beforeSaveCommit)
      let landing: RecordWriteCompletion.Landing =
        switch payload.entry {
        case .add: .meal
        case .plus: displayed == bandAfter ? .band : .source
        }
      return RecordWriteCompletion(
        mealID: mealID, itemID: itemID, name: name, landing: landing,
        bandChanged: bandBefore != bandAfter)
    }
    try probe(.afterSaveCommit)
    return completed
  }

  private func writeSaveName(_ payload: RecordWriteDraftPayload) throws -> String {
    guard payload.items.count == 1 else { throw RecordStoreError.invalidSave }
    do {
      let name = try normalizeItemName(payload.items[0].name, unnamedLabel: recordUnnamedLabel)
      guard isRecordable(photoCount: 0, name: name), let name else {
        throw RecordEditError.invalidText
      }
      return name
    } catch ItemEditValueError.invalidText {
      throw RecordEditError.invalidText
    }
  }

  private func writeSaveTarget(
    _ db: Database, payload: RecordWriteDraftPayload, newMeal: String, nowMs: Int64
  ) throws -> WriteSaveTarget {
    let destination = try payload.entry.meal.map { snapshot in
      try writeDestination(db, payload: payload, snapshot: snapshot)
    }
    switch payload.entry {
    case .plus:
      let choice = payload.joiningChoice(destination?.place ?? .unknown)
      let joined = choice.action == .add ? destination : nil
      guard let basis = WriteRecordBodyMembershipBasis(rawValue: choice.basis.rawValue) else {
        throw RecordStoreError.invalidSave
      }
      let selected = try payload.selectedPlace?.savePlace(atMs: nowMs)
      // Preserve an empty opening place through a location result that arrives after the save.
      let keepEmpty = joined?.last == nil && joined != nil && joined?.previous == nil
      return .init(
        meal: joined?.meal ?? newMeal, atMs: payload.openedAt, offsetMinutes: payload.offsetMinutes,
        wallTime: nil, clock: .opened, action: joined?.last == nil ? .new : .add, basis: basis,
        previous: joined?.previous,
        selectedPlace: selected ?? (keepEmpty ? RecordPlace.noPlace : nil))
    case .add(let snapshot):
      guard let destination else { throw RecordStoreError.invalidSave }
      guard try writeMealItemsKnown(db, mealID: snapshot.mealID) else {
        throw RecordStoreError.mealStillLoading
      }
      return .init(
        meal: destination.meal,
        atMs: snapshot.wasCurrent ? payload.openedAt : destination.last?.atMs ?? snapshot.startedAt,
        offsetMinutes: snapshot.wasCurrent
          ? payload.offsetMinutes
          : (destination.last == nil
            ? snapshot.startedOffsetMinutes : destination.last?.offsetMinutes),
        wallTime: snapshot.wasCurrent
          ? nil : (destination.last == nil ? snapshot.startedWallTime : destination.last?.wallTime),
        clock: snapshot.wasCurrent ? .opened : .meal,
        action: destination.last == nil ? .new : .add, basis: .chosen,
        previous: destination.previous, selectedPlace: nil)
    }
  }

  private struct WriteDestination {
    let meal: String
    let last: RecordItemView?
    let previous: PlaceRecordBody?

    var place: RecordMealPlace {
      previous.map { .decided($0.decision, shop: $0.shop) } ?? .unknown
    }
  }

  /// Uses the live linked meal or restores the opening copy under its original ID.
  private func writeDestination(
    _ db: Database, payload: RecordWriteDraftPayload, snapshot: RecordWriteMealSnapshot
  ) throws -> WriteDestination {
    let capture = RecordCapture(
      atMs: payload.openedAt, offsetMinutes: payload.offsetMinutes, position: nil)
    let option = try mealJoiningOption(db, capture: capture, shownMealID: snapshot.mealID)
    if let meal = option.meal {
      return .init(meal: meal, last: option.items.first, previous: option.place)
    }
    let previous = snapshot.decision.map {
      PlaceRecordBody(
        owner: owner, op: $0.decisionId, changedAt: $0.selectedAt, saveId: $0.saveId,
        decision: $0, shop: snapshot.shop)
    }
    return .init(meal: snapshot.mealID.recordKey, last: nil, previous: previous)
  }

  private func initialWriteLocation(
    _ db: Database, payload: RecordWriteDraftPayload, item: String, save: String
  ) throws -> SaveRecordBodyLocation {
    let fix = payload.locationFix
    let window = try fixWindow(db, item: item)
    if fix == nil, window == nil {
      try persistFixWindow(
        db, item: item, window: .init(capturedAt: recordDate(payload.openedAt), recent: []))
    }
    return .init(
      itemId: item, op: save, saveId: save, state: fix?.state ?? .pending,
      position: (fix?.position ?? window?.best?.recordPosition)?.wirePosition,
      region: fix?.region, resolvedAt: fix.map { recordDate($0.atMs) })
  }

  private func writeSavePlace(
    _ db: Database, target: WriteSaveTarget, location: SaveRecordBodyLocation?,
    save: String, atMs: Int64
  ) throws -> (PlaceRecordBody?, WriteRecordBodyMembershipChoice, PlaceRecordBody?) {
    let surface: PlaceRecordBodyDecisionSurface = .preview
    let previous = target.previous
    let viewed = previous?.decision.mealId == target.meal ? previous : nil
    if target.selectedPlace == nil, let previous, viewed == nil {
      // A decision from an absorbed meal cannot be embedded under a different meal ID.
      guard
        let inherited = RecordMealPlace.decided(previous.decision, shop: previous.shop).selection
      else { throw RecordStoreError.invalidSave }
      let automatic = previous.decision.origin == .auto
      try preserveShownPlace(
        db, decision: nil, shop: previous.shop.map { try recordWireCopy($0) })
      let place = try writePlace(
        db, place: inherited, meal: target.meal, save: save, parent: nil,
        automatic: automatic, surface: surface, position: nil, atMs: atMs)
      return (nil, automatic ? .automatic : .selected, place)
    }
    if target.selectedPlace == nil, viewed != nil { return (viewed, .kept, nil) }
    let place = try pairedSavePlace(
      db, selectedPlace: target.selectedPlace, surface: surface,
      choice: target.selectedPlace == nil ? .automatic : .selected, viewed: viewed,
      position: nil, resolvedRegion: location?.region, meal: target.meal, save: save, atMs: atMs)
    return (viewed, target.selectedPlace == nil ? .automatic : .selected, place)
  }
}

extension RecordWriteDraftPayload.Place {
  fileprivate func savePlace(atMs: Int64) throws -> RecordPlace {
    switch self {
    case .shop(let id): .shop(id)
    case .newShop(let name): try .newShop(id: .recordID(atMs: atMs), name: name)
    case .home: .home
    case .region(let region): .region(region)
    case .noPlace: .noPlace
    }
  }
}
