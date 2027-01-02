import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

struct PickSavePhoto {
  let selection: RecordPickedPhoto
  let metadata: RecordPickedPhoto.Metadata
  let times: PickedPhotoTimes

  var id: String { selection.copyID.recordKey }

  var mealPhoto: PickedMealPhoto {
    .init(
      id: id, originalSha256: metadata.originalSHA256,
      capture: .init(
        atMs: times.comparisonAtMs, offsetMinutes: times.item.offsetMinutes,
        position: metadata.position?.point, wallTime: times.item.wallTime))
  }
}

struct PickSaveItem {
  let photo: PickSavePhoto
  let clock: PickedClock
  let source: PickRecordBodyItemClockSource
  let basis: PickRecordBodyMembershipBasis

  init(
    _ photo: PickSavePhoto, basis: PickRecordBodyMembershipBasis,
    shownClock: RecordPickDraftPayload.Meal.ItemClock? = nil
  ) {
    self.photo = photo
    self.basis = basis
    if let shownClock {
      clock = .init(
        atMs: shownClock.atMs, offsetMinutes: shownClock.offsetMinutes,
        wallTime: shownClock.wallTime)
      switch shownClock.source {
      case .exif: source = .exif
      case .opened: source = .opened
      case .meal: source = .meal
      }
    } else {
      clock = photo.times.item
      switch photo.times.itemSource {
      case .exif: source = .exif
      case .opened: source = .opened
      case .meal: source = .meal
      }
    }
  }

  var order: AddedPickedItemOrder {
    .init(
      id: photo.id, atMs: clock.atMs, takenAtMs: photo.times.takenAtMs,
      selectionIndex: photo.selection.selectionNumber)
  }
}

struct PickSaveMeal {
  enum Place {
    case kept
    case opening(RecordWriteMealSnapshot)
    case automatic(RecordPlace?)
    case inherited(RecordPlace)
    case selected(RecordPlace)

    init(_ meal: RecordPickDraftPayload.Meal) {
      if let selected = meal.selectedPlace {
        self = .selected(selected)
      } else {
        switch meal.defaultPlace {
        case .automatic(let place): self = .automatic(place)
        case .inherited(let place): self = .inherited(place)
        }
      }
    }
  }

  let id: String
  let existingStart: Int64?
  let replacedRemovedMeal: Bool
  var items: [PickSaveItem]
  let place: Place
  let countsAsLatest: Bool

  var firstAt: Int64 { min(existingStart ?? .max, items.map(\.clock.atMs).min() ?? .max) }

  var orderedItems: [PickSaveItem] {
    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.photo.id, $0) })
    return orderPickedMealItems(existing: [], added: items.map(\.order)).compactMap { byID[$0] }
  }
}

struct PickSaveNames {
  struct Dish {
    let members: [UUID]
    let nameSource: UUID?
    let replacement: ItemEditValue<String>?
  }

  private(set) var originals: [UUID: String] = [:]
  private(set) var dishes: [String: [Dish]] = [:]

  init(meals: [PickSaveMeal], groups: [RecordPickDraftPayload.Group]) throws {
    let order = Dictionary(
      uniqueKeysWithValues: meals.map { meal in
        (meal.id, meal.orderedItems.map(\.photo.selection.copyID))
      })
    for item in meals.flatMap(\.items) {
      let photo = item.photo.selection
      originals[photo.copyID] = try normalizeItemName(photo.name, unnamedLabel: recordUnnamedLabel)
    }
    for group in groups {
      let copies = Set(group.copyIDs)
      let partitions = order.mapValues { $0.filter(copies.contains) }.filter { !$0.value.isEmpty }
      let survivors = Set(partitions.values.joined())
      guard let firstSurvivor = group.copyIDs.first(where: survivors.contains) else { continue }
      let selected = try normalizeItemName(group.selectedName, unnamedLabel: recordUnnamedLabel)
      let edited = try group.replacementName.map {
        ItemEditValue(value: try normalizeItemName($0, unnamedLabel: recordUnnamedLabel))
      }
      for (meal, members) in partitions {
        guard let lead = members.first else { continue }
        let source = selected.flatMap {
          group.sourceOfSelectedName(in: members, value: $0, names: originals)
        }
        let replacement = members.contains(firstSurvivor) ? edited : nil
        if members.count > 1 {
          // When a selected name's photo disappears, keep the name shown on the remaining dish.
          let kept =
            partitions.count == 1 && source == nil
            ? selected.map { ItemEditValue(value: $0) } : nil
          dishes[meal, default: []].append(
            .init(
              members: members, nameSource: source, replacement: replacement ?? kept))
        } else if let replacement {
          originals[lead] = replacement.value
        } else if partitions.count == 1, let selected {
          originals[lead] = selected
        }
      }
    }
  }
}

