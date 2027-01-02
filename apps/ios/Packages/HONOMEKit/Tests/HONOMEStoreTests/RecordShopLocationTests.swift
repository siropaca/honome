import Foundation
import GRDB
import HONOMEAPI
import HONOMELocation
import Testing

@testable import HONOMEStore

struct RecordShopLocationTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private let shopName = "Fixture shop"  // check-literals: allow test input
  private let homeLabel = "Fixture home area"  // check-literals: allow test input
  private let shopLabel = "Fixture shop area"  // check-literals: allow test input
  private let home = CapturePosition(
    point: .init(lat: 1, lon: 2, accuracyM: 5), measuredAtMs: nil, source: .photo, reduced: false)
  private let shop = CapturePosition(
    point: .init(lat: 3, lon: 4, accuracyM: 5), measuredAtMs: nil, source: .photo, reduced: false)

  @Test func homePositionStaysOutOfShopAfterSplitMergeAndRemoval() async throws {
    let storage = try openStorage()
    let meal = try rid()
    let shopID = try rid()
    let written = try await insertWritten(storage, meal: meal, atMs: fixtureTime, shopID: shopID)
    try await expectNoShopLocation(storage, meal: meal, shopID: shopID)

    let camera = try cap(fixtureTime + 1_000)
    let saved = try await take(storage, camera, .init(mode: .join))
    #expect(saved.mealID == meal)
    #expect(saved.choice == .kept)
    try await locate(storage, camera, at: home, label: homeLabel)
    try await expectNoShopLocation(storage, meal: meal, shopID: shopID)

    let split = try await arrange(
      storage, meal: meal, action: .split(selected: [written]), atMs: fixtureTime + 2_000)
    try await expectNoShopLocation(storage, meal: meal, shopID: shopID)
    try await expectNoShopLocation(storage, meal: split.mealID, shopID: shopID)
    let other = try #require(try await storage.mealSnapshot(id: split.mealID))
    let merge = try await arrange(
      storage, meal: meal, action: .merge(with: .init(other), selectedPlace: nil),
      atMs: fixtureTime + 3_000)
    try await expectNoShopLocation(storage, meal: merge.mealID, shopID: shopID)
    _ = try await storage.removeItem(written, request: req(fixtureTime + 4_000))
    try await expectNoShopLocation(storage, meal: merge.mealID, shopID: shopID)
  }

  @Test(arguments: [false, true])
  func groupedSecondPhotoSuppliesTheShopPosition(registrationOnly: Bool) async throws {
    let storage = try openStorage()
    let shopID = try rid()
    let first = try cap()
    let meal = try await take(storage, first).mealID
    let second = try cap(fixtureTime + 1_000)
    _ = try await take(
      storage, second, .init(mode: .join, selectedPlace: .newShop(id: shopID, name: shopName)))
    let grouped = try await arrange(
      storage, meal: meal,
      action: .pair(selected: [first.itemID, second.itemID], selectedName: nil),
      atMs: fixtureTime + 2_000)
    #expect(grouped.itemID == first.itemID)
    if registrationOnly {
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE place_decisions SET save_id = NULL WHERE account_id = ? AND shop_id = ?",
          arguments: [owner, shopID.recordKey])
      }
    } else {
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE shops SET save_id = NULL WHERE account_id = ? AND shop_id = ?",
          arguments: [owner, shopID.recordKey])
      }
    }

    let pending = try await storage.previousShopCatalog(search: .camera(shop))
    #expect(pending.offers(query: "").shops.isEmpty)
    try await locate(storage, second, at: shop, label: shopLabel)
    let catalog = try await storage.previousShopCatalog(search: .camera(shop))
    #expect(catalog.offers(query: "").shops.map(\.shopId) == [shopID.recordKey])
    #expect(catalog.projections.first?.lastPosition == shop.point)
    let detail = try #require(try await storage.mealSnapshot(id: meal))
    #expect(detail.items.first?.photos.count == 2)
    #expect(detail.shopCaptureRegion == shopLabel)

    let later = try cap(fixtureTime + 3_000)
    let laterPosition = CapturePosition(
      point: .init(lat: 5, lon: 6, accuracyM: 5), measuredAtMs: nil, source: .photo, reduced: false)
    let laterLabel = "Fixture later area"  // check-literals: allow test input
    _ = try await take(storage, later, .init(mode: .new, selectedPlace: .shop(shopID)))
    try await locate(storage, later, at: laterPosition, label: laterLabel)
    let updated = try await storage.previousShopCatalog(search: .camera(laterPosition))
    #expect(updated.projections.first?.lastPosition == laterPosition.point)
    #expect(try await storage.mealSnapshot(id: meal)?.shopCaptureRegion == laterLabel)
  }

  @Test func choosingAnExistingShopAfterCaptureDoesNotSupplyAPosition() async throws {
    let storage = try openStorage()
    let shopID = try rid()
    _ = try await take(
      storage, cap(), .init(selectedPlace: .newShop(id: shopID, name: shopName)))
    let other = try cap(fixtureTime + 1_000)
    let meal = try await take(storage, other, .init(mode: .new)).mealID
    try await locate(storage, other, at: home, label: homeLabel)
    let shown = try #require(
      try await storage.recordSnapshot(req(fixtureTime + 2_000, sheet: meal)).sheet)
    _ = try await storage.changeMealPlace(
      shown: shown, place: .shop(shopID), atMs: fixtureTime + 2_000)
    try await expectNoShopLocation(storage, meal: meal, shopID: shopID)
  }

  @Test(arguments: [false, true])
  func changingToANewShopUsesOnlyEligiblePhotos(hasEligiblePhoto: Bool) async throws {
    let storage = try openStorage()
    let meal = try rid()
    let previousShopID = try rid()
    let written = try await insertWritten(
      storage, meal: meal, atMs: fixtureTime, shopID: hasEligiblePhoto ? nil : previousShopID)
    if hasEligiblePhoto {
      let eligible = try cap(fixtureTime + 1_000, position: shop)
      let saved = try await take(
        storage, eligible, .init(mode: .join, selectedPlace: .home, shownJoinMealID: meal))
      #expect(saved.mealID == meal)
      #expect(saved.choice != .kept)
      _ = try await arrange(
        storage, meal: meal,
        action: .pair(selected: [written, eligible.itemID], selectedName: nil),
        atMs: fixtureTime + 2_000)
    }
    let kept = try cap(fixtureTime + 3_000, position: home)
    let saved = try await take(storage, kept, .init(mode: .join))
    #expect(saved.choice == .kept)
    _ = try await insertWritten(storage, meal: meal, atMs: fixtureTime + 4_000)
    let shown = try #require(
      try await storage.recordSnapshot(req(fixtureTime + 5_000, sheet: meal)).sheet)
    let shopID = try rid()
    _ = try await storage.changeMealPlace(
      shown: shown, place: .newShop(id: shopID, name: shopName), atMs: fixtureTime + 5_000)
    let detail = try #require(try await storage.mealSnapshot(id: meal))
    guard case .decided(_, let registration?) = detail.place else {
      Issue.record("Expected a shop registration")
      return
    }
    #expect(registration.position?.lat == (hasEligiblePhoto ? shop.point.lat : nil))
  }

  /// Seeds values that must stay out of shop locations, independently of the written save flow.
  private func insertWritten(
    _ storage: RecordStorage, meal: UUID, atMs: Int64, shopID: UUID? = nil
  ) async throws -> UUID {
    let item = try rid(atMs)
    let save = try rid(atMs)
    let decision = try rid(atMs)
    try await storage.write { [home, homeLabel, shopName] db, owner in
      try db.execute(
        sql: """
          INSERT OR IGNORE INTO meals VALUES (:owner, :meal);
          INSERT INTO items VALUES (:owner, :item, :save, :at, 540, NULL, 'opened', NULL,
            :at, 'written', 'ios', '1', 478, :install);
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis,
              rule, day_key, shown_decision_id, choice, decided_at)
          VALUES (:owner, :item, :save, :meal, :save, 'add', 'automatic',
            2, NULL, NULL, 'automatic', :at);
          INSERT INTO item_edits (account_id, item_id, op, field, value, changed_at)
            VALUES (:owner, :item, :save, 'name', 'Fixture dish', :at);
          INSERT INTO item_locations (account_id, item_id, op, save_id, state, lat, lon, accuracy_m,
            measured_at, source, reduced, dataset_year, area_code, level, original_name, label,
            dictionary_version, resolved_at)
          VALUES (:owner, :item, :save, :save, 'located', :lat, :lon, 5, :at, 'device', 0, 2025,
            '1', 'town', :label, :label, '1', :at);
          """,
        arguments: [
          "owner": owner, "meal": meal.recordKey, "item": item.recordKey, "save": save.recordKey,
          "at": atMs, "install": install.recordKey, "lat": home.point.lat, "lon": home.point.lon,
          "label": homeLabel,
        ])
      if let shopID {
        try db.execute(
          sql: """
            INSERT INTO shops (account_id, shop_id, name, created_at, created_op, save_id)
              VALUES (:owner, :shop, :name, :at, :decision, :save);
            INSERT INTO place_decisions (
              account_id, decision_id, meal_id, save_id, kind, shop_id, origin, surface,
              selected_at, depth, local_order)
              VALUES (:owner, :decision, :meal, :save, 'shop', :shop, 'user', 'preview', :at, 1, 1);
            """,
          arguments: [
            "owner": owner, "shop": shopID.recordKey, "name": shopName, "at": atMs,
            "decision": decision.recordKey, "save": save.recordKey, "meal": meal.recordKey,
          ])
      }
    }
    return item
  }

  private func locate(
    _ storage: RecordStorage, _ capture: CaptureContext, at position: CapturePosition, label: String
  ) async throws {
    let now = recordDate(capture.atMs + 10)
    let fix = try #require(
      CaptureLocation(
        latitude: position.point.lat, longitude: position.point.lon, accuracy: 5, measuredAt: now))
    let region = Region(
      datasetYear: 2025, areaCode: "1", level: .town, originalName: label, label: label,
      dictionaryVersion: "1")
    var window = FixWindow(capturedAt: recordDate(capture.atMs), recent: [])
    window.resume(at: recordDate(capture.atMs))
    window.offer(fix, receivedAt: now)
    window.beginResolving(at: now)
    _ = try await storage.checkpointLocation(itemID: capture.itemID, window: window)
    #expect(
      try await storage.finishLocation(
        itemID: capture.itemID, status: .located(fix, region), atMs: capture.atMs + 11) == .applied)
  }

  private func expectNoShopLocation(_ storage: RecordStorage, meal: UUID, shopID: UUID)
    async throws
  {
    let catalog = try await storage.previousShopCatalog(search: .camera(home))
    #expect(catalog.offers(query: "").shops.isEmpty)
    #expect(catalog.offers(query: shopName).exactMatch == shopID)
    #expect(catalog.projections.first?.lastPosition == nil)
    let detail = try #require(try await storage.mealSnapshot(id: meal))
    #expect(detail.shopCaptureRegion == nil)
  }

  private func arrange(
    _ storage: RecordStorage, meal: UUID, action: RecordArrangementAction, atMs: Int64
  ) async throws -> RecordArrangementSaved {
    let shown = try #require(try await storage.mealSnapshot(id: meal))
    let result = try await storage.commitArrangement(from: .init(shown), action: action, atMs: atMs)
    guard case .saved(let saved) = result else {
      Issue.record("Expected a saved arrangement, received \(result)")
      throw RecordStoreError.invalidSave
    }
    return saved
  }
}
