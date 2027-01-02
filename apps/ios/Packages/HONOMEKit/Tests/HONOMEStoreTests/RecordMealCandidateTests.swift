import Foundation
import GRDB
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite(.serialized) struct RecordMealCandidateTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func aCameraSaveFollowsAPageMergeUntilTheDishesAreSplit() async throws {
    let storage = try openStorage()
    let retained = try cap(position: position(longitude: 0))
    let meal = try await take(storage, retained).mealID
    let first = try cap(fixtureTime + 1_000, position: position(longitude: 0))
    _ = try await take(storage, first)
    let picked = try cap(fixtureTime + 2_000, position: position(longitude: 0.01))
    try await seedPicked(storage, picked, in: meal, basis: "merged")

    let camera = try cap(fixtureTime + 3_000, position: picked.position)
    let saved = try await take(storage, camera)
    #expect(saved.mealID == meal)
    #expect(saved.count == 4)

    let split = try await arrange(
      storage, meal, .split(selected: [first.itemID, picked.itemID, camera.itemID]))
    let photos = [photo(at: fixtureTime + 4_000, position: picked.position?.point)]
    let candidates = try await storage.pickedMealCandidates(for: photos)
    #expect(candidates.mergedMealIDs.isEmpty)
    #expect(candidates.items.first { $0.id == picked.itemID.recordKey }?.mealId == split.recordKey)
    let nextCamera = try cap(fixtureTime + 4_000, position: picked.position)
    let nextSave = try await take(storage, nextCamera)
    #expect(nextSave.action == .new)
  }

  @Test func movingAPageMergedDishOutAndBackClearsItsMergedStatus() async throws {
    let storage = try openStorage()
    let meal = try await take(storage, cap(position: position(longitude: 0))).mealID
    let other = try await take(
      storage, cap(fixtureTime + 1_000), .init(mode: .new)
    ).mealID
    let picked = try cap(fixtureTime + 2_000, position: position(longitude: 0.01))
    try await seedPicked(storage, picked, in: meal, basis: "merged")
    let photos = [photo(at: fixtureTime + 3_000, position: picked.position?.point)]
    #expect(try await storage.pickedMealCandidates(for: photos).mergedMealIDs == [meal.recordKey])

    let otherMeal = try #require(try await storage.mealSnapshot(id: other))
    _ = try await arrange(storage, meal, .move(selected: [picked.itemID], to: .init(otherMeal)))
    #expect(try await storage.pickedMealCandidates(for: photos).mergedMealIDs.isEmpty)
    let original = try #require(try await storage.mealSnapshot(id: meal))
    _ = try await arrange(storage, other, .move(selected: [picked.itemID], to: .init(original)))
    #expect(try await storage.pickedMealCandidates(for: photos).mergedMealIDs.isEmpty)
  }

  @Test func aChosenLocationDoesNotExtendAManuallyMergedMeal() async throws {
    let storage = try openStorage()
    let far = position(longitude: 0)
    let near = position(longitude: 0.01)
    let meal = try await take(storage, cap(position: far)).mealID
    let merged = try cap(fixtureTime + 1_000, position: far)
    try await seedPicked(storage, merged, in: meal, basis: "merged")
    let chosen = try cap(fixtureTime + 2_000, position: near)
    try await seedPicked(storage, chosen, in: meal, basis: "chosen")
    let photos = [photo(at: fixtureTime + 3_000, position: near.point)]
    let candidates = try await storage.pickedMealCandidates(for: photos)
    #expect(candidates.mergedMealIDs == [meal.recordKey])
    let chosenItem = try #require(candidates.items.first { $0.id == chosen.itemID.recordKey })
    #expect(chosenItem.capture.position == near.point)
    #expect(chosenItem.countsAsLatest)
    #expect(chosenItem.savedAtMs == chosen.atMs)
    #expect(chosenItem.originalSha256 == String(repeating: "a", count: 64))
    let assignments = assignPickedPhotos(
      items: candidates.items, photos: photos,
      fixed: .init(mergedMealIDs: candidates.mergedMealIDs))
    #expect(assignments.first?.reason == .new)
    let camera = try cap(fixtureTime + 3_000, position: near)
    #expect(try await take(storage, camera).action == .new)
  }

  @Test func distantSelectedDaysUseIndexRangesAndLoadTheCompleteMeals() async throws {
    let storage = try openStorage()
    let day: Int64 = 86_400_000
    let first = try cap(fixtureTime)
    let earlier = try cap(first.atMs - 5 * day)
    let second = try cap(first.atMs + 80 * day)
    let olderNeighbor = try cap(first.atMs - day)
    let laterNeighbor = try cap(second.atMs + day)
    let firstMeal = try await take(storage, first).mealID
    let secondMeal = try await take(storage, second).mealID
    let beforeMeal = try await take(storage, olderNeighbor).mealID
    let afterMeal = try await take(storage, laterNeighbor).mealID
    let historyMeal = try rid()
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO meals VALUES (:owner, :history);
          WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i + 1 FROM n WHERE i < 30000)
          INSERT INTO items
            SELECT :owner, 'item-' || i, 'save-' || i, :middle + i, 0, NULL, 'opened',
              NULL, :middle + i, 'written', 'ios', '1', 478, :install FROM n;
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis, rule, choice, decided_at)
            SELECT account_id, item_id, save_id, :history, save_id, 'add', 'automatic', 4, 'automatic', at
            FROM items WHERE account_id = :owner AND at BETWEEN :middle AND :middle + 30000
          """,
        arguments: [
          "owner": owner, "history": historyMeal.recordKey, "middle": first.atMs + 30 * day,
          "install": install.recordKey,
        ])
    }
    try await seedPicked(storage, earlier, in: firstMeal, basis: "chosen", countsAsLatest: false)
    let photos = [photo(at: second.atMs), photo(at: first.atMs)]
    let candidates = try await storage.pickedMealCandidates(for: photos)
    #expect(
      Set(candidates.items.map(\.mealId))
        == Set(
          [firstMeal, secondMeal, beforeMeal, afterMeal].map(\.recordKey)))
    #expect(candidates.items.count == 5)
    #expect(candidates.items.first { $0.id == earlier.itemID.recordKey }?.countsAsLatest == false)

    try await storage.read { db, owner in
      for offsetReferences in [false, true] {
        let plan = try Row.fetchAll(
          db,
          sql: "EXPLAIN QUERY PLAN "
            + RecordStore.candidateDaySQL(
              offsetReferences: offsetReferences),
          arguments: [owner, first.atMs - day, first.atMs + day]
        ).map { $0["detail"] as String }
        #expect(
          plan.contains {
            $0.contains("SEARCH i USING INDEX items_by_capture") && $0.contains("at>? AND at<?")
          })
      }
    }
  }

  @Test func offsetReferencesFollowEachWallClockAcrossTheFiveAMBoundary() async throws {
    let storage = try openStorage()
    let before = try cap(milliseconds("2027-01-11T18:59:59Z"))
    let after = try cap(milliseconds("2027-01-10T15:00:00Z"))
    let released = try cap(before.atMs + 1)
    let beforeMeal = try await take(storage, before, .init(mode: .new)).mealID
    _ = try await take(storage, after, .init(mode: .new))
    try await seedPicked(storage, released, in: beforeMeal, basis: "merged")
    try await storage.write { db, owner in
      for (capture, offset, wall) in [
        (before, -840, "2027-01-11T04:59:59"),
        (after, 840, "2027-01-11T05:00:00"),
        (released, -840, "2027-01-11T04:59:59.001"),
      ] {
        try db.execute(
          sql:
            "UPDATE items SET offset_min = ?, wall_time = ? WHERE account_id = ? AND item_id = ?",
          arguments: [offset, wall, owner, capture.itemID.recordKey])
      }
    }
    try await remove(storage, released)
    let photos: [PhotoOffsetInput] = [
      .init(
        id: "before", wallTime: "2027-01-11T04:59:59.002", offsetMinutes: nil,
        isInJapan: false, selectedTimeZone: "Etc/UTC"),
      .init(
        id: "after", wallTime: "2027-01-11T05:00:00.001", offsetMinutes: nil,
        isInJapan: false, selectedTimeZone: "Etc/UTC"),
    ]
    let references = try await storage.pickedPhotoOffsetReferences(for: photos)
    #expect(Set(references.map(\.atMs)) == [before.atMs, after.atMs])
    let now = max(before.atMs, after.atMs) + 60_000
    let inferred = inferPhotoOffsets(photos: photos, records: references, nowMs: now)
    #expect(inferred["before"]?.offsetMinutes == -840)
    #expect(inferred["after"]?.offsetMinutes == 840)

    let pair = try photos.map { input in
      let time = try #require(inferred[input.id])
      return PickedMealPhoto(
        id: input.id, originalSha256: "selected",
        capture: .init(
          atMs: time.atMs, offsetMinutes: nil, position: nil, wallTime: input.wallTime))
    }
    let candidates = try await storage.pickedMealCandidates(for: pair)
    #expect(Set(candidates.items.map(\.id)) == [before.itemID.recordKey, after.itemID.recordKey])
    #expect(candidates.mergedMealIDs.isEmpty)
    #expect(
      candidates.items.first { $0.id == before.itemID.recordKey }?.capture.wallTime
        == "2027-01-11T04:59:59")
  }

  @Test func additionBoundsAndBandUseTheLiveLeadOfAPairedDish() async throws {
    let storage = try openStorage()
    let first = try cap(position: position(longitude: 0))
    let paired = try cap(fixtureTime + 1_000, position: position(longitude: 0.01))
    let removed = try cap(fixtureTime + 2_000)
    let meal = try await take(storage, first).mealID
    _ = try await take(storage, paired, .init(mode: .join, shownJoinMealID: meal))
    _ = try await take(storage, removed, .init(mode: .join, shownJoinMealID: meal))
    _ = try await arrange(
      storage, meal, .pair(selected: [first.itemID, paired.itemID], selectedName: nil))
    try await remove(storage, removed)

    let open = PickedClock(atMs: removed.atMs, offsetMinutes: first.offsetMinutes)
    let window = try #require(try await storage.pickedAdditionWindow(mealID: meal, opened: open))
    #expect(window.wasCurrent)
    #expect(window.first == .init(atMs: first.atMs, offsetMinutes: first.offsetMinutes))
    #expect(window.last == window.first)
    let later = PickedClock(
      atMs: mealBandExpiry(atMs: first.atMs), offsetMinutes: first.offsetMinutes)
    let earlier = try #require(try await storage.pickedAdditionWindow(mealID: meal, opened: later))
    #expect(!earlier.wasCurrent)
    #expect(try await storage.recordSnapshot(req(later.atMs)).band == .previous)

    let photos = [photo(at: open.atMs, position: paired.position?.point)]
    let candidates = try await storage.pickedMealCandidates(for: photos)
    #expect(candidates.items.count == 2)
    #expect(candidates.items.allSatisfy { $0.leadId == first.itemID.recordKey })
    let assignments = assignPickedPhotos(items: candidates.items, photos: photos, fixed: .init())
    #expect(assignments.first?.reason == .new)
  }

  private func seedPicked(
    _ storage: RecordStorage, _ capture: CaptureContext, in meal: UUID, basis: String,
    countsAsLatest: Bool = true
  ) async throws {
    let saved = try await take(storage, capture, .init(mode: .join, shownJoinMealID: meal))
    try #require(saved.mealID == meal)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE items SET method = 'library' WHERE account_id = :owner AND item_id = :item;
          UPDATE memberships SET basis = :basis, counts_as_latest = :counts
            WHERE account_id = :owner AND item_id = :item;
          INSERT INTO photo_sources (account_id, photo_id, install_id, original_sha256, original_type)
            VALUES (:owner, :photo, :install, :digest, 'public.jpeg')
          """,
        arguments: [
          "owner": owner, "item": capture.itemID.recordKey, "photo": capture.photoID.recordKey,
          "install": install.recordKey,
          "basis": basis, "counts": countsAsLatest, "digest": String(repeating: "a", count: 64),
        ])
    }
  }

  private func arrange(_ storage: RecordStorage, _ meal: UUID, _ action: RecordArrangementAction)
    async throws -> UUID
  {
    let source = try #require(try await storage.mealSnapshot(id: meal))
    let result = try await storage.commitArrangement(
      from: .init(source), action: action, atMs: fixtureTime + 10_000)
    guard case .saved(let saved) = result else { throw RecordStoreError.invalidSave }
    return saved.mealID
  }

  private func remove(_ storage: RecordStorage, _ capture: CaptureContext) async throws {
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO removed_items (account_id, item_id, op, removed_at) VALUES (?, ?, ?, ?)",
        arguments: [owner, capture.itemID.recordKey, try rid().recordKey, capture.atMs + 10_000])
    }
  }

  private func position(longitude: Double) -> CapturePosition {
    .init(
      point: .init(lat: 0, lon: longitude, accuracyM: 10), measuredAtMs: fixtureTime,
      source: .device, reduced: false)
  }

  private func photo(at atMs: Int64, position: RecordPosition? = nil) -> PickedMealPhoto {
    .init(
      id: String(atMs), originalSha256: "selected",
      capture: .init(atMs: atMs, offsetMinutes: 540, position: position))
  }

  private func milliseconds(_ iso: String) throws -> Int64 {
    recordMilliseconds(try Date.ISO8601FormatStyle().parse(iso))
  }
}