struct PickSaveTiming {
  let opened: PickedClock
  let nowMs: Int64
  let offsetMinutes: Int
  let offsets: [String: InferredPhotoTime]

  func photo(_ selection: RecordPickedPhoto, addition: PickedAdditionWindow? = nil)
    -> PickSavePhoto?
  {
    guard selection.isReady, let metadata = selection.metadata else { return nil }
    let times = pickedPhotoTimes(
      photo: .init(
        atMs: metadata.atMs, offsetMinutes: metadata.offsetMinutes, wallTime: metadata.wallTime),
      opened: opened, nowMs: nowMs, currentOffsetMinutes: offsetMinutes,
      inferredOffsetMinutes: offsets[selection.copyID.recordKey]?.offsetMinutes, addition: addition)
    return .init(selection: selection, metadata: metadata, times: times)
  }
}

extension RecordStore {
  func pickSaveTiming(
    _ db: Database, payload: RecordPickDraftPayload, atMs: Int64, offsetMinutes: Int
  ) throws -> PickSaveTiming {
    let inputs = payload.photos.filter(\.isReady).map {
      $0.offsetInput(isInJapan: $0.metadata?.region != nil)
    }
    let references = try pickedPhotoOffsetReferences(db, photos: inputs)
    return .init(
      opened: .init(atMs: payload.openedAt, offsetMinutes: payload.offsetMinutes),
      nowMs: atMs, offsetMinutes: offsetMinutes,
      offsets: inferPhotoOffsets(photos: inputs, records: references, nowMs: atMs))
  }

  func pickSaveMeals(
    _ db: Database, payload: RecordPickDraftPayload, timing: PickSaveTiming,
    photos: [PickSavePhoto]
  ) throws -> [PickSaveMeal] {
    var links = try arrangementMealLinks(db)
    if let snapshot = payload.entry.meal {
      return [
        try pickAdditionMeal(db, snapshot: snapshot, timing: timing, photos: photos, links: &links)
      ]
    }

    let byID = Dictionary(uniqueKeysWithValues: photos.map { ($0.selection.copyID, $0) })
    var planned: [PickSaveMeal] = []
    var removed: [PickSavePhoto] = []
    var recordedIndexes: [String: Int] = [:]
    var assignedCount = 0
    for meal in payload.meals {
      let assignments = meal.assignments.compactMap { assignment in
        byID[assignment.copyID].map { (assignment, $0) }
      }
      guard !assignments.isEmpty else { continue }
      assignedCount += assignments.count
      let bases = Set(
        assignments.map { assignment, _ in
          if case .manual(let automatic) = assignment.placement, let automatic { return automatic }
          return meal.destination.id
        })
      switch meal.destination {
      case .new:
        let items = assignments.map { assignment, photo in
          PickSaveItem(
            photo,
            basis: pickBasis(assignment, destination: meal.destination.id, merged: bases.count > 1),
            shownClock: assignment.itemClock)
        }
        planned.append(
          .init(
            id: try UUID.recordID(atMs: timing.nowMs).recordKey, existingStart: nil,
            replacedRemovedMeal: false, items: items, place: .init(meal), countsAsLatest: true))
      case .recorded(let snapshot):
        let target = links.target(snapshot.mealID.recordKey)
        guard try writeMealItemsKnown(db, mealID: snapshot.mealID) else {
          throw RecordStoreError.mealStillLoading
        }
        guard
          let window = try pickedAdditionWindow(db, meal: target, wasCurrent: snapshot.wasCurrent)
        else {
          removed.append(contentsOf: assignments.map(\.1))
          continue
        }
        let items = assignments.map { assignment, photo in
          PickSaveItem(
            photo, basis: pickBasis(assignment, destination: meal.destination.id, merged: false),
            shownClock: assignment.itemClock)
        }
        if let index = recordedIndexes[target] {
          planned[index].items.append(contentsOf: items)
        } else {
          recordedIndexes[target] = planned.count
          planned.append(
            .init(
              id: target, existingStart: window.first.atMs, replacedRemovedMeal: false,
              items: items, place: .kept,
              countsAsLatest: true))
        }
      }
    }
    guard assignedCount == photos.count else { throw RecordStoreError.invalidSave }

    // Only photos whose destination disappeared are assigned again, into new meals.
    let replacements = assignPickedPhotos(
      items: [], photos: removed.map(\.mealPhoto), fixed: .init())
    let removedByID = Dictionary(uniqueKeysWithValues: removed.map { ($0.id, $0) })
    for group in Dictionary(grouping: replacements, by: \.destination.id).values {
      let items = group.compactMap { removedByID[$0.photoId] }
      planned.append(
        .init(
          id: try UUID.recordID(atMs: timing.nowMs).recordKey, existingStart: nil,
          replacedRemovedMeal: true,
          items: items.map { PickSaveItem($0, basis: .automatic) }, place: .automatic(nil),
          countsAsLatest: true))
    }
    return planned
  }

