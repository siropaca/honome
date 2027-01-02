import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite struct RecordDisplayedMealTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func saveFollowsTheShownMealThroughAMerge() async throws {
    let storage = try openStorage()
    let retained = try await take(storage, cap(), .init(selectedPlace: .home)).mealID
    let absorbed = try await take(storage, cap(fixtureTime + 1_000), .init(mode: .new)).mealID
    let capture = try cap(fixtureTime + 2_000)
    let newMeal = try rid()
    _ = try await storage.protect(jpeg(), capture: capture, intent: .init())
    let shown = try #require(
      try await storage.recordSnapshot(
        req(capture.atMs, preview: .init(capture: capture, newMealID: newMeal))
      ).preview)
    #expect(shown.mealID == absorbed)
    _ = try await arrange(
      storage, retained, .merge(with: .init(review(storage, absorbed)), selectedPlace: nil))
    _ = try await storage.save(capture: capture, shown: shown, atMs: fixtureTime + 11_000)
    let body = try await saveBody(storage, capture)
    #expect(body.membership.mealId == retained.recordKey)
    #expect(body.membership.rule == 4)
    #expect(body.shownDecision?.kind == .home)
    #expect(try await storage.recordSnapshot(req(capture.atMs)).meal?.items.count == 3)
  }

  @Test func aPairedMealCountsAsOneDishWhenSaving() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let meal = try await take(storage, first).mealID
    _ = try await take(storage, second)
    _ = try await arrange(
      storage, meal, .pair(selected: [first.itemID, second.itemID], selectedName: nil))
    let saved = try await take(storage, cap(fixtureTime + 2_000))
    #expect(saved.mealID == meal)
    #expect(saved.count == 2)
  }

  @Test func cameraMeasuresDistanceFromTheFirstSaveEvenWhenAnEarlierCaptureArrives() async throws {
    let storage = try openStorage()
    let later = fixtureTime + 1_000
    let near = CapturePosition(
      point: .init(lat: 0, lon: 0, accuracyM: 25), measuredAtMs: later,
      source: .device, reduced: false)
    let far = CapturePosition(
      point: .init(lat: 0, lon: 0.001, accuracyM: 25), measuredAtMs: fixtureTime,
      source: .device, reduced: false)
    let first = try cap(later, position: near)
    let meal = try await take(storage, first).mealID
    let earlier = try cap(position: far)
    _ = try await storage.protect(
      jpeg(), capture: earlier, intent: .init(mode: .join, shownJoinMealID: meal))
    let shown = try #require(
      try await storage.recordSnapshot(
        req(earlier.atMs, preview: .init(capture: earlier, newMealID: rid()))
      ).preview)
    _ = try await storage.save(capture: earlier, shown: shown, atMs: later + 1_000)

    let putInMeal = try await review(storage, meal)
    let firstSave = try await saveBody(storage, first)
    #expect(putInMeal.items.map(\.id) == [earlier.itemID, first.itemID])
    #expect(putInMeal.items.first?.position?.point == far.point)
    #expect(putInMeal.items.last?.originalSha256 == firstSave.photo.sha256)
    let capture = try cap(later + 2_000, position: near)
    let request = try RecordPreviewRequest(
      capture: capture, newMealID: rid(), cameraIntent: .init())
    let finder = try await storage.recordSnapshot(req(capture.atMs, preview: request))
    #expect(finder.joinOption?.mealID == meal)
  }

  @Test func aDrawnAdditionKeepsItsMealWhenConcurrentPartialMovesEmptyIt() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let source = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let target = try await take(storage, cap(fixtureTime + 2_000), .init(mode: .new)).mealID
    let capture = try cap(fixtureTime + 3_000)
    _ = try await storage.protect(
      jpeg(), capture: capture, intent: .init(shownJoinMealID: source))
    let shown = try #require(
      try await storage.recordSnapshot(
        req(capture.atMs, preview: .init(capture: capture, newMealID: rid()))
      ).preview)
    #expect(shown.mealID == source && shown.count == 3)
    _ = try await arrange(
      storage, source, .move(selected: [first.itemID], to: .init(review(storage, target))))
    let at = fixtureTime + 11_000
    try await storage.access { store in
      try store.write { db, owner in
        let move = ArrangeRecordBody.move(
          .init(
            owner: owner, op: try rid(at).recordKey, changedAt: recordDate(at),
            from: source.recordKey, itemId: second.itemID.recordKey, to: target.recordKey,
            items: [second.itemID.recordKey]))
        try store.projectArrangement(
          db, operation: move.validateArrangement(),
          raw: APICodec.encoder().encode(move), madeHere: false)
      }
    }
    #expect(try await storage.mealSnapshot(id: source) == nil)
    _ = try await storage.save(capture: capture, shown: shown, atMs: at + 1)
    #expect(try await review(storage, source).items.map(\.id) == [capture.itemID])
  }

  @Test func aSplitCanReceiveNewCapturesWithoutRewritingThePreviousRules() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let original = try await take(storage, first).mealID
    _ = try await take(storage, second)
    try await storage.write { db, owner in
      for (item, rule) in [(first.itemID, 1), (second.itemID, 2)] {
        try db.execute(
          sql: "UPDATE memberships SET rule = ? WHERE account_id = ? AND item_id = ?",
          arguments: [rule, owner, item.recordKey])
      }
    }
    let split = try await arrange(storage, original, .split(selected: [second.itemID]))
    let beforeSave = try await storage.recordSnapshot(req(second.atMs))
    #expect(beforeSave.meal?.id == split.mealID)
    #expect(beforeSave.band == .current)
    let capture = try cap(fixtureTime + 2_000)
    let added = try await take(storage, capture)
    #expect(added.mealID == split.mealID)
    #expect(added.count == 2)
    let legacy = try await storage.read { db, owner in
      try Row.fetchAll(
        db,
        sql:
          "SELECT meal_id, rule FROM memberships WHERE account_id = ? AND rule < 3 ORDER BY rule",
        arguments: [owner]
      ).map { (meal: $0["meal_id"] as String, rule: $0["rule"] as Int) }
    }
    #expect(legacy.map(\.rule) == [1, 2])
    #expect(legacy.map(\.meal) == [original.recordKey, original.recordKey])
  }

  @Test func mergedMealUsesTheNearbyDishAndKeepsTheDisplayedTarget() async throws {
    let storage = try openStorage()
    let near = CapturePosition(
      point: .init(lat: 35, lon: 139, accuracyM: 10), measuredAtMs: fixtureTime + 1_000,
      source: .device, reduced: false)
    let far = CapturePosition(
      point: .init(lat: 35.01, lon: 139, accuracyM: 10), measuredAtMs: fixtureTime,
      source: .device, reduced: false)
    let first = try await take(storage, cap(position: far)).mealID
    let second = try await take(storage, cap(fixtureTime + 1_000, position: near)).mealID
    #expect(first != second)
    _ = try await arrange(
      storage, first, .merge(with: .init(review(storage, second)), selectedPlace: nil))
    let capture = try cap(fixtureTime + 3_000, position: near)
    let request = try RecordPreviewRequest(
      capture: capture, newMealID: rid(), cameraIntent: .init())
    let finder = try await storage.recordSnapshot(req(capture.atMs, preview: request))
    #expect(finder.preview?.mealID == first)
    let newMeal = try await take(storage, cap(fixtureTime + 2_000), .init(mode: .new)).mealID
    let intent = RecordPreviewIntent().showingJoinTarget(finder.joinOption?.mealID)
    _ = try await storage.protect(jpeg(), capture: capture, intent: intent)
    let preview = try #require(
      try await storage.recordSnapshot(
        req(capture.atMs, preview: .init(capture: capture, newMealID: request.newMealID))
      ).preview)
    #expect(preview.mealID == first)
    #expect(preview.count == 3)
    _ = try await storage.save(capture: capture, shown: preview, atMs: capture.atMs + 1)
    #expect(try await saveBody(storage, capture).membership.mealId == first.recordKey)
    #expect(try await storage.mealSnapshot(id: newMeal)?.items.count == 1)
  }

  @Test func askingOnceCoversBothSidesOfASplitAndLaterMerges() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let meal = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let split = try await arrange(storage, meal, .split(selected: [second.itemID]))
    let at = fixtureTime + 14_400_000
    let splitContext = try await questionContext(storage, at: at)
    #expect(try await storage.showFeelingQuestion(splitContext, atMs: at)?.display == .start)

    _ = try await arrange(
      storage, meal, .merge(with: .init(review(storage, split.mealID)), selectedPlace: nil))
    let mergedContext = try await questionContext(storage, at: at)
    #expect(try await storage.showFeelingQuestion(mergedContext, atMs: at) == nil)
  }

  @Test func aSplitChecksItsSourceBeforeStartingAQuestion() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let meal = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let split = try await arrange(storage, meal, .split(selected: [second.itemID]))
    let at = fixtureTime + 14_400_000
    let context = try await questionContext(storage, at: at)
    #expect(context.candidateMealID == split.mealID)
    let epoch = UUID().recordKey
    try await storage.resetSync(epoch: epoch)
    let request = try #require(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: split.mealID, lookupBand: true, atMs: at))
    #expect(request.meals.map(\.mealId) == [split.mealID.recordKey, meal.recordKey])
    try await storage.acceptFeelingQuestionSync(
      .init(
        owner: request.owner, epoch: epoch,
        meals: [
          .init(mealId: split.mealID.recordKey, state: nil),
          .init(
            mealId: meal.recordKey,
            state: .init(askedAt: recordDate(at - 1), offsetMin: 540, endedAt: nil, reason: nil)),
        ]), request: request, atMs: at)
    #expect(try await storage.showFeelingQuestion(context, atMs: at) == nil)
  }

  @Test func questionLookupBatchesIncludeEmptySplitDestinations() async throws {
    let storage = try openStorage()
    let band = try await take(storage, cap()).mealID
    let at = fixtureTime + 14_400_000
    let destinations = try (0..<32).map { _ in try rid().recordKey }
    try await storage.access { store in
      try store.write { db, owner in
        for destination in destinations {
          let item = try rid().recordKey
          let split = ArrangeRecordBody.split(
            .init(
              owner: owner, op: try rid().recordKey, changedAt: recordDate(at),
              from: band.recordKey, itemId: item, to: destination, items: [item], pending: nil))
          try store.projectArrangement(
            db, operation: split.validateArrangement(),
            raw: APICodec.encoder().encode(split), madeHere: false)
        }
      }
    }
    let epoch = UUID().recordKey
    try await storage.resetSync(epoch: epoch)
    let first = try #require(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: band, lookupBand: true, atMs: at))
    #expect(first.meals.count == 32)
    #expect(first.meals.first?.mealId == band.recordKey)
    let checked = Set(first.meals.map(\.mealId))
    let last = try #require(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: band, lookupBand: true, atMs: at, checkedMealIDs: checked))
    #expect(last.meals.count == 1)
    #expect(checked.isDisjoint(with: last.meals.map(\.mealId)))
    #expect(checked.union(last.meals.map(\.mealId)) == Set(destinations + [band.recordKey]))
  }

  @Test func aLateFixKeepsThePlaceInheritedFromAnAbsorbedMeal() async throws {
    let storage = try openStorage()
    let first = try cap()
    let retained = try await take(storage, first).mealID
    let absorbed = try await take(
      storage, cap(fixtureTime + 1_000), .init(mode: .new, selectedPlace: .home)
    ).mealID
    let at = fixtureTime + 10_000
    try await storage.access { store in
      try store.write { db, owner in
        let merge = ArrangeRecordBody.merge(
          .init(
            owner: owner, op: try rid().recordKey, changedAt: recordDate(at),
            from: retained.recordKey, itemId: first.itemID.recordKey,
            other: absorbed.recordKey, earlier: retained.recordKey))
        // The merge arrived before its companion place.
        try store.projectArrangement(
          db, operation: merge.validateArrangement(),
          raw: APICodec.encoder().encode(merge), madeHere: false)
      }
    }
    let capture = try cap(fixtureTime + 2_000)
    let shown = try await take(storage, capture)
    #expect(shown.place == .home)
    let body = try await saveBody(storage, capture)
    #expect(body.membership.mealId == retained.recordKey && body.membership.choice == .kept)
    #expect(body.shownDecision == nil && body.membership.shownDecisionId == nil)

    let label = "Fixture region"  // check-literals: allow test input
    try await storage.access { store in
      try store.write { db, _ in
        try store.insertLateFix(
          db, item: capture.itemID.recordKey, save: body.saveId, meal: retained.recordKey,
          fix: .init(
            state: .fixed,
            position: .init(
              point: .init(lat: 35, lon: 139, accuracyM: 5), measuredAtMs: at,
              source: .device, reduced: false),
            region: .init(
              datasetYear: 2025, areaCode: "1", level: .town, originalName: label, label: label,
              dictionaryVersion: "1"), atMs: at + 1))
      }
    }
    #expect(try await review(storage, retained).place.selection == .home)
  }

  private func questionContext(_ storage: RecordStorage, at: Int64) async throws
    -> RecordFeelingQuestionContext
  {
    .init(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 540)
  }

  private func review(_ storage: RecordStorage, _ meal: UUID) async throws -> RecordMealReview {
    try #require(try await storage.mealSnapshot(id: meal))
  }

  private func arrange(
    _ storage: RecordStorage, _ meal: UUID, _ action: RecordArrangementAction
  ) async throws -> RecordArrangementSaved {
    let source = try await review(storage, meal)
    let result = try await storage.commitArrangement(
      from: .init(source), action: action, atMs: fixtureTime + 10_000)
    guard case .saved(let saved) = result else {
      Issue.record("Expected a saved arrangement, received \(result)")
      throw RecordStoreError.invalidSave
    }
    return saved
  }
}
