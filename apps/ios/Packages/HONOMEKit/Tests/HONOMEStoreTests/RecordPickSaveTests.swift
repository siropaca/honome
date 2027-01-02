import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordPickSaveTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private static let build = RecordBuild(version: "1", number: 1178)
  private static let bytes = jpeg()
  private static let day: Int64 = 86_400_000

  @Test(arguments: [true, false])
  func addsPhotosToCurrentOrPreviousMealUsingSeparateClocks(current: Bool) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let capture = try await localCapture(storage)
    let meal = try await take(storage, capture, .init(mode: .new, selectedPlace: .home))
    let opened = fixtureTime + 60_000
    let shown = try #require(
      try await storage.recordSnapshot(req(fixtureTime, sheet: meal.mealID)).sheet)
    guard case .decided(let decision, _) = shown.place else {
      Issue.record("Expected the original place")
      return
    }
    let snapshot = mealSnapshot(meal.mealID, current: current, decision: decision)
    let files = try files(database)
    var previous = try photo(1, atMs: fixtureTime - Self.day, in: files, withPosition: true)
    previous.name = "Previous dish"
    let within = try photo(2, atMs: fixtureTime, in: files)
    let undated = try photo(3, in: files)
    let draft = RecordPickDraftPayload(
      openedAt: opened, offsetMinutes: 540, entry: .add(to: snapshot),
      photos: [undated, within, previous])
    let revision = try await checkpoint(storage, draft)
    _ = try await storage.changeMealPlace(shown: shown, place: .noPlace, atMs: opened + 1)
    let completion = try await save(storage, revision: revision, atMs: opened + Self.day)
    let operations = try await picks(storage)
    #expect(
      operations.map(\.membership.mealId) == Array(repeating: meal.mealID.recordKey, count: 3))
    #expect(
      operations.allSatisfy {
        $0.membership.basis == .chosen && $0.membership.countsAsLatest == current
      })
    let bodyFor = Dictionary(uniqueKeysWithValues: operations.map { ($0.source.localId, $0) })
    let old = try #require(bodyFor[previous.libraryID])
    #expect(old.photo.at == recordDate(fixtureTime - Self.day))
    #expect(old.item.at == recordDate(current ? opened : fixtureTime))
    #expect(old.item.clockSource == (current ? .opened : .meal))
    #expect(old.location.position?.source == "photo")
    #expect(old.name?.value == previous.name)
    #expect(completion.places[meal.mealID]?.selection == RecordPlace.noPlace)
    #expect(try pageWires(database, completion).map(\.kind) == ["pick", "pick", "pick"])
    let recent = try #require(bodyFor[within.libraryID])
    #expect(recent.item.clockSource == .exif && recent.item.at == recent.photo.at)
    let unknown = try #require(bodyFor[undated.libraryID])
    #expect(
      unknown.photo.at == nil && unknown.photo.offsetMin == nil && unknown.photo.wallTime == nil)
    #expect(unknown.photo.clockSource == .unknown)
    #expect(try await storage.mealSnapshot(id: meal.mealID)?.items.first?.id == capture.itemID)
    #expect(
      completion.items.map(\.copyID)
        == (current
          ? [within.copyID, previous.copyID, undated.copyID]
          : [previous.copyID, within.copyID, undated.copyID]))
  }

  @Test func aNewMealUsesTheRegionOfTheFirstLocatedPhoto() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let name = "Fixture region"
    let region = SaveRecordBodyLocationRegion(
      datasetYear: 2000, areaCode: "00000", level: .municipality,
      originalName: name, label: name, dictionaryVersion: "fixture")
    let unlocated = try photo(1, atMs: fixtureTime - 2_000, in: files)
    let located = try photo(
      2, atMs: fixtureTime - 1_000, in: files, withPosition: true, region: region)
    let later = try photo(3, atMs: fixtureTime, in: files, withPosition: true)
    let result = try await save(
      storage, revision: checkpoint(storage, plus([later, unlocated, located])))
    let wires = try pageWires(database, result)
    guard case .pick(let pick) = wires[1].body, case .place(let place) = wires.last?.body else {
      Issue.record("Expected the photo's region and its paired pick")
      return
    }
    #expect(pick.source.localId == located.libraryID)
    #expect(pick.membership.choice == .automatic && pick.pairedPlaceId == place.op)
    #expect(place.saveId == pick.op && place.decision.origin == .auto)
    #expect(place.decision.region?.label == region.label)
  }

  @Test(arguments: [nil, "Renamed dish", ""] as [String?])
  func groupNamesMatchSeparatingBeforeSave(editedName: String?) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let draft = try namedPage(database, editedName: editedName)
    var separated = draft
    separated.dissolveGroup(containing: draft.photos[1].copyID)
    let expectedNames = try separated.photos.map {
      try normalizeItemName($0.name, unnamedLabel: recordUnnamedLabel)
    }

    let result = try await save(storage, revision: checkpoint(storage, draft))
    let lead = try #require(result.items.first)
    let meal = try #require(try await storage.mealSnapshot(id: lead.mealID))
    let dish = try #require(meal.items.first)
    #expect(meal.items.count == 1)
    #expect(dish.members.map(\.id) == result.items.map(\.itemID))
    #expect(dish.name == (editedName == "" ? nil : editedName ?? draft.photos[1].name))

    let wires = try pageWires(database, result)
    #expect(
      wires.map(\.kind) == ["pick", "pick", "place", "arrange"]
        + (editedName == nil ? [] : ["edit"]))
    let picks = wires.compactMap { wire -> PickRecordBody? in
      if case .pick(let body) = wire.body { body } else { nil }
    }
    #expect(picks.compactMap { $0.name?.value } == draft.photos.map { recordTrim($0.name) })
    guard case .arrange(let pair, _) = wires[3].body,
      case .pair(let members, let nameOp, _) = pair.action
    else {
      Issue.record("Expected a pair operation")
      return
    }
    #expect(members == result.items.map { $0.itemID.recordKey })
    #expect(pair.from == lead.mealID.recordKey && nameOp == picks.last?.op)
    if let editedName, case .edit(let edit) = wires.last?.body {
      #expect(edit.pairOp == pair.op && edit.itemId == lead.itemID.recordKey)
      #expect(edit.name?.value == (editedName.isEmpty ? nil : editedName))
    }
    let apart = try await storage.commitArrangement(
      from: .init(meal), action: .apart(itemID: dish.id), atMs: fixtureTime + 10)
    guard case .saved = apart else {
      Issue.record("Expected to separate the dish, got \(apart)")
      return
    }
    let restored = try #require(try await storage.mealSnapshot(id: lead.mealID))
    #expect(restored.items.map(\.id) == result.items.map(\.itemID))
    #expect(restored.items.map(\.name) == expectedNames)
  }

  @Test(arguments: [true, false])
  func aGroupKeepsItsVisibleNameAfterLosingOnePhoto(firstMissing: Bool) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    var draft = try namedPage(database, editedName: firstMissing ? "Renamed dish" : nil)
    var third = try photo(3, atMs: fixtureTime, in: files(database))
    third.name = "Third dish"
    draft.photos.append(third)
    draft.meals[0].assignments.append(.init(copyID: third.copyID))
    draft.groups[0].copyIDs.append(third.copyID)
    draft.photos[firstMissing ? 0 : 1].isExcluded = true
    var separated = draft
    separated.dissolveGroup(containing: third.copyID)
    let expected: [String?] = separated.photos.filter(\.isReady).map { $0.name }

    let saved = try await save(storage, revision: checkpoint(storage, draft))
    let first = try #require(saved.items.first)
    let meal = try #require(try await storage.mealSnapshot(id: first.mealID))
    let dish = try #require(meal.items.first)
    #expect(dish.name == draft.groups[0].name)
    #expect(dish.members.count == 2)
    _ = try await storage.commitArrangement(
      from: .init(meal), action: .apart(itemID: dish.id), atMs: fixtureTime + 10)
    #expect(try await storage.mealSnapshot(id: first.mealID)?.items.map(\.name) == expected)
  }

  @Test(arguments: [true, false])
  func splitMealInheritsTheShopWithoutUsingItsPhotoPosition(splitFirst: Bool) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let shop = try rid()
    let unlocated = try photo(1, atMs: fixtureTime - 2_000, in: files)
    let selected = try photo(
      2, atMs: fixtureTime, in: files, withPosition: true, latitude: 10)
    let extra = try photo(3, atMs: fixtureTime + 1_000, in: files, withPosition: true, latitude: 20)
    let inherited = try photo(
      4, atMs: fixtureTime + (splitFirst ? -3_000 : 2_000), in: files,
      withPosition: true, latitude: 30)
    let place = RecordPlace.newShop(id: shop, name: "Fixture shop")
    var original = newMeal([extra, unlocated, selected])
    original.selectedPlace = place
    var split = newMeal([inherited])
    split.defaultPlace = .inherited(place)
    split.assignments[0].placement = .manual(automaticDestination: original.destination.id)
    split.assignments[0].manualBasis = .split
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 540, entry: .plus,
      photos: [unlocated, selected, extra, inherited], meals: [original, split])
    let result = try await save(storage, revision: checkpoint(storage, draft))
    let wires = try pageWires(database, result)
    let picks = wires.compactMap { wire -> PickRecordBody? in
      if case .pick(let body) = wire.body { body } else { nil }
    }
    let places = wires.compactMap { wire -> PlaceRecordBody? in
      if case .place(let body) = wire.body { body } else { nil }
    }
    let paired = try #require(picks.first { $0.pairedPlaceId != nil })
    let selection = try #require(places.first { $0.saveId != nil })
    let inheritedPlace = try #require(places.first { $0.saveId == nil })
    let splitPick = try #require(picks.first { $0.membership.basis == .split })
    #expect(paired.source.localId == selected.libraryID)
    #expect(paired.pairedPlaceId == selection.op && paired.op == selection.saveId)
    #expect(selection.decision.mealId == paired.membership.mealId)
    #expect(inheritedPlace.decision.saveId == nil && splitPick.pairedPlaceId == nil)
    #expect(inheritedPlace.decision.mealId == splitPick.membership.mealId)
    #expect(selection.shop == inheritedPlace.shop)
    #expect(selection.shop?.position?.lat == 10)
    #expect(splitPick.location.position?.lat == 30)
    #expect(wires.allSatisfy { $0.kind != "arrange" })
    try await storage.access { store in
      try store.read { db, _ in
        let catalog = try store.shopCatalog(db, search: .sheet(result.items[0].mealID))
        let projection = try #require(catalog.projections.first)
        #expect((projection.registered ?? projection.lastPosition)?.lat == 10)
        #expect(projection.lastPosition?.lat == 10)
      }
    }
  }

  @Test(arguments: [RecordPlace.home, .noPlace])
  func selectedPlacePairsWithEarliestPhotoWhenNoneHasPosition(place: RecordPlace) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let first = try photo(1, atMs: fixtureTime - 1_000, in: files)
    let later = try photo(2, atMs: fixtureTime, in: files)
    var draft = plus([later, first])
    draft.meals[0].selectedPlace = place
    let result = try await save(storage, revision: checkpoint(storage, draft))
    let wires = try pageWires(database, result)
    guard case .pick(let anchor) = wires[0].body, case .pick(let other) = wires[1].body,
      case .place(let decision) = wires[2].body
    else {
      Issue.record("Expected two picks and a place")
      return
    }
    #expect(anchor.source.localId == first.libraryID && anchor.op == decision.saveId)
    #expect(anchor.pairedPlaceId == decision.op && other.pairedPlaceId == nil)
    #expect(result.places.values.first?.selection == place)
  }

  @Test func travelPageWithOneHundredPhotosKeepsShownMealsAndOriginalPaths() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    var photos: [RecordPickedPhoto] = []
    var meals: [RecordPickDraftPayload.Meal] = []
    for day in 1...5 {
      let batch = try (1...20).map {
        try photo(day * 20 + $0, atMs: fixtureTime - Int64(day) * Self.day, in: files)
      }
      photos.append(contentsOf: batch)
      meals.append(newMeal(batch.reversed()))
    }
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 540, entry: .plus, photos: photos.reversed(),
      meals: meals)
    let revision = try await checkpoint(storage, draft)
    let completed = try await save(storage, revision: revision)
    let bodies = try await picks(storage)
    #expect(completed.items.count == 100)
    #expect(Set(completed.items.map(\.mealID)).count == 5)
    #expect(Set(bodies.map(\.item.savedAt)) == [recordDate(fixtureTime)])
    #expect(bodies.filter { $0.membership.action == .new }.count == 5)
    #expect(bodies.map(\.item.at) == bodies.map(\.item.at).sorted())
    #expect(bodies.map(\.op) == bodies.map(\.op).sorted())
    let manifest = try manifests(database).read(completed.saveGroup.recordKey)
    #expect(manifest.operations.count == 100)
    #expect(Set(manifest.photos.map(\.copyID)) == Set(photos.map(\.copyID)))
    #expect(try await storage.openPickDraft().draft == nil)
    for item in completed.items {
      let url = try await storage.access { store in
        try store.read { db, _ in try store.localOriginalURL(db, photo: item.photoID.recordKey) }
      }
      #expect(url?.path == files.original(item.copyID).path)
    }
  }

  @Test func duplicateStopsWholeSaveAndReturnsOnlyTheMatchedCopy() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let otherWindow = self.storage(database)
    let files = try files(database)
    let first = try photo(1, in: files)
    let firstRevision = try await checkpoint(storage, plus([first]))
    let existing = try await save(otherWindow, revision: firstRevision)
    let prior = try #require(existing.items.first)
    var duplicate = try photo(1, in: files)
    duplicate.name = "Fixture dish"
    let unique = try photo(2, in: files)
    var draft = plus([duplicate, unique])
    draft.groups = [
      .init(
        copyIDs: [duplicate.copyID, unique.copyID], nameSourceCopyID: duplicate.copyID,
        selectedName: duplicate.name)
    ]
    let revision = try await checkpoint(storage, draft, expected: existing.revision)
    let result = try await storage.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    guard case .alreadyRecorded(let matches) = result else {
      Issue.record("Expected a duplicate result")
      return
    }
    #expect(Set(matches.keys) == [duplicate.copyID])
    #expect(matches[duplicate.copyID]?.itemID == prior.itemID)
    #expect(try await picks(storage).count == 1)
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    #expect(try manifests(database).groups() == [existing.saveGroup.recordKey])
  }

  @Test func onlyUndatedPlusPhotosThatNeedTodayStopAtFive() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let five = recordMilliseconds(try Date.ISO8601FormatStyle().parse("2027-01-02T05:00:00Z"))
    let photo = try photo(1, in: files)
    let draft = plus([photo], opened: five - 1, offset: 0)
    let revision = try await checkpoint(storage, draft)
    let result = try await storage.completePickDraft(
      expectedRevision: revision, atMs: five, offsetMinutes: 0)
    #expect(result == .dayChanged)
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    #expect(try await picks(storage).isEmpty)
    let updated = plus([photo], opened: five, offset: 0)
    let refreshed = try await checkpoint(storage, updated, expected: revision)
    _ = try await save(storage, revision: refreshed, atMs: five, offset: 0)
    let body = try #require(try await picks(storage).first)
    #expect(body.item.at == recordDate(five) && body.item.clockSource == .opened)
    #expect(body.membership.dayKey == "2027-01-02")
    #expect(body.photo.at == nil && body.photo.wallTime == nil && body.photo.offsetMin == nil)
  }

  @Test func datedAndManuallyAnchoredPhotosKeepTheShownDayAcrossFive() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let five = recordMilliseconds(try Date.ISO8601FormatStyle().parse("2027-01-02T05:00:00Z"))
    let dated = try photo(1, atMs: five - 60_000, offset: 0, in: files)
    let undated = try photo(2, in: files)
    let meal = RecordPickDraftPayload.Meal(
      destination: .new(draftID: UUID()),
      assignments: [
        .init(copyID: dated.copyID),
        .init(
          copyID: undated.copyID, placement: .manual(automaticDestination: nil),
          itemClock: .init(atMs: five - 1, offsetMinutes: 0, wallTime: nil, source: .opened)),
      ])
    let draft = RecordPickDraftPayload(
      openedAt: five - 1, offsetMinutes: 0, entry: .plus, photos: [dated, undated], meals: [meal])
    let revision = try await checkpoint(storage, draft)
    _ = try await save(storage, revision: revision, atMs: five, offset: 0)
    #expect(try await picks(storage).map(\.membership.dayKey) == ["2027-01-01", "2027-01-01"])
  }

  @Test(arguments: [true, false])
  func removedMealUsesOpeningContextOnlyForExplicitAdd(adding: Bool) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let old = try await localCapture(storage)
    let shown = try await take(
      storage, old, .init(mode: .new, selectedPlace: .home))
    let decision = try #require(try await storage.mealSnapshot(id: shown.mealID)?.place)
    guard case .decided(let place, _) = decision else {
      Issue.record("Expected a home decision")
      return
    }
    let snapshot = mealSnapshot(shown.mealID, current: false, decision: place)
    let files = try files(database)
    let pickedAt = fixtureTime - Self.day
    var selected = try photo(1, atMs: pickedAt, in: files)
    selected.name = "First dish"
    var other = try photo(2, atMs: pickedAt, in: files)
    other.name = "Second dish"
    let proposed = RecordPickDraftPayload.Meal(
      destination: .recorded(snapshot),
      assignments: [selected, other].map { .init(copyID: $0.copyID) })
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 540, entry: adding ? .add(to: snapshot) : .plus,
      photos: [selected, other], meals: [proposed],
      groups: [
        .init(
          copyIDs: [selected.copyID, other.copyID], nameSourceCopyID: other.copyID,
          selectedName: other.name, editedName: "Renamed dish")
      ])
    let revision = try await checkpoint(storage, draft)
    _ = try await storage.removeItem(old.itemID, request: req(fixtureTime + 1, sheet: shown.mealID))
    let result = try await save(storage, revision: revision, atMs: fixtureTime + 2)
    let item = try #require(result.items.first)
    let body = try #require(try await picks(storage).first)
    #expect(item.replacedRemovedMeal && item.shownMealID == shown.mealID)
    #expect((item.mealID == shown.mealID) == adding)
    #expect(body.photo.at == recordDate(pickedAt))
    #expect(body.item.at == recordDate(adding ? fixtureTime : pickedAt))
    #expect(body.membership.action == .new)
    #expect(try await storage.mealSnapshot(id: item.mealID)?.items.first?.name == "Renamed dish")
    #expect(try await storage.mealSnapshot(id: item.mealID)?.items.map(\.id) == [item.itemID])
    #expect(result.places[item.mealID]?.selection == (adding ? .home : nil))
    let places = try pageWires(database, result).compactMap { wire -> PlaceRecordBody? in
      if case .place(let body) = wire.body { body } else { nil }
    }
    #expect(places.count == (adding ? 1 : 0))
    #expect(places.allSatisfy { $0.decision.mealId == item.mealID.recordKey && $0.saveId == nil })
  }

  @Test func followsMergedMealButKeepsTheMealThatWasShownInTheResult() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let first = try await localCapture(storage)
    let second = try await localCapture(storage, atMs: fixtureTime + 1_000)
    let keep = try await take(storage, first, .init(mode: .new))
    let absorb = try await take(storage, second, .init(mode: .new))
    let from = try #require(try await storage.mealSnapshot(id: keep.mealID))
    let to = try #require(try await storage.mealSnapshot(id: absorb.mealID))
    let snapshot = mealSnapshot(absorb.mealID, current: true)
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime + 2_000, offsetMinutes: 540, entry: .add(to: snapshot),
      photos: [try photo(1, in: files)])
    let revision = try await checkpoint(storage, draft)
    let merge = try await storage.commitArrangement(
      from: .init(from), action: .merge(with: .init(to), selectedPlace: nil),
      atMs: fixtureTime + 3_000)
    guard case .saved = merge else {
      Issue.record("Expected to merge the recorded meals, got \(merge)")
      return
    }
    let result = try await save(storage, revision: revision, atMs: fixtureTime + 4_000)
    let item = try #require(result.items.first)
    #expect(item.mealID == keep.mealID && item.shownMealID == absorb.mealID)
    #expect(!item.replacedRemovedMeal)
    #expect(try await storage.mealSnapshot(id: keep.mealID)?.items.count == 3)
  }

  @Test func unreadConfirmationIsBoundToTheDraftWithoutDiscardingThosePhotosOnFailure() async throws
  {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let ready = try photo(1, in: files)
    var unread = try photo(2, in: files)
    unread.name = "Selected dish name"
    unread.state = .unread
    var draft = plus([ready, unread])
    draft.groups = [
      .init(
        copyIDs: [ready.copyID, unread.copyID], nameSourceCopyID: unread.copyID,
        selectedName: unread.name)
    ]
    let revision = try await checkpoint(storage, draft)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    }
    let store = try database.records(ticket: ticket, build: Self.build)
    #expect(throws: POSIXError(.ENOSPC)) {
      try store.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540,
        confirmedUnreadCopyIDs: [unread.copyID]
      ) { _ in throw POSIXError(.ENOSPC) }
    }
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    #expect(FileManager.default.fileExists(atPath: files.original(unread.copyID).path))
    let outcome = try await storage.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540,
      confirmedUnreadCopyIDs: [unread.copyID])
    guard case .saved(let result) = outcome else {
      Issue.record("Expected to save only the ready photo")
      return
    }
    #expect(result.items.map(\.copyID) == [ready.copyID])
    #expect(try await picks(storage).first?.name?.value == unread.name)
    #expect(!FileManager.default.fileExists(atPath: files.original(unread.copyID).path))
  }

  @Test func twoWindowsConsumeTheSameRevisionOnlyOnce() async throws {
    let database = try openDatabase()
    let first = storage(database)
    let second = storage(database)
    let files = try files(database)
    let draft = plus([try photo(1, in: files)])
    let revision = try await checkpoint(first, draft)
    async let firstSave = try? first.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    async let secondSave = try? second.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    let results = await [firstSave, secondSave]
    #expect(results.compactMap { $0 }.count == 1)
    #expect(try await picks(first).count == 1)
    #expect(try manifests(database).groups().count == 1)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await second.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime + 1, offsetMinutes: 540)
    }
  }

  @Test(arguments: [
    "meals", "items", "photos", "item_photos", "memberships", "item_locations",
    "photo_sources", "local_photos", "outbox", "outbox_items", "pick_drafts",
    "local_photos.save_group", "outbox.save_group", "shops", "place_decisions", "item_edits",
    "item_edits.pair_op", "arrangements", "arranged_items", "sync_state.wait_since",
  ])
  func errorAtEveryWriteRollsBackTheWholeDraft(table: String) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let draft = try namedPage(database)
    let revision = try await checkpoint(storage, draft)
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let usage = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    let target = table.split(separator: ".", maxSplits: 1)
    let write =
      target.count == 2 && table != "item_edits.pair_op" ? "UPDATE OF \(target[1])" : "INSERT"
    let condition = table == "item_edits.pair_op" ? "WHEN NEW.pair_op IS NOT NULL" : ""
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TRIGGER fail_pick BEFORE \(write) ON \(target[0]) \(condition) BEGIN
            SELECT RAISE(ABORT, 'fixture');
          END;
          """)
    }
    await #expect(throws: DatabaseError.self) {
      try await storage.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540, usage: usage)
    }
    try await expectUnchanged(storage, database: database, draft: draft)
    try await storage.write { db, _ in try db.execute(sql: "DROP TRIGGER fail_pick") }
    _ = try await save(storage, revision: revision, usage: usage)
    try await storage.read { (db, _) throws -> Void in
      #expect(try String.fetchAll(db, sql: "SELECT name FROM usage_events") == ["pickSave"])
      #expect(try String.fetchOne(db, sql: "SELECT detail FROM usage_events") == nil)
    }
  }

  @Test func savedPhotosAreRememberedAsMadeOnThisPhone() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let revision = try await checkpoint(storage, plus([try photo(1, in: files)]))
    let result = try await save(storage, revision: revision)
    try await storage.access { store in
      for item in result.items {
        let proof = store.captureUploadProof(item.photoID.recordKey)
        #expect(FileManager.default.fileExists(atPath: proof.path))
      }
    }
  }

  @Test(arguments: ["ABORT", "ROLLBACK"])
  func usageFailureDoesNotBlockTheSave(action: String) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let revision = try await checkpoint(storage, namedPage(database))
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TRIGGER fail_usage BEFORE INSERT ON usage_events BEGIN
            SELECT RAISE(\(action), 'fixture');
          END;
          """)
    }
    let saved = try await save(
      storage, revision: revision,
      usage: .init(recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil))
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM items") == 2)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM usage_events") == 0)
    }
    #expect(
      try pageWires(database, saved).map(\.kind) == ["pick", "pick", "place", "arrange", "edit"])
  }

  @Test func fileFailureAndFailureAfterPublishingKeepTheDraft() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let draft = try namedPage(database)
    let revision = try await checkpoint(storage, draft)
    let directory = try manifests(database).directory
    try DurableRecordFiles.directory(directory.deletingLastPathComponent())
    try Data().write(to: directory)
    await #expect(throws: (any Error).self) {
      try await storage.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    }
    try DurableRecordFiles.remove(directory)
    try await expectUnchanged(storage, database: database, draft: draft)
    let store = try database.records(ticket: ticket, build: Self.build)
    #expect(throws: POSIXError(.ENOSPC)) {
      try store.completePickDraft(expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
      { point in
        if point == .afterSaveFile { throw POSIXError(.ENOSPC) }
      }
    }
    try await expectUnchanged(storage, database: database, draft: draft)
    _ = try await save(storage, revision: revision)
  }

  @Test func launchRebuildsMissingAndStaleFilesAndDropsConfirmedSave() async throws {
    let database = try openDatabase()
    let first = storage(database)
    let files = try files(database)
    let revision = try await checkpoint(first, plus([try photo(1, in: files)]))
    let completed = try await save(first, revision: revision)
    let fileset = try manifests(database)
    let group = completed.saveGroup.recordKey
    let original = try fileset.read(group)
    try DurableRecordFiles.remove(fileset.file(group))
    _ = try await storage(database).recoverOnLaunch()
    #expect(try fileset.read(group) == original)

    try await first.write { db, _ in try db.execute(sql: "DELETE FROM outbox") }
    _ = try await storage(database).recoverOnLaunch()
    #expect(try fileset.read(group).operations.isEmpty)
    #expect(try fileset.read(group).photos == original.photos)

    try await first.write { db, owner in
      try db.execute(
        sql: "UPDATE sync_state SET epoch = 'fixture', initial_done = 1 WHERE account_id = ?",
        arguments: [owner])
      try db.execute(sql: "UPDATE local_photos SET needs_upload = 0, confirmed_epoch = 'fixture'")
    }
    _ = try await storage(database).recoverOnLaunch()
    #expect(try fileset.groups().isEmpty)
    #expect(FileManager.default.fileExists(atPath: files.original(completed.items[0].copyID).path))
  }

  @Test func cleanupHonorsRecoveryFilesAndFailsClosedForUnreadableFiles() async throws {
    let database = try openDatabase()
    let first = storage(database)
    let files = try files(database)
    let kept = try photo(1, in: files)
    let revision = try await checkpoint(first, plus([kept]))
    let completed = try await save(first, revision: revision)
    let orphan = try photo(2, in: files)
    try await first.write { db, _ in
      try db.execute(sql: "DELETE FROM outbox")
      try db.execute(sql: "DELETE FROM local_photos")
      try db.execute(sql: "UPDATE install SET install_id = ?", arguments: [UUID().recordKey])
    }
    let second = storage(database)
    try await second.pruneUnreferencedPickedPhotos()
    _ = try await second.recoverOnLaunch()
    #expect(FileManager.default.fileExists(atPath: files.original(kept.copyID).path))
    #expect(!FileManager.default.fileExists(atPath: files.original(orphan.copyID).path))

    let uncertain = try photo(3, in: files)
    let file = try manifests(database).file(completed.saveGroup.recordKey)
    try Data([0]).write(to: file)
    _ = try await storage(database).recoverOnLaunch()
    #expect(FileManager.default.fileExists(atPath: files.original(uncertain.copyID).path))
    #expect(FileManager.default.fileExists(atPath: files.original(kept.copyID).path))
    #expect(try Data(contentsOf: file) == Data([0]))
  }

  @Test func rewritingTheSaveFileOmitsOriginalsAlreadyMarkedForCleanup() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let revision = try await checkpoint(
      storage, plus([try photo(1, in: files), try photo(2, in: files)]))
    let saved = try await save(storage, revision: revision)
    let group = saved.saveGroup.recordKey
    let removed = saved.items[0]
    let surviving = saved.items[1]
    let store = try database.records(ticket: ticket, build: Self.build)
    try store.write { db, owner in
      try db.execute(
        sql: "DELETE FROM item_photos WHERE account_id = ? AND item_id = ?",
        arguments: [owner, removed.itemID.recordKey])
      _ = try store.retireLocalPhoto(db, key: removed.photoID.recordKey)
      try store.dropItemWork(db, item: removed.itemID.recordKey, inFlight: false, atMs: fixtureTime)
      try store.writeSaveFile(db, saveGroup: group)
    }
    let value = try manifests(database).read(group)
    #expect(value.photos.map(\.photoID) == [surviving.photoID])
    #expect(value.operations.count == 1)
  }

  #if os(macOS)
    @Test(arguments: [PickSavePoint.afterSaveFile, .afterCommit])
    func processDeathLeavesTheDraftOrCompleteSave(point: PickSavePoint) async throws {
      let database = try openDatabase()
      let root = try #require(database.recordsFolder)
      let folder = root.deletingLastPathComponent()
      let files = try files(database)
      let draft = plus([try photo(1, in: files), try photo(2, in: files)])
      let revision = try await checkpoint(storage(database), draft)
      try database.queue.close()
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [folder = folder as URL, revision = revision as Int64, point] in
        let db = try Self.reopen(folder)
        let store = try db.records(ticket: ticket, build: Self.build)
        _ = try store.completePickDraft(
          expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540
        ) { reached in
          if reached == point {
            kill(getpid(), SIGKILL)
            while true { pause() }
          }
        }
      }
      let reopened = try Self.reopen(folder)
      let recovered = storage(reopened)
      _ = try await recovered.recoverOnLaunch()
      if point == .afterCommit {
        #expect(try await recovered.openPickDraft().draft == nil)
        #expect(try await picks(recovered).count == 2)
        #expect(try manifests(reopened).groups().count == 1)
      } else {
        try await expectUnchanged(recovered, database: reopened, draft: draft)
      }
      for photo in draft.photos {
        #expect(FileManager.default.fileExists(atPath: files.original(photo.copyID).path))
      }
    }

    private static func reopen(_ folder: URL) throws -> SQLiteAccountDatabase {
      guard case .ready(let account) = try SQLiteAccountFiles(folder: folder).openExisting() else {
        throw RecordStoreError.unavailable
      }
      return try #require(account as? SQLiteAccountDatabase)
    }
  #endif

  private func storage(_ database: SQLiteAccountDatabase) -> RecordStorage {
    database.recordStorage(ticket: ticket, build: Self.build)
  }

  private func localCapture(_ storage: RecordStorage, atMs: Int64 = fixtureTime) async throws
    -> CaptureContext
  {
    let install = try #require(try await storage.recordInstallID())
    return try .init(
      itemID: rid(atMs), photoID: rid(atMs), atMs: atMs, offsetMinutes: 540, timeZone: nil,
      position: nil, appVersion: "1", build: 1178, installID: install)
  }

  private func files(_ database: SQLiteAccountDatabase) throws -> PickedPhotoFiles {
    try .init(root: #require(database.recordsFolder), owner: owner)
  }

  private func manifests(_ database: SQLiteAccountDatabase) throws -> RecordSaveFiles {
    try .init(root: #require(database.recordsFolder), owner: owner.recordKey)
  }

  private func photo(
    _ number: Int, atMs: Int64? = nil, offset: Int = 540, in files: PickedPhotoFiles,
    withPosition: Bool = false, latitude: Double = 1, region: SaveRecordBodyLocationRegion? = nil
  ) throws -> RecordPickedPhoto {
    let copy = UUID()
    let bytes = Self.bytes + Data(String(number).utf8)
    let digest = OriginalPhoto.digest(bytes)
    try DurableRecordFiles.directory(files.directory)
    try bytes.write(to: files.original(copy))
    let wall = atMs.map {
      String(recordDate($0 + Int64(offset) * 60_000).ISO8601Format().dropLast())
    }
    let position: CapturePosition? =
      withPosition
      ? .init(
        point: .init(lat: latitude, lon: 2, accuracyM: nil), measuredAtMs: nil, source: .photo,
        reduced: false)
      : nil
    return .init(
      copyID: copy, libraryID: "fixture-\(number)", selectionNumber: number,
      selectedTimeZone: "GMT",
      state: .ready(
        .init(
          original: .init(
            sha256: digest, byteCount: bytes.count, mediaType: "image/jpeg", pixelWidth: 8,
            pixelHeight: 6, orientation: 1),
          originalSHA256: digest, originalType: "image/jpeg", atMs: atMs,
          offsetMinutes: atMs == nil ? nil : offset, wallTime: wall, position: position,
          region: region)))
  }

  private func namedPage(_ database: SQLiteAccountDatabase, editedName: String? = "Renamed dish")
    throws -> RecordPickDraftPayload
  {
    let files = try files(database)
    var first = try photo(1, atMs: fixtureTime, in: files)
    first.name = " First dish "
    var second = try photo(2, atMs: fixtureTime, in: files, withPosition: true)
    second.name = "Second dish"
    var draft = plus([first, second])
    draft.meals[0].selectedPlace = .newShop(id: try rid(), name: "Fixture shop")
    draft.groups = [
      .init(
        copyIDs: [first.copyID, second.copyID], nameSourceCopyID: second.copyID,
        selectedName: second.name, editedName: editedName)
    ]
    return draft
  }

  private struct PageWire {
    let kind: String
    let body: SyncRecordBody
  }

  private func pageWires(_ database: SQLiteAccountDatabase, _ result: RecordPickCompletion)
    throws -> [PageWire]
  {
    let group = result.saveGroup.recordKey
    let manifest = try manifests(database).read(group)
    #expect(Set(manifest.photos.map(\.photoID)) == Set(result.items.map(\.photoID)))
    return try database.queue.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: "SELECT kind, op, body FROM outbox WHERE save_group = ? ORDER BY enqueued_at, rowid",
        arguments: [group])
      #expect(manifest.operations == rows.map { $0["body"] as Data })
      return try rows.map { row in
        PageWire(
          kind: row["kind"],
          body: try SyncRecordBody(
            kind: row["kind"], op: row["op"], body: row["body"], owner: owner.recordKey))
      }
    }
  }

  private func newMeal(_ photos: [RecordPickedPhoto]) -> RecordPickDraftPayload.Meal {
    .init(destination: .new(draftID: UUID()), assignments: photos.map { .init(copyID: $0.copyID) })
  }

  private func plus(
    _ photos: [RecordPickedPhoto], opened: Int64 = fixtureTime, offset: Int = 540
  ) -> RecordPickDraftPayload {
    .init(
      openedAt: opened, offsetMinutes: offset, entry: .plus, photos: photos,
      meals: [newMeal(photos)])
  }

  private func mealSnapshot(
    _ id: UUID, current: Bool, decision: PlaceRecordBodyDecision? = nil
  ) -> RecordWriteMealSnapshot {
    .init(
      mealID: id, startedAt: fixtureTime, startedOffsetMinutes: 540,
      lastAt: fixtureTime, lastOffsetMinutes: 540, wasCurrent: current,
      decision: decision, shop: nil)
  }

  private func checkpoint(
    _ storage: RecordStorage, _ draft: RecordPickDraftPayload, expected: Int64 = 0
  ) async throws -> Int64 {
    try await storage.updatePickDraft(draft, expectedRevision: expected, updatedAt: draft.openedAt)
  }

  private func save(
    _ storage: RecordStorage, revision: Int64, atMs: Int64 = fixtureTime, offset: Int = 540,
    usage: RecordEditUsageConsent? = nil
  ) async throws -> RecordPickCompletion {
    let result = try await storage.completePickDraft(
      expectedRevision: revision, atMs: atMs, offsetMinutes: offset, usage: usage)
    guard case .saved(let completion) = result else {
      Issue.record("Expected a saved draft, got \(result)")
      throw RecordStoreError.invalidSave
    }
    return completion
  }

  private func picks(_ storage: RecordStorage) async throws -> [PickRecordBody] {
    try await storage.read { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'pick' ORDER BY rowid",
        arguments: [owner]
      ).map { try APICodec.decoder().decode(PickRecordBody.self, from: $0) }
    }
  }

  private func expectUnchanged(
    _ storage: RecordStorage, database: SQLiteAccountDatabase, draft: RecordPickDraftPayload
  ) async throws {
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    try await storage.read { (db, _) throws -> Void in
      for table in [
        "meals", "items", "photos", "item_photos", "memberships", "item_locations",
        "photo_sources", "local_photos", "outbox", "outbox_items", "usage_events",
        "shops", "place_decisions", "item_edits", "arrangements", "arranged_items",
      ] {
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") == 0)
      }
    }
    #expect(try manifests(database).groups().isEmpty)
  }
}
