import Foundation
import GRDB
import HONOMEAPI
import HONOMELocation
import Testing

@testable import HONOMEStore

private let firstRegion = "First region"
private let otherRegion = "Other region"

@Suite(.serialized) struct RecordLatePlaceTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  /// Delivers an automatic region with a real measurement for the specified capture.
  private func locate(_ storage: RecordStorage, _ capture: CaptureContext, label: String)
    async throws
  {
    let now = recordDate(capture.atMs + 10)
    let fix = try #require(
      CaptureLocation(latitude: 1, longitude: 2, accuracy: 5, measuredAt: now))
    let region = Region(
      datasetYear: 2025, areaCode: label, level: .town, originalName: label, label: label,
      dictionaryVersion: "1")
    var window = FixWindow(capturedAt: recordDate(capture.atMs), recent: [])
    window.resume(at: recordDate(capture.atMs))
    window.offer(fix, receivedAt: now)
    window.beginResolving(at: now)
    _ = try await storage.checkpointLocation(itemID: capture.itemID, window: window)
    let result = try await storage.finishLocation(
      itemID: capture.itemID, status: .located(fix, region), atMs: capture.atMs + 11)
    #expect(result == .applied)
  }

  /// Reads the whole preview as the screen would before pressing Save.
  private func preview(
    _ storage: RecordStorage, capture: CaptureContext, newMeal: UUID
  ) async throws -> RecordSaveView {
    try #require(
      try await storage.recordSnapshot(
        req(capture.atMs, preview: .init(capture: capture, newMealID: newMeal))
      ).preview)
  }

  /// Keeps a pending location distinct from an unknown place in the list and review.
  @Test(arguments: [true, false])
  func dayListTracksPendingLocationUntilItFinishes(findsRegion: Bool) async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let now = recordDate(capture.atMs + 20)
    var days = try await storage.observeDays(now: { now }).makeAsyncIterator()
    let pending = try #require(try await days.next()?.days.first?.meals.first)
    #expect(try await storage.mealSnapshot(id: saved.mealID)?.place == .locating)
    #expect(pending.place == .locating)

    let expected: RecordDaysPlace
    if findsRegion {
      try await locate(storage, capture, label: firstRegion)
      expected = .region(firstRegion)
    } else {
      #expect(
        try await storage.finishLocation(
          itemID: capture.itemID, status: .unavailable, atMs: capture.atMs + 10) == .applied)
      expected = .unknown
    }
    #expect(try await days.next()?.days.first?.meals.first?.place == expected)
  }

  @Test(arguments: [false, true])
  func lateAutomaticRegionKeepsTheDrawnMeal(ownFixArrives: Bool) async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 20_000)
    let firstView = try await take(storage, first)
    _ = try await storage.protect(jpeg(), capture: second, intent: .init())
    let shown = try await preview(storage, capture: second, newMeal: rid())
    #expect(shown.action == .add && shown.mealID == firstView.mealID && shown.count == 2)
    #expect(shown.shownDecisionID == nil && shown.choice == .automatic && shown.place == nil)

    if ownFixArrives {
      try await locate(storage, second, label: otherRegion)
    }
    try await locate(storage, first, label: firstRegion)
    _ = try await storage.save(capture: second, shown: shown, atMs: second.atMs + 100)
    let body = try await saveBody(storage, second)
    #expect(body.membership.mealId == firstView.mealID.recordKey)
    #expect(body.membership.shownDecisionId == nil && body.pairedPlaceId == nil)
    if ownFixArrives {
      #expect(body.location.region?.label == otherRegion)
    }
    let meal = try #require(try await storage.recordSnapshot(req(second.atMs + 101)).meal)
    #expect(meal.items.count == 2)
    guard case .decided(let decision, _) = meal.place else {
      Issue.record("Expected the first item's automatic region")
      return
    }
    #expect(decision.origin == .auto && decision.region?.label == firstRegion)
    let decisionCount = try await storage.read { db, _ in
      try Int.fetchOne(db, sql: "SELECT count(*) FROM place_decisions")
    }
    #expect(decisionCount == 1)
  }

  @Test func lateAutomaticRegionDoesNotDiscardTheDrawnHandChoice() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 20_000)
    let firstView = try await take(storage, first)
    _ = try await storage.protect(jpeg(), capture: second, intent: .init(selectedPlace: .home))
    let shown = try await preview(storage, capture: second, newMeal: rid())
    #expect(shown.action == .add && shown.place == .home && shown.shownDecisionID == nil)
    try await locate(storage, first, label: firstRegion)
    _ = try await storage.save(capture: second, shown: shown, atMs: second.atMs + 100)
    let body = try await saveBody(storage, second)
    #expect(body.membership.mealId == firstView.mealID.recordKey && body.pairedPlaceId != nil)
    let meal = try #require(try await storage.recordSnapshot(req(second.atMs + 101)).meal)
    #expect(meal.place.selection == .home)
  }

  @Test func interveningHandChoiceStillRejectsTheDrawnSave() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 20_000)
    _ = try await take(storage, first)
    _ = try await storage.protect(jpeg(), capture: second, intent: .init())
    let newMeal = try rid()
    let shown = try await preview(storage, capture: second, newMeal: newMeal)
    #expect(shown.action == .add && shown.shownDecisionID == nil)
    let meal = try #require(try await storage.recordSnapshot(req(second.atMs)).meal)
    _ = try await storage.changeMealPlace(shown: meal, place: .home, atMs: second.atMs + 15)
    await #expect(throws: RecordStoreError.staleRevision) {
      try await storage.save(capture: second, shown: shown, atMs: second.atMs + 100)
    }
    let current = try #require(try await storage.recordSnapshot(req(second.atMs + 101)).meal)
    #expect(current.items.count == 1 && current.place.selection == .home)
    let redrawn = try await preview(storage, capture: second, newMeal: newMeal)
    #expect(redrawn.itemID == second.itemID && redrawn.place == .home)
  }

  @Test func explicitNewMealSurvivesSelectingOtherPlaces() async throws {
    let storage = try openStorage()
    let firstView = try await take(storage, cap(), .init(selectedPlace: .home))
    let capture = try cap(fixtureTime + 1000)
    let newMeal = try rid()
    let draft = try await storage.protect(jpeg(), capture: capture, intent: .init())
    var switched = try await storage.switchPreviewMeal(
      itemID: capture.itemID, revision: draft.revision, mode: .new)
    let places: [RecordPlace] = [.newShop(id: try rid(), name: "Shop"), .home, .noPlace]
    for place in places {
      switched = try await storage.selectPreviewPlace(
        itemID: capture.itemID, revision: switched.revision, place: place)
      #expect(try switched.previewIntent().mode == .new)
      let shown = try await preview(storage, capture: capture, newMeal: newMeal)
      #expect(shown.action == .new && shown.basis == .switchNew)
      #expect(shown.mealID == newMeal && shown.place == place)
    }
    let shown = try await preview(storage, capture: capture, newMeal: newMeal)
    _ = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs + 100)
    let saved = try await saveBody(storage, capture)
    #expect(saved.membership.mealId == newMeal.recordKey)
    #expect(saved.membership.mealId != firstView.mealID.recordKey)
  }

  /// A new meal is somewhere the person has yet to say: the meal before keeps its place to itself.
  @Test func switchingToANewMealStartsItsPlaceAgain() async throws {
    let storage = try openStorage()
    let shop = RecordPlace.newShop(id: try rid(), name: "Shop")
    _ = try await take(storage, cap(), .init(selectedPlace: shop))
    let capture = try cap(fixtureTime + 1000)
    let name = "here"
    let here = Region(
      datasetYear: 2025, areaCode: name, level: .town, originalName: name, label: name,
      dictionaryVersion: "1")
    var intent = RecordPreviewIntent()
    var camera = try await cameraView(storage, capture: capture, intent: intent, region: here)
    #expect(camera.action == .add && camera.choice == .kept)
    let kept = try #require(camera.place)
    intent = intent.switchingMeal(to: .new, joiningPlace: kept)
    camera = try await cameraView(storage, capture: capture, intent: intent, region: here)
    #expect(camera.action == .new && camera.choice == .automatic)
    guard case .region(let region) = camera.place else {
      Issue.record("The new meal took \(String(describing: camera.place))")
      return
    }
    #expect(region.label == name)
    camera = try await cameraView(storage, capture: capture, intent: intent, region: nil)
    #expect(camera.action == .new && camera.place == nil)

    let newMeal = try rid()
    let draft = try await storage.protect(jpeg(), capture: capture, intent: .init())
    var switched = try await storage.switchPreviewMeal(
      itemID: capture.itemID, revision: draft.revision, mode: .new)
    var shown = try await preview(storage, capture: capture, newMeal: newMeal)
    #expect(shown.action == .new && shown.place == nil)
    switched = try await storage.switchPreviewMeal(
      itemID: capture.itemID, revision: switched.revision, mode: .join)
    shown = try await preview(storage, capture: capture, newMeal: newMeal)
    #expect(shown.action == .add && shown.place == kept)
    switched = try await storage.switchPreviewMeal(
      itemID: capture.itemID, revision: switched.revision, mode: .new)
    // Another meal at the same shop is still possible, by choosing the shop for it.
    _ = try await storage.selectPreviewPlace(
      itemID: capture.itemID, revision: switched.revision, place: kept)
    shown = try await preview(storage, capture: capture, newMeal: newMeal)
    #expect(shown.action == .new && shown.place == kept && shown.choice == .selected)
  }

  /// Only the place chosen for this photo goes with it into the new meal.
  @Test func switchingToANewMealKeepsOnlyThePlaceChosenForThePhoto() {
    let shop = RecordPlace.shop(UUID())
    let same = RecordPreviewIntent(selectedPlace: .home)
    #expect(same.switchingMeal(to: .new, joiningPlace: .home).selectedPlace == nil)
    let other = RecordPreviewIntent(selectedPlace: shop)
    #expect(other.switchingMeal(to: .new, joiningPlace: nil).selectedPlace == shop)
    #expect(other.switchingMeal(to: .new, joiningPlace: .home).selectedPlace == shop)
    let chosenAfter = RecordPreviewIntent(mode: .new, selectedPlace: .home)
    #expect(chosenAfter.switchingMeal(to: .new, joiningPlace: .home).selectedPlace == .home)
    // Back to the meal, its own place is the one: a shop chosen for the new meal stays behind.
    let left = RecordPreviewIntent(mode: .new, selectedPlace: shop)
    #expect(left.switchingMeal(to: .join, joiningPlace: nil).selectedPlace == nil)
    // Pressing the meal already shown leaves the choice made for all of it.
    #expect(other.switchingMeal(to: .join, joiningPlace: nil).selectedPlace == shop)
  }

  /// Reads what the camera shows before the shutter.
  private func cameraView(
    _ storage: RecordStorage, capture: CaptureContext, intent: RecordPreviewIntent, region: Region?
  ) async throws -> RecordSaveView {
    try #require(
      try await storage.recordSnapshot(
        req(
          capture.atMs,
          preview: .init(
            capture: capture, newMealID: rid(), cameraIntent: intent, finderRegion: region,
            finderLocating: region == nil))
      ).preview)
  }

  /// Reads the optional coordinates and accuracy retained in the shop copy.
  private func shopPoint(_ storage: RecordStorage, shop: UUID) async throws -> [Double?] {
    try await storage.read { db, _ in
      let row = try #require(
        try Row.fetchOne(
          db, sql: "SELECT lat, lon, accuracy_m FROM shops WHERE shop_id = ?",
          arguments: [shop.recordKey]))
      return [row["lat"], row["lon"], row["accuracy_m"]]
    }
  }

  @Test func receivedShopPositionFillsOnlyTheEmptyLocalCopy() async throws {
    let source = try openStorage()
    let target = try openStorage()
    let position = CapturePosition(
      point: .init(lat: 1, lon: 2, accuracyM: 5), measuredAtMs: fixtureTime,
      source: .photo, reduced: false)
    let first = try cap(position: position)
    let shop = try rid()
    let sourceMeal = try await take(
      source, first, .init(selectedPlace: .newShop(id: shop, name: "Shop")))
    _ = try await take(target, first, .init(selectedPlace: .newShop(id: shop, name: "Shop")))
    try await target.write { db, _ in try db.execute(sql: "DELETE FROM outbox") }
    _ = try await target.removeItem(first.itemID, request: req(fixtureTime + 10))
    #expect(try await shopPoint(target, shop: shop) == [nil, nil, nil])

    let second = try cap(fixtureTime + 1000)
    _ = try await take(source, second)
    _ = try await take(target, second)
    let body = try await saveBody(source, second)
    let incoming = try #require(body.shownShop)
    #expect(incoming.position?.lat == 1 && incoming.position?.lon == 2)
    try await target.adoptCompetingSave(body, atMs: second.atMs + 100)
    #expect(try await shopPoint(target, shop: shop) == [1, 2, 5])
    let snapshot = try await target.recordSnapshot(req(second.atMs + 101, sheet: sourceMeal.mealID))
    #expect(snapshot.sheet?.place.selection == .shop(shop))

    let third = try cap(fixtureTime + 2000)
    _ = try await take(source, third)
    _ = try await take(target, third)
    let next = try await saveBody(source, third)
    let empty = SaveRecordBodyShownShop(
      shopId: incoming.shopId, name: incoming.name, createdAt: incoming.createdAt,
      createdOp: incoming.createdOp, saveId: incoming.saveId, position: nil)
    try await target.adoptCompetingSave(
      .init(
        owner: next.owner, op: next.op, changedAt: next.changedAt, saveId: next.saveId,
        item: next.item, photo: next.photo, link: next.link, membership: next.membership,
        location: next.location, pairedPlaceId: next.pairedPlaceId,
        shownDecision: next.shownDecision, shownShop: empty),
      atMs: third.atMs + 100)
    #expect(try await shopPoint(target, shop: shop) == [1, 2, 5])
  }
}