  private func pickAdditionMeal(
    _ db: Database, snapshot: RecordWriteMealSnapshot, timing: PickSaveTiming,
    photos: [PickSavePhoto], links: inout MealLinks
  ) throws -> PickSaveMeal {
    guard try writeMealItemsKnown(db, mealID: snapshot.mealID) else {
      throw RecordStoreError.mealStillLoading
    }
    let target = links.target(snapshot.mealID.recordKey)
    let window = try pickedAdditionWindow(db, meal: target, wasCurrent: snapshot.wasCurrent)
    let items = photos.map { photo in
      if let window, let timed = timing.photo(photo.selection, addition: window) {
        return PickSaveItem(timed, basis: .chosen)
      }
      let fallback: RecordPickDraftPayload.Meal.ItemClock =
        if snapshot.wasCurrent {
          .init(
            atMs: timing.opened.atMs, offsetMinutes: timing.opened.offsetMinutes, wallTime: nil,
            source: .opened)
        } else {
          .init(
            atMs: snapshot.startedAt, offsetMinutes: snapshot.startedOffsetMinutes,
            wallTime: snapshot.startedWallTime, source: .meal)
        }
      return PickSaveItem(photo, basis: .chosen, shownClock: fallback)
    }
    return .init(
      id: window == nil ? snapshot.mealID.recordKey : target, existingStart: window?.first.atMs,
      replacedRemovedMeal: window == nil, items: items,
      place: window == nil ? .opening(snapshot) : .kept, countsAsLatest: snapshot.wasCurrent)
  }
}

private func pickBasis(
  _ assignment: RecordPickDraftPayload.Meal.Assignment,
  destination: RecordPickDraftPayload.Meal.ID, merged: Bool
) -> PickRecordBodyMembershipBasis {
  guard case .manual(let automatic) = assignment.placement else {
    return .automatic
  }
  switch assignment.manualBasis {
  case .split: return .split
  case .moved: return .moved
  case .merged: return .merged
  case nil: break
  }
  guard automatic != destination else { return .automatic }
  if merged { return .merged }
  switch destination {
  case .new: return .split
  case .recorded: return .moved
  }
}

extension RecordPickDraftPayload {
  func needsPickDayRefresh(_ timing: PickSaveTiming, photos: [PickSavePhoto]) -> Bool {
    guard case .plus = entry,
      let opened = dayOf(atMs: openedAt, offsetMinutes: offsetMinutes),
      let today = dayOf(atMs: timing.nowMs, offsetMinutes: timing.offsetMinutes),
      (today.y, today.m, today.d) > (opened.y, opened.m, opened.d)
    else { return false }
    let clocks = Dictionary(
      uniqueKeysWithValues: photos.map { ($0.selection.copyID, $0.times.itemSource) })
    for meal in meals {
      let visible = meal.assignments.filter { clocks[$0.copyID] != nil }
      let hasDatedPhoto = visible.contains { clocks[$0.copyID] == .exif }
      for assignment in visible where clocks[assignment.copyID] == .opened {
        switch assignment.placement {
        case .automatic: return true
        case .manual:
          if case .new = meal.destination, !hasDatedPhoto { return true }
        }
      }
    }
    return false
  }
}
