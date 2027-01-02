import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import Testing

@testable import HONOMEStore

struct RecordWriteSaveTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func firstWriteAndRepeatedTapCommitExactlyOnce() async throws {
    let storage = try openStorage()
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let usage = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    let (revision, measurement) = try await prepare(
      storage, name: "  First\r\n\nsecond  ", choice: .current)
    async let first = Self.tapSave(
      storage, revision: revision, atMs: fixtureTime + 20, usage: usage)
    async let second = Self.tapSave(
      storage, revision: revision, atMs: fixtureTime + 20, usage: usage)
    let saves = try await [first, second].compactMap { $0 }
    #expect(saves.count == 1)
    let completed = try #require(saves.first)

    #expect(completed.bandChanged && completed.itemID == measurement)
    #expect(completed.landing == .band && completed.name == "First second")
    let opening = try await storage.openWriteDraft()
    #expect(opening.draft == nil && opening.revision == revision + 1)
    let (body, _) = try await queuedWrite(storage, item: completed.itemID)
    #expect(body.name?.value == "First second")
    #expect(recordMilliseconds(body.item.at) == fixtureTime && body.item.clockSource == .opened)
    #expect(recordMilliseconds(body.item.savedAt) == fixtureTime + 20)
    #expect(body.membership.action == .new && body.membership.basis == .automatic)
    #expect(body.membership.mealId == completed.mealID.recordKey)
    #expect(body.location?.state == .pending && body.pairedPlaceId == nil)
    let snapshot = try await storage.recordSnapshot(req(fixtureTime + 20))
    #expect(snapshot.band == .current)
    let item = try #require(snapshot.meal?.items.first)
    #expect(
      item.isWrittenWithoutPhoto && item.name == body.name?.value && item.nameOp == body.saveId)
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photos") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM roll_jobs") == 0)
      #expect(try String.fetchAll(db, sql: "SELECT kind FROM outbox") == ["write"])
      #expect(try String.fetchAll(db, sql: "SELECT name FROM usage_events") == ["writeSave"])
      #expect(try String.fetchOne(db, sql: "SELECT detail FROM usage_events") == nil)
    }
    let photo = try await take(storage, cap(fixtureTime + 21))
    #expect(photo.mealID == completed.mealID)
  }

  @Test func attachingAPhotoDoesNotChangeTheWrittenItemsCreationDigest() async throws {
    let storage = try openStorage()
    let (revision, _) = try await prepare(storage)
    let written = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: fixtureTime + 1)
    let capture = try cap(fixtureTime + 2)
    _ = try await take(storage, capture, .init(mode: .new))
    let attachment = try rid(fixtureTime + 3).recordKey
    try await storage.write { db, owner in
      // An attachment owns its link under a different operation from the item creation.
      try db.execute(
        sql: """
          INSERT INTO item_photos (account_id, item_id, photo_id, ordinal, save_id)
          VALUES (?, ?, ?, 0, ?)
          """,
        arguments: [owner, written.itemID.recordKey, capture.photoID.recordKey, attachment])
    }
    let item = try #require(try await storage.mealSnapshot(id: written.mealID)?.items.first)
    #expect(item.photoID == capture.photoID)
    #expect(item.originalSha256 == nil)
  }

  @Test(arguments: [false, true])
  func measurementAndSaveUseTheSameItem(fixFirst: Bool) async throws {
    let storage = try openStorage()
    let (revision, preparedID) = try await prepare(storage, place: .newShop(name: "Fixture shop"))
    let item = try #require(preparedID)
    let fixTime = recordDate(fixtureTime + 1)
    let fix = try #require(
      CaptureLocation(latitude: 1, longitude: 2, accuracy: 5, measuredAt: fixTime))
    var window = FixWindow(capturedAt: recordDate(fixtureTime), recent: [])
    window.offer(fix, receivedAt: fixTime)
    window.beginResolving(at: fixTime)
    #expect(try await storage.checkpointLocation(itemID: item, window: window) == .applied)
    let fixtureRegion = "R"
    let region = Region(
      datasetYear: 2025, areaCode: "1", level: .town, originalName: fixtureRegion,
      label: fixtureRegion,
      dictionaryVersion: "1")
    if fixFirst {
      #expect(
        try await storage.finishLocation(
          itemID: item, status: .located(fix, region), atMs: fixtureTime + 2) == .applied)
    }
    let completed = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: fixtureTime + 3)
    #expect(completed.itemID == item)
    let (body, _) = try await queuedWrite(storage, item: item)
    #expect(body.location?.state == (fixFirst ? .fixed : .pending))
    #expect(body.location?.position?.lat == 1)
    let paired = try await pairedPlace(storage, with: body)
    #expect(paired.decision.surface == .preview && paired.shop?.position == nil)
    #expect(paired.decision.kind == .shop && paired.saveId == body.saveId)
    if !fixFirst {
      #expect(
        try await storage.finishLocation(
          itemID: item, status: .located(fix, region), atMs: fixtureTime + 4) == .applied)
    }
    #expect(try await storage.locationJobs(atMs: fixtureTime + 5).isEmpty)
    try await storage.read { (db, _) throws -> Void in
      #expect(
        try String.fetchAll(db, sql: "SELECT kind FROM outbox ORDER BY kind")
          == (fixFirst ? ["place", "write"] : ["locate", "place", "write"]))
      #expect(
        try String.fetchAll(db, sql: "SELECT state FROM item_locations ORDER BY resolved_at")
          == (fixFirst ? ["fixed"] : ["pending", "fixed"]))
      #expect(
        try String.fetchOne(db, sql: "SELECT label FROM item_locations WHERE state = 'fixed'")
          == "R")
      #expect(try Double.fetchOne(db, sql: "SELECT lat FROM shops") == nil)
    }
  }

  @Test func simultaneousSaveAndLocationKeepTheTerminalResult() async throws {
    let storage = try openStorage()
    let (revision, preparedID) = try await prepare(storage)
    let item = try #require(preparedID)
    async let finish = storage.finishLocation(
      itemID: item, status: .denied, atMs: fixtureTime + 1)
    async let save = storage.completeWriteDraft(expectedRevision: revision, atMs: fixtureTime + 1)
    #expect(try await save.itemID == item)
    #expect(try await finish == .applied)
    let rows = try await storage.read { db, _ in
      try String.fetchAll(db, sql: "SELECT state FROM item_locations ORDER BY resolved_at")
    }
    #expect(rows == ["denied"] || rows == ["pending", "denied"])
    #expect(try await storage.locationJobs(atMs: fixtureTime + 2).isEmpty)
  }

  @Test func queuedWriteAndItsLocationDoNotBlockOrdinarySync() async throws {
    let storage = try openStorage()
    let (revision, _) = try await prepare(storage, place: .home)
    let completed = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: fixtureTime + 1)
    _ = try await storage.finishLocation(
      itemID: completed.itemID, status: .denied, atMs: fixtureTime + 2)
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let write = try #require(
      try await storage.syncOutbound(atMs: fixtureTime + 2, excluding: [], readySaves: []).first)
    #expect(write.operations.map(\.kind) == [.write, .place])
    #expect(write.prepare == nil && !write.recordFirst)
    let request = try await storage.beginSyncCommit(write, epoch: epoch, atMs: fixtureTime + 2)
    try await storage.deferSyncCommit(
      request, until: fixtureTime + 1_000, code: "network", rejected: false, retryWindowMs: nil)
    #expect(try await storage.syncOutbound(atMs: fixtureTime + 2, excluding: []).isEmpty)
    let capture = try cap(fixtureTime + 3)
    let shown = try await take(storage, capture, .init(mode: .new))
    #expect(shown.mealID != completed.mealID)
    let batch = try #require(
      try await storage.syncOutbound(atMs: fixtureTime + 3, excluding: []).first)
    #expect(batch.operations.map(\.kind) == [.save])
    #expect(batch.recordFirst)
  }

  @Test func plusUsesTheSamePlaceAndMealChoicesAsPhotography() async throws {
    let storage = try openStorage()
    let at = fixtureTime
    let original = try await take(storage, cap(at), .init(selectedPlace: .home))
    let meal = try await snapshot(storage, mealID: original.mealID, current: true)

    let (join, _) = try await prepare(
      storage, at: at + 1, entry: .plus(currentMeal: meal), choice: .current)
    let kept = try await storage.completeWriteDraft(expectedRevision: join, atMs: at + 2)
    let (keptBody, _) = try await queuedWrite(storage, item: kept.itemID)
    #expect(kept.mealID == original.mealID && !kept.bandChanged)
    #expect(keptBody.membership.choice == .kept && keptBody.shownDecision?.kind == .home)
    #expect(keptBody.pairedPlaceId == nil)

    let (separate, _) = try await prepare(
      storage, at: at + 3, entry: .plus(currentMeal: meal), choice: .new)
    let fresh = try await storage.completeWriteDraft(expectedRevision: separate, atMs: at + 4)
    let (freshBody, _) = try await queuedWrite(storage, item: fresh.itemID)
    #expect(fresh.mealID != kept.mealID && fresh.bandChanged)
    #expect(freshBody.membership.basis == .switchNew && freshBody.shownDecision == nil)

    let (otherPlace, _) = try await prepare(
      storage, at: at + 5, entry: .plus(currentMeal: meal), choice: .current, place: .noPlace)
    let different = try await storage.completeWriteDraft(expectedRevision: otherPlace, atMs: at + 6)
    let (differentBody, _) = try await queuedWrite(storage, item: different.itemID)
    #expect(different.mealID != original.mealID && differentBody.membership.basis == .otherPlace)
    #expect(try await pairedPlace(storage, with: differentBody).decision.kind == .none)
  }

  @Test func plusSaveBeforeTheBandMealReturnsToItsSource() async throws {
    let storage = try openStorage()
    let (revision, _) = try await prepare(storage, at: fixtureTime, choice: .new)
    let newer = fixtureTime + 60_000
    let band = try await take(storage, cap(newer))
    let saved = try await storage.completeWriteDraft(expectedRevision: revision, atMs: newer + 1)
    #expect(saved.landing == .source)
    #expect(saved.mealID != band.mealID && !saved.bandChanged)
  }

  @Test(arguments: [true, false])
  func addingKeepsTheOpenedClockOrReadsTheLatestMealItem(wasCurrent: Bool) async throws {
    let storage = try openStorage()
    let at = fixtureTime
    let installation = try #require(try await storage.recordInstallID())
    let earliest = try await take(storage, localCapture(at: at, installation: installation))
    let meal = try await snapshot(storage, mealID: earliest.mealID, current: wasCurrent)
    let openedAt = at + 100
    let (revision, _) = try await prepare(
      storage, at: openedAt, offset: -240, entry: .add(to: meal))
    let original = try localCapture(at: at + 1, installation: installation)
    _ = try await take(storage, original)
    let finishedAt = openedAt + 10_800_001
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let usage = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: finishedAt, uptimeMs: nil)
    let completed = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: finishedAt, usage: usage)
    let (body, _) = try await queuedWrite(storage, item: completed.itemID)
    #expect(completed.mealID == meal.mealID && !completed.bandChanged)
    #expect(completed.landing == .meal)
    #expect(body.membership.action == .add && body.membership.basis == .chosen)
    #expect(body.location == nil && body.item.clockSource == (wasCurrent ? .opened : .meal))
    #expect(recordMilliseconds(body.item.at) == (wasCurrent ? openedAt : original.atMs))
    #expect(body.item.offsetMin == (wasCurrent ? -240 : original.offsetMinutes))
    try await storage.read { (db, _) throws -> Void in
      #expect(try String.fetchOne(db, sql: "SELECT detail FROM usage_events") == "added")
    }
  }

  @Test func anIncompleteMealKeepsTheDraftUntilItsMembersHaveLoaded() async throws {
    let storage = try openStorage()
    let at = fixtureTime + 14_400_000
    let earlier = try await take(storage, cap())
    try await storage.acceptSyncHead(
      .init(
        owner: ticket.accountId, epoch: UUID().recordKey, high: 0, needPhotoIds: [], more: false))
    let meal = try await snapshot(storage, mealID: earlier.mealID, current: false)
    #expect(try await !storage.canAddToMeal(meal.mealID))
    let (revision, _) = try await prepare(storage, at: at, entry: .add(to: meal))
    await #expect(throws: RecordStoreError.mealStillLoading) {
      try await storage.completeWriteDraft(expectedRevision: revision, atMs: at + 1)
    }
    #expect(
      try await storage.openWriteDraft(expectedRevision: revision).draft?.payload.hasName == true)
    try await storage.finishSyncRead(through: 0, atMs: at + 2)
    #expect(try await storage.canAddToMeal(meal.mealID))
    let saved = try await storage.completeWriteDraft(expectedRevision: revision, atMs: at + 3)
    #expect(saved.mealID == meal.mealID && saved.landing == .meal)
  }

  @Test func earlierAdditionsSortAfterTheLastItemWithAClockSetBack() async throws {
    let storage = try openStorage()
    let installation = try #require(try await storage.recordInstallID())
    let a = try localCapture(at: fixtureTime, installation: installation)
    let b = try localCapture(at: fixtureTime, installation: installation)
    let first = a.itemID.recordKey < b.itemID.recordKey ? a : b
    let last = first == a ? b : a
    let previous = try await take(storage, first)
    let band = try await take(storage, last, .init(mode: .new))
    let meal = try await snapshot(storage, mealID: previous.mealID, current: false)
    var ids = [first.itemID]
    let at = fixtureTime + 20_000_000
    for offset in [3, 2, 1] {
      let (revision, _) = try await prepare(storage, at: at, entry: .add(to: meal))
      let completed = try await storage.completeWriteDraft(
        expectedRevision: revision, atMs: at + Int64(offset))
      #expect(!completed.bandChanged && completed.mealID == previous.mealID)
      ids.append(completed.itemID)
    }
    let projected = try await storage.recordSnapshot(req(at, sheet: previous.mealID))
    #expect(projected.meal?.id == band.mealID)
    #expect(projected.sheet?.items.map(\.id) == Array(ids.reversed()))
    #expect(projected.sheet?.items.map(\.atMs) == Array(repeating: fixtureTime, count: 4))
    _ = try await storage.removeItem(
      first.itemID, request: .init(nowMs: at + 4, offsetMinutes: 540, online: false))
    let afterRemoval = try await storage.recordSnapshot(req(at + 4, sheet: previous.mealID))
    #expect(afterRemoval.sheet?.items.map(\.id) == Array(ids.dropFirst().reversed()))
    #expect(afterRemoval.sheet?.items.map(\.atMs) == Array(repeating: fixtureTime, count: 3))
  }

  @Test(arguments: [true, false])
  func removedMealUsesTheSnapshotPlaceAndKeepsTheMealID(wasCurrent: Bool) async throws {
    let storage = try openStorage()
    let installation = try #require(try await storage.recordInstallID())
    let first = try await take(
      storage, localCapture(at: fixtureTime, installation: installation),
      .init(selectedPlace: .newShop(id: rid(), name: "Fixture shop")))
    _ = try await take(storage, localCapture(at: fixtureTime + 10, installation: installation))
    let meal = try await snapshot(storage, mealID: first.mealID, current: wasCurrent)
    let openedAt = fixtureTime + 100
    let asked = MealQuestionState(
      askedAtMs: openedAt - 20, offsetMin: -240,
      end: .init(endedAtMs: openedAt - 10, reason: .answered))
    try await storage.access { store in
      try store.write { db, _ in
        try store.saveMealQuestion(
          db, meal: first.mealID.recordKey, state: asked, askedHere: true, dirty: false)
      }
    }
    let (revision, _) = try await prepare(
      storage, at: openedAt, offset: -240, entry: .add(to: meal))
    let confirmation = try #require(
      try await storage.removalConfirmation(for: .meal(first.mealID)))
    guard
      case .removed = try await storage.remove(
        confirmation, request: .init(nowMs: openedAt + 1, offsetMinutes: -240, online: false))
    else { throw RecordStoreError.notFound }

    let result = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: openedAt + 2)
    let (body, _) = try await queuedWrite(storage, item: result.itemID)
    #expect(result.mealID == first.mealID && result.bandChanged)
    #expect(result.landing == .meal)
    let question = try await storage.access { store in
      try store.read { db, _ in try store.mealQuestion(db, meal: result.mealID.recordKey)?.state }
    }
    #expect(question == asked)
    #expect(recordMilliseconds(body.item.at) == (wasCurrent ? openedAt : meal.startedAt))
    #expect(body.item.offsetMin == (wasCurrent ? -240 : meal.startedOffsetMinutes))
    #expect(body.shownDecision?.decisionId == meal.decision?.decisionId)
    #expect(body.shownShop?.shopId == meal.shop?.shopId)
    #expect(body.membership.basis == .chosen && body.membership.choice == .kept)
    #expect(body.location == nil && body.pairedPlaceId == nil)
    let viewed = try #require(try await storage.mealSnapshot(id: first.mealID))
    #expect(viewed.items.map(\.id) == [result.itemID])
    let snapshotShop = try #require(meal.shop.flatMap { UUID(uuidString: $0.shopId) })
    #expect(viewed.place.selection == .shop(snapshotShop))
  }

  enum RemovedPlusMeal: Sendable {
    case kept, newMeal, pickedPlace, emptyPlace
  }

  @Test(arguments: [RemovedPlusMeal.kept, .newMeal, .pickedPlace, .emptyPlace])
  func plusAfterRemovalKeepsTheOpeningMealUnlessTheWriterChoosesOtherwise(
    scenario: RemovedPlusMeal
  ) async throws {
    let storage = try openStorage()
    let installation = try #require(try await storage.recordInstallID())
    let capture = try localCapture(at: fixtureTime, installation: installation)
    let original = try await take(
      storage, capture, .init(selectedPlace: scenario == .emptyPlace ? nil : .home))
    let opening = try await snapshot(storage, mealID: original.mealID, current: true)
    let openedAt = fixtureTime + 10
    let (revision, measurement) = try await prepare(
      storage, at: openedAt, offset: -240, entry: .plus(currentMeal: opening),
      choice: scenario == .newMeal ? .new : .current,
      place: scenario == .pickedPlace ? .noPlace : nil)
    let confirmation = try #require(
      try await storage.removalConfirmation(for: .meal(original.mealID)))
    guard
      case .removed = try await storage.remove(
        confirmation, request: .init(nowMs: openedAt + 1, offsetMinutes: -240, online: false))
    else { throw RecordStoreError.notFound }
    let input = try #require(try await storage.openWriteDraft().draft).payload
    let live = try await storage.writeMealContext(
      atMs: openedAt + 1, offsetMinutes: -240, mealID: original.mealID)
    #expect(live == nil)
    let inherits = input.joins(input.inheritedPlace(live: live))
    #expect(inherits == (scenario == .kept || scenario == .emptyPlace))

    let result = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: openedAt + 2)
    let (body, _) = try await queuedWrite(storage, item: result.itemID)
    let detail = try #require(try await storage.mealSnapshot(id: result.mealID))
    #expect((result.mealID == original.mealID) == inherits)
    #expect(result.itemID == measurement && body.location != nil)
    #expect(recordMilliseconds(body.item.at) == openedAt && body.item.offsetMin == -240)
    #expect(body.membership.action == .new && detail.items.map(\.id) == [result.itemID])
    switch scenario {
    case .kept:
      #expect(body.shownDecision?.decisionId == opening.decision?.decisionId)
      #expect(detail.place.selection == input.inheritedPlace(live: live).selection)
    case .newMeal:
      #expect(body.membership.basis == .switchNew && body.shownDecision == nil)
    case .pickedPlace, .emptyPlace:
      #expect(try await pairedPlace(storage, with: body).decision.kind == .none)
    }
  }

  @Test func plusFollowsPlaceChangedWhileTheEditorIsOpen() async throws {
    let storage = try openStorage()
    let original = try await take(storage, cap(), .init(selectedPlace: .home))
    let opening = try await snapshot(storage, mealID: original.mealID, current: true)
    let at = fixtureTime + 100
    let (revision, _) = try await prepare(
      storage, at: at, entry: .plus(currentMeal: opening), choice: .current)
    let input = try #require(try await storage.openWriteDraft().draft).payload
    let request = RecordReadRequest(
      nowMs: at, offsetMinutes: 540, online: false, mealID: original.mealID)
    let shown = try #require(try await storage.recordSnapshot(request).sheet)
    var updates = try await storage.observeWriteMealContext(
      mealID: original.mealID, offsetMinutes: 540
    ).makeAsyncIterator()
    let before = try #require(try await updates.next())
    #expect(input.inheritedPlace(live: before).selection == .home)

    let shop = try rid()
    _ = try await storage.changeMealPlace(
      shown: shown, place: .newShop(id: shop, name: "Fixture shop"), atMs: at + 1)
    let after = try #require(try await updates.next())
    let editorPlace = input.inheritedPlace(live: after)
    #expect(editorPlace.selection == .shop(shop))

    let result = try await storage.completeWriteDraft(expectedRevision: revision, atMs: at + 2)
    let (body, _) = try await queuedWrite(storage, item: result.itemID)
    let detail = try #require(try await storage.mealSnapshot(id: result.mealID))
    #expect(result.mealID == original.mealID)
    #expect(body.shownShop?.shopId == shop.recordKey)
    #expect(detail.place == editorPlace)
  }

  @Test func additionShowsThatTheMealIsStillBeingLocated() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let original = try await take(storage, capture)
    let meal = try await snapshot(storage, mealID: original.mealID, current: true)
    _ = try await prepare(
      storage, at: fixtureTime + 100, entry: .add(to: meal), choice: .current)
    let input = try #require(try await storage.openWriteDraft().draft).payload
    var updates = try await storage.observeWriteMealContext(
      mealID: original.mealID, offsetMinutes: 540
    ).makeAsyncIterator()
    #expect(input.inheritedPlace(live: try #require(try await updates.next())) == .locating)
    try #require(
      try await storage.finishLocation(
        itemID: capture.itemID, status: .denied, atMs: fixtureTime + 101) == .applied)
    #expect(input.inheritedPlace(live: try #require(try await updates.next())) == .unknown)
  }

  @Test(arguments: [false, true])
  func mergedMealRedirectsTheAdditionAndPairsTheInheritedPlace(plus: Bool) async throws {
    let storage = try openStorage()
    let installation = try #require(try await storage.recordInstallID())
    let capture = try localCapture(at: fixtureTime, installation: installation)
    let retained = try await take(storage, capture)
    let absorbed = try await take(
      storage, localCapture(at: fixtureTime + 1_000, installation: installation),
      .init(mode: .new, selectedPlace: .home))
    let meal = try await snapshot(storage, mealID: absorbed.mealID, current: false)
    let at = fixtureTime + 10_000
    let entry: RecordWriteDraftPayload.Entry = plus ? .plus(currentMeal: meal) : .add(to: meal)
    let (revision, _) = try await prepare(storage, at: at, entry: entry, choice: .current)
    try await storage.access { store in
      try store.write { db, owner in
        let merge = ArrangeRecordBody.merge(
          .init(
            owner: owner, op: try rid().recordKey, changedAt: recordDate(at),
            from: retained.mealID.recordKey, itemId: capture.itemID.recordKey,
            other: absorbed.mealID.recordKey, earlier: retained.mealID.recordKey))
        try store.projectArrangement(
          db, operation: merge.validateArrangement(),
          raw: APICodec.encoder().encode(merge), madeHere: false)
      }
    }
    let input = try #require(try await storage.openWriteDraft().draft).payload
    let live = try await storage.writeMealContext(
      atMs: at, offsetMinutes: 540, mealID: absorbed.mealID)
    #expect(live?.snapshot.mealID == retained.mealID)
    let editorPlace = input.inheritedPlace(live: live)
    #expect(editorPlace.selection == .home)
    let result = try await storage.completeWriteDraft(expectedRevision: revision, atMs: at + 1)
    let (body, _) = try await queuedWrite(storage, item: result.itemID)
    #expect(result.mealID == retained.mealID)
    #expect(recordMilliseconds(body.item.at) == (plus ? at : meal.lastAt))
    let detail = try #require(try await storage.mealSnapshot(id: result.mealID))
    #expect(detail.place.selection == editorPlace.selection)
    #expect(body.shownDecision == nil && body.shownShop == nil)
    let place = try await pairedPlace(storage, with: body)
    #expect(place.decision.mealId == retained.mealID.recordKey && place.decision.kind == .home)
    #expect(place.decision.previousId == nil && place.decision.surface == .preview)
  }

  @Test(arguments: [false, true])
  func copiedDraftsGenerateIndependentItemSaveAndShopIDs(adding: Bool) async throws {
    let first = try openStorage()
    let second = try openStorage()
    let at = fixtureTime
    let input: RecordWriteDraftPayload
    if adding {
      let meal = RecordWriteMealSnapshot(
        mealID: try rid(), startedAt: at, startedOffsetMinutes: 0, lastAt: at,
        lastOffsetMinutes: 0, wasCurrent: false, decision: nil, shop: nil)
      input = .init(
        openedAt: at, offsetMinutes: 0, entry: .add(to: meal),
        items: [.init(name: "Fixture")], mealChoice: .current)
    } else {
      let initial = try await prepare(first, place: .newShop(name: "Fixture shop"))
      input = try #require(try await first.openWriteDraft(expectedRevision: initial.0).draft)
        .payload
    }
    let revision = try await second.access { store in
      try store.write { db, _ in
        try store.setWriteDraft(db, payload: input, revision: 1, updatedAt: at)
        return 1 as Int64
      }
    }
    if adding {
      _ = try await first.updateWriteDraft(input, expectedRevision: 0, updatedAt: at)
    }
    _ = try await second.recoverDraftsForPresentation()
    let secondRevision = try await second.openWriteDraft().revision
    #expect(secondRevision == (adding ? revision : revision + 1))
    let a = try await first.completeWriteDraft(expectedRevision: revision, atMs: at + 2)
    let b = try await second.completeWriteDraft(expectedRevision: secondRevision, atMs: at + 2)
    let (firstBody, _) = try await queuedWrite(first, item: a.itemID)
    let (secondBody, _) = try await queuedWrite(second, item: b.itemID)
    #expect(a.itemID != b.itemID && firstBody.saveId != secondBody.saveId)
    #expect(firstBody.name == secondBody.name && firstBody.name?.value == "Fixture")
    if adding {
      #expect(a.mealID == b.mealID)
    } else {
      let firstPlace = try await pairedPlace(first, with: firstBody)
      let secondPlace = try await pairedPlace(second, with: secondBody)
      #expect(firstPlace.shop?.shopId != secondPlace.shop?.shopId)
    }
  }

  @Test(arguments: [CaptureWritePoint.beforeSaveCommit, .afterSaveCommit])
  func interruptionLeavesEitherTheWholeDraftOrTheWholeSave(point: CaptureWritePoint) async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 1130)
    let original = database.recordStorage(ticket: ticket, build: build)
    let (revision, item) = try await prepare(original, place: .newShop(name: "Fixture shop"))
    let consent = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    try await original.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let store = try database.records(ticket: ticket, build: build) { reached in
      if reached == point { throw CancellationError() }
    }
    #expect(throws: CancellationError.self) {
      try store.completeWriteDraft(
        expectedRevision: revision, atMs: fixtureTime + 1, usage: consent)
    }
    let folder = try #require(database.recordsFolder?.deletingLastPathComponent())
    try database.queue.close()
    guard case .ready(let reopened) = try SQLiteAccountFiles(folder: folder).openExisting(),
      let db = reopened as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    let relaunched = db.recordStorage(ticket: ticket, build: build)
    let committed = point == .afterSaveCommit
    let opening = try await relaunched.openWriteDraft()
    #expect(opening.revision == (committed ? revision + 1 : revision))
    #expect(opening.draft?.payload.items.first?.name == (committed ? nil : "Fixture"))
    try await relaunched.read { (db, _) throws -> Void in
      for table in [
        "items", "memberships", "item_edits", "item_locations", "shops", "place_decisions",
        "usage_events",
      ] {
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") == (committed ? 1 : 0))
      }
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox") == (committed ? 2 : 0))
    }
    if !committed {
      let result = try await relaunched.completeWriteDraft(
        expectedRevision: revision, atMs: fixtureTime + 2, usage: consent)
      #expect(result.itemID == item)
    }
  }

  @Test func staleAccountCannotConsumeADraft() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 1130))
    let (revision, _) = try await prepare(storage)
    try database.saveSignOut(generation: 2, at: recordDate(fixtureTime + 1))
    await #expect(throws: RecordStoreError.wrongSession) {
      try await storage.completeWriteDraft(expectedRevision: revision, atMs: fixtureTime + 2)
    }
    let returned = SessionTicket(accountId: ticket.accountId, sessionId: "returned", generation: 3)
    try database.saveSignIn(
      .init(ticket: returned, subject: "fixture", email: "", signedInAt: .now))
    let current = database.recordStorage(ticket: returned, build: .init(version: "1", number: 1130))
    #expect(try await current.openWriteDraft().draft?.revision == revision)
  }

  @Test func rejectsTheReservedNameAndWhitespaceAtTheStoreBoundary() async throws {
    let storage = try openStorage()
    let (blank, _) = try await prepare(storage, name: " \u{3000}\n ")
    await #expect(throws: RecordStoreError.notFound) {
      try await storage.completeWriteDraft(expectedRevision: blank, atMs: fixtureTime + 1)
    }
    let (reserved, _) = try await prepare(
      storage, at: fixtureTime, name: "  \(recordUnnamedLabel)\n")
    await #expect(throws: RecordEditError.invalidText) {
      try await storage.completeWriteDraft(expectedRevision: reserved, atMs: fixtureTime + 2)
    }
    #expect(try await storage.openWriteDraft().draft?.revision == reserved)
    #expect(
      try await storage.read { db, _ in try Int.fetchOne(db, sql: "SELECT count(*) FROM items") }
        == 0)
  }

  @Test(arguments: [false, true])
  func enforcesTheLimitOnTheEncodedBodyWithoutLosingTheDraft(adding: Bool) async throws {
    let storage = try openStorage()
    let at = fixtureTime
    let entry: RecordWriteDraftPayload.Entry
    if adding {
      let installation = try #require(try await storage.recordInstallID())
      let shown = try await take(
        storage, localCapture(at: at, installation: installation), .init(selectedPlace: .home))
      entry = .add(to: try await snapshot(storage, mealID: shown.mealID, current: true))
    } else {
      entry = .plus(currentMeal: nil)
    }
    let place: RecordWriteDraftPayload.Place? = adding ? nil : .newShop(name: "Fixture shop")
    let (short, _) = try await prepare(storage, at: at + 1, entry: entry, name: "a", place: place)
    let baseline = try await storage.completeWriteDraft(expectedRevision: short, atMs: at + 2)
    let (_, bytes) = try await queuedWrite(storage, item: baseline.itemID)
    let exact = String(repeating: "a", count: RecordLimits.operationBytes - bytes.count + 1)
    let (oversize, _) = try await prepare(
      storage, at: at + 1, entry: entry, name: exact + "a", place: place)
    await #expect(throws: RecordEditError.operationTooLarge) {
      try await storage.completeWriteDraft(expectedRevision: oversize, atMs: at + 2)
    }
    let draft = try #require(try await storage.openWriteDraft(expectedRevision: oversize).draft)
    #expect(draft.payload.items[0].name.utf8.count == exact.utf8.count + 1)
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox WHERE kind = 'write'") == 1)
      if !adding { #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM shops") == 1) }
    }
    var shorter = draft.payload
    shorter.items[0].name = exact
    let revision = try await storage.updateWriteDraft(
      shorter, expectedRevision: oversize, updatedAt: at + 3)
    let saved = try await storage.completeWriteDraft(expectedRevision: revision, atMs: at + 4)
    let (_, savedBytes) = try await queuedWrite(storage, item: saved.itemID)
    #expect(savedBytes.count == RecordLimits.operationBytes)
  }

  @Test(arguments: [0, 1, 2, 3])
  func openedTimeControlsTheThreeHourDayAndOffsetBoundaries(scenario: Int) async throws {
    let storage = try openStorage()
    let base = try #require(ISO8601DateFormatter().date(from: "2027-01-02T16:00:00Z"))
    let firstAt = recordMilliseconds(base) + (scenario < 2 ? 0 : 14_399_999)
    let first = try await take(storage, cap(firstAt))
    let openedAt = firstAt + (scenario < 2 ? 10_800_000 + Int64(scenario) : 1)
    let openedOffset = scenario == 3 ? 480 : 540
    let view = try await storage.recordSnapshot(
      .init(nowMs: openedAt, offsetMinutes: openedOffset, online: false))
    let openingMeal =
      view.band == .current
      ? try await snapshot(storage, mealID: first.mealID, current: true) : nil
    let (revision, _) = try await prepare(
      storage, at: openedAt, offset: openedOffset, entry: .plus(currentMeal: openingMeal),
      choice: .current)
    let savedAt = openedAt + 7_200_000
    let result = try await storage.completeWriteDraft(expectedRevision: revision, atMs: savedAt)
    let (body, _) = try await queuedWrite(storage, item: result.itemID)
    #expect(
      recordMilliseconds(body.item.at) == openedAt
        && recordMilliseconds(body.item.savedAt) == savedAt)
    #expect(body.item.offsetMin == openedOffset)
    #expect(body.membership.dayKey == (scenario == 2 ? "2027-01-03" : "2027-01-02"))
    #expect((result.mealID == first.mealID) == (scenario == 0 || scenario == 3))
  }

  private static func tapSave(
    _ storage: RecordStorage, revision: Int64, atMs: Int64, usage: RecordEditUsageConsent
  ) async throws -> RecordWriteCompletion? {
    do {
      return try await storage.completeWriteDraft(
        expectedRevision: revision, atMs: atMs, usage: usage)
    } catch RecordEditError.staleDraftRevision {
      return nil
    }
  }

  private func localCapture(at: Int64, installation: UUID) throws -> CaptureContext {
    try .init(
      itemID: rid(at), photoID: rid(at), atMs: at, offsetMinutes: 540, timeZone: nil,
      position: nil, appVersion: "1", build: 478, installID: installation)
  }

  private func prepare(
    _ storage: RecordStorage, at: Int64 = fixtureTime, offset: Int = 540,
    entry: RecordWriteDraftPayload.Entry = .plus(currentMeal: nil), name: String = "Fixture",
    choice: RecordWriteDraftPayload.MealChoice = .new, place: RecordWriteDraftPayload.Place? = nil
  ) async throws -> (Int64, UUID?) {
    let current = try await storage.openWriteDraft().revision
    let measurement: UUID?
    switch entry {
    case .plus:
      measurement = try await storage.beginWriteDraftLocation(
        openedAt: at, expectedRevision: current)
    case .add: measurement = nil
    }
    let input = RecordWriteDraftPayload(
      openedAt: at, offsetMinutes: offset, entry: entry, items: [.init(name: name)],
      selectedPlace: place, mealChoice: choice, measurementItemID: measurement)
    return (
      try await storage.updateWriteDraft(input, expectedRevision: current, updatedAt: at),
      measurement
    )
  }

  private func queuedWrite(_ storage: RecordStorage, item: UUID) async throws -> (
    WriteRecordBody, Data
  ) {
    try await storage.read { db, _ in
      let bytes = try #require(
        try Data.fetchOne(
          db,
          sql: """
            SELECT o.body FROM outbox o JOIN outbox_items x USING (account_id, op)
            WHERE kind = 'write' AND x.item_id = ?
            """, arguments: [item.recordKey]))
      return (try APICodec.decoder().decode(WriteRecordBody.self, from: bytes), bytes)
    }
  }

  private func pairedPlace(_ storage: RecordStorage, with body: WriteRecordBody) async throws
    -> PlaceRecordBody
  {
    let id = try #require(body.pairedPlaceId)
    return try await storage.read { db, _ in
      let bytes = try #require(
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE kind = 'place' AND op = ?", arguments: [id]))
      return try APICodec.decoder().decode(PlaceRecordBody.self, from: bytes)
    }
  }

  private func snapshot(_ storage: RecordStorage, mealID: UUID, current: Bool) async throws
    -> RecordWriteMealSnapshot
  {
    let view = try #require(try await storage.mealSnapshot(id: mealID))
    let start = try #require(view.items.first)
    let last = try #require(view.items.last)
    var decision: PlaceRecordBodyDecision?
    var shop: PlaceRecordBodyShop?
    if case .decided(let shown, let registration) = view.place {
      decision = shown
      shop = registration
    }
    return .init(
      mealID: mealID, startedAt: start.atMs, startedOffsetMinutes: start.offsetMinutes ?? 0,
      lastAt: last.atMs, lastOffsetMinutes: last.offsetMinutes ?? 0, wasCurrent: current,
      decision: decision, shop: shop)
  }
}
