import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import Testing

@testable import HONOMEStore

@Suite(.serialized)
struct RecordArrangementPlaceMemoTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let now = fixtureTime + 10_000

  @Test func splitCopiesTheShopRegistrationIntoAnIndependentDecision() async throws {
    let storage = try openStorage()
    let position = CapturePosition(
      point: .init(lat: 35, lon: 139, accuracyM: 5), measuredAtMs: fixtureTime,
      source: .device, reduced: false)
    let first = try cap(position: position)
    let second = try cap(fixtureTime + 1_000)
    let shopName = "Fixture shop"  // check-literals: allow test input
    let meal = try await take(
      storage, first, .init(selectedPlace: .newShop(id: rid(), name: shopName))
    ).mealID
    _ = try await take(storage, second)
    let opened = try await review(storage, meal)
    let split = try await save(storage, opened, .split(selected: [second.itemID]))
    let copied = try await review(storage, split.mealID)
    guard case .decided(let a, let originalShop) = opened.place,
      case .decided(let b, let copiedShop) = copied.place
    else {
      Issue.record("Expected both meals to have a shop")
      return
    }
    let registration = try #require(originalShop)
    #expect(registration.saveId != nil)
    #expect(registration.position != nil)
    #expect(copiedShop == registration)
    #expect(b.mealId == split.mealID.recordKey)
    #expect(b.decisionId != a.decisionId)
    #expect(b.saveId == nil)
    #expect(b.region == nil)
    #expect(b.previousId == nil)
    #expect(b.depth == 1)
    #expect(b.origin == a.origin)

    let queued = try await storage.readRecordRows { db, owner -> [(kind: String, body: Data)] in
      try Row.fetchAll(
        db,
        sql: "SELECT kind, body FROM outbox WHERE account_id = ? AND meal_id = ? ORDER BY rowid",
        arguments: [owner, split.mealID.recordKey]
      ).map { ($0["kind"], $0["body"]) }
    }
    #expect(queued.map(\.kind) == ["arrange", "place"])
    let copy = try APICodec.decoder().decode(
      PlaceRecordBody.self, from: try #require(queued.last).body)
    #expect(copy.saveId == nil)
    #expect(copy.op == b.decisionId)
  }

  @Test func recoveryRestagesAPlaceForASplitMeal() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let original = try await take(storage, first, .init(selectedPlace: .home)).mealID
    _ = try await take(storage, second)
    let split = try await save(
      storage, review(storage, original), .split(selected: [second.itemID]))
    let records = try await queued(storage, kinds: ["save", "arrange", "place"])
    let oldPlace = try #require(records.last)
    #expect(oldPlace.kind == "place")
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(
        owner: ticket.accountId, epoch: epoch, high: records.count, needPhotoIds: [], more: false))
    try await receive(storage, records, epoch: epoch, after: 0)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE inbox SET raw = NULL WHERE account_id = ? AND op = ?",
        arguments: [owner, oldPlace.op])
    }
    let newEpoch = UUID().recordKey
    try await storage.resetSync(epoch: newEpoch)
    try await receive(
      storage,
      Array(records.dropLast()) + [
        .init(seq: 0, op: oldPlace.op, kind: "purged", body: nil, digest: nil)
      ],
      epoch: newEpoch, after: 0)
    try await storage.finishSyncRead(through: records.count, atMs: now + 1)
    try await storage.restoreSyncPlaces(atMs: now + 1)
    let restored = try #require(try await queued(storage, kinds: ["place"]).last)
    let place = try APICodec.decoder().decode(
      PlaceRecordBody.self, from: Data(try #require(restored.body).utf8))
    #expect(place.op != oldPlace.op)
    #expect(place.decision.mealId == split.mealID.recordKey)
    #expect(place.decision.kind == .home)
    let links = try await storage.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT item_id FROM outbox_items WHERE account_id = ? AND op = ?",
        arguments: [owner, place.op])
    }
    #expect(links == [second.itemID.recordKey])
  }

  @Test func replayReattachesPlaceAndMemoToASplitMeal() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let original = try await take(storage, first, .init(selectedPlace: .home)).mealID
    _ = try await take(storage, second)
    let split = try await save(
      storage, review(storage, original), .split(selected: [second.itemID]))
    let memo = "Split meal memo"  // check-literals: allow test input
    try await setMemo(storage, split.mealID, text: memo, time: now + 1)
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let records = try await queued(storage, kinds: ["save", "arrange", "place", "mealMemo"])
    try await receive(storage, records, epoch: epoch, after: 0)
    try await storage.resetSync(epoch: UUID().recordKey)
    try await storage.finishSyncRead(through: 0, atMs: now + 2)
    let replay = try await storage.read { db, owner in
      try Row.fetchAll(
        db,
        sql: """
          SELECT q.kind, q.replay_order, i.item_id
          FROM outbox q LEFT JOIN outbox_items i USING (account_id, op)
          WHERE q.account_id = ? AND q.meal_id = ? AND q.kind IN ('place', 'mealMemo')
          ORDER BY q.kind
          """, arguments: [owner, split.mealID.recordKey]
      )
      .map {
        (
          kind: $0["kind"] as String, order: $0["replay_order"] as Int?,
          item: $0["item_id"] as String?
        )
      }
    }
    #expect(replay.map(\.kind) == ["mealMemo", "place"])
    #expect(replay.allSatisfy { $0.order != nil && $0.item == second.itemID.recordKey })
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET last_code = 'emptyMeal'
          WHERE account_id = ? AND meal_id = ? AND kind = 'mealMemo'
          """, arguments: [owner, split.mealID.recordKey])
    }
    #expect(try await storage.recordSignOutSummary().hasDraft)
  }

  @Test func aRetainedMemoUsesTheSplitMealsOriginalsWhenRequeued() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let original = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let split = try await save(
      storage, review(storage, original), .split(selected: [second.itemID]))
    let memo = "Retained memo"  // check-literals: allow test input
    let body = try MealMemoRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(now + 1),
      mealId: split.mealID.recordKey, installId: install.recordKey, build: 478,
      offsetMin: 540, memo: .init(value: memo))
    let raw = try APICodec.encoder().encode(body)
    let at = now + 2
    let items = try await storage.access { @Sendable store in
      try store.write { db, owner in
        try db.execute(
          sql: "INSERT INTO retained_changes VALUES (?, ?, 'mealMemo', ?, ?, 'unknown_kind')",
          arguments: [owner, body.op, raw, OriginalPhoto.digest(raw)])
        try store.restoreRetainedMealMemos(db, atMs: at)
        return try String.fetchAll(
          db, sql: "SELECT item_id FROM outbox_items WHERE account_id = ? AND op = ?",
          arguments: [owner, body.op])
      }
    }
    #expect(items == [second.itemID.recordKey])
  }

  @Test func archivedPlaceAndMemoCanBeRestoredToASplitMeal() async throws {
    let old = try openDatabase()
    let folder = try #require(old.recordsFolder?.deletingLastPathComponent())
    let files = SQLiteAccountFiles(folder: folder)
    let build = RecordBuild(version: "1", number: 478)
    let source = old.recordStorage(ticket: ticket, build: build)
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let original = try await take(source, first).mealID
    _ = try await take(source, second)
    let split = try await save(
      source, review(source, original), .split(selected: [second.itemID]))
    let received = try await queued(source, kinds: ["save", "arrange"])
    _ = try await source.changeMealPlace(
      mealID: split.mealID, shownDecisionID: nil, place: .home, atMs: now + 1)
    let memo = "Recovered memo"  // check-literals: allow test input
    try await setMemo(source, split.mealID, text: memo, time: now + 2)
    let pending = try await queued(source, kinds: ["place", "mealMemo"])

    try old.queue.close()
    try files.quarantine(at: recordDate(now + 3))
    let active = try #require(
      try files.create(
        build: 478, at: recordDate(now + 3),
        restoring: .init(ticket: ticket, subject: "fixture", email: "", signedInAt: .now))
        as? SQLiteAccountDatabase)
    let target = active.recordStorage(ticket: ticket, build: build)
    let epoch = UUID().recordKey
    try await target.acceptSyncHead(
      .init(
        owner: ticket.accountId, epoch: epoch, high: received.count, needPhotoIds: [], more: false))
    try await receive(target, received, epoch: epoch, after: 0)
    try await target.finishSyncRead(through: received.count, atMs: now + 4)
    _ = try await target.reconcile(try #require(try await target.recoveryBatches().first))
    #expect(try await target.recoveryBatches().isEmpty)
    #expect(try await review(target, split.mealID).memo == memo)
    #expect(
      try await queued(target, kinds: ["place", "mealMemo"]).map(\.body) == pending.map(\.body))
  }

  @Test func mergeMemoKeepsAnUnseenSourceAndClearsOnlyUnchangedSources() async throws {
    let storage = try openStorage()
    let first = try await take(storage, cap()).mealID
    let second = try await take(storage, cap(fixtureTime + 1_000), .init(mode: .new)).mealID
    let third = try await take(storage, cap(fixtureTime + 2_000), .init(mode: .new)).mealID
    let same = "Same"  // check-literals: allow test input
    let unseen = "Unseen"  // check-literals: allow test input
    let edited = "Edited"  // check-literals: allow test input
    for id in [first, second, third] {
      try await setMemo(storage, id, text: same, time: now - 1)
    }
    _ = try await save(
      storage, review(storage, second),
      .merge(with: .init(review(storage, first)), selectedPlace: nil))
    let open = try await storage.openMealMemo(second)
    var draft = RecordMealMemoDraftPayload(start: try #require(open.context))
    #expect(draft.text == [same, same].joined(separator: "\n"))
    draft.text = edited
    _ = try await save(
      storage, review(storage, second),
      .merge(with: .init(review(storage, third)), selectedPlace: nil))
    try await projectMemo(storage, meal: third, value: unseen, time: now + 1)
    #expect(
      try await storage.completeMealMemo(
        draft, expectedRevision: open.revision, atMs: now + 2, offsetMinutes: 540) == .saved)
    #expect(try await review(storage, second).memo == [edited, unseen].joined(separator: "\n"))
    try await storage.access { store in
      try store.read { db, _ in
        let firstMemo = try store.latestMealMemo(db, meal: first.recordKey)
        let thirdMemo = try store.latestMealMemo(db, meal: third.recordKey)
        #expect(firstMemo?.value == nil)
        #expect(thirdMemo?.value == unseen)
      }
    }
  }

  @Test(arguments: [false, true])
  func restartReconcilesAFixForOnlyTheSplittingDevice(userChose: Bool) async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 478)
    let storage = database.recordStorage(ticket: ticket, build: build)
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let meal = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let split = try await save(storage, review(storage, meal), .split(selected: [second.itemID]))
    if userChose {
      _ = try await storage.changeMealPlace(
        mealID: split.mealID, shownDecisionID: nil, place: .home, atMs: now + 1)
    }
    let lateRegion = "Late region"  // check-literals: allow test input
    let saved = try await storage.readRecordRows { db, owner in
      try #require(
        try String.fetchOne(
          db, sql: "SELECT save_id FROM items WHERE account_id = ? AND item_id = ?",
          arguments: [owner, second.itemID.recordKey]))
    }
    let fixedAt = now + 2
    try await storage.access { store in
      try store.write { db, _ in
        try store.insertLocation(
          db,
          .init(
            itemId: second.itemID.recordKey, op: rid(fixedAt).recordKey, saveId: saved,
            state: .fixed,
            position: .init(
              lat: 35, lon: 139, accuracyM: 5, measuredAt: recordDate(fixedAt),
              source: .device, reduced: false),
            region: .init(
              datasetYear: 2025, areaCode: "1", level: .town, originalName: lateRegion,
              label: lateRegion, dictionaryVersion: "1"), resolvedAt: recordDate(fixedAt)))
      }
    }
    let reopened = database.recordStorage(ticket: ticket, build: build)
    _ = try await reopened.recoverOnLaunch()
    _ = try await reopened.recoverOnLaunch()
    let review = try await review(reopened, split.mealID)
    guard case .decided(let decision, _) = review.place else {
      Issue.record("Expected a place after reopening")
      return
    }
    #expect(decision.kind == (userChose ? .home : .region))
    #expect(decision.region?.label == (userChose ? nil : lateRegion))
    let copies = try await reopened.readRecordRows { db, owner in
      try Int.fetchOne(
        db,
        sql: """
          SELECT count(*) FROM outbox WHERE account_id = ? AND meal_id = ? AND kind = 'place'
          """, arguments: [owner, split.mealID.recordKey])
    }
    #expect(copies == 1)
  }

  @Test(arguments: [false, true])
  func onlyTheSplittingDeviceEnqueuesTheLatePlace(locateFirst: Bool) async throws {
    let splitting = try openStorage()
    let peer = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let source = try await take(splitting, first).mealID
    _ = try await take(splitting, second)
    let seed = try await queued(splitting, kinds: ["save"])
    let epoch = UUID().recordKey
    try await peer.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    try await receive(peer, seed, epoch: epoch, after: 0)

    let split = try await save(
      splitting, review(splitting, source), .split(selected: [second.itemID]))
    let name = "Measured area"  // check-literals: allow test input
    let measured = recordDate(second.atMs + 1)
    let location = try #require(
      CaptureLocation(latitude: 35, longitude: 139, accuracy: 5, measuredAt: measured))
    var window = FixWindow(capturedAt: recordDate(second.atMs), recent: [])
    window.resume(at: recordDate(second.atMs))
    window.offer(location, receivedAt: measured)
    window.beginResolving(at: measured)
    _ = try await splitting.checkpointLocation(itemID: second.itemID, window: window)
    let area = Region(
      datasetYear: 2025, areaCode: "1", level: .town, originalName: name,
      label: name, dictionaryVersion: "1")
    let fix = try await splitting.finishLocation(
      itemID: second.itemID, status: .located(location, area), atMs: now + 1)
    #expect(fix == .applied)

    let entries = try await queued(splitting, kinds: ["arrange", "locate", "place"])
    let arrangement = try #require(entries.first { $0.kind == "arrange" })
    let locate = try #require(entries.first { $0.kind == "locate" })
    let places = try entries.filter { $0.kind == "place" }.map { entry in
      let body = try #require(entry.body)
      return (entry, try APICodec.decoder().decode(PlaceRecordBody.self, from: Data(body.utf8)))
    }
    let original = try #require(places.first { $0.1.decision.mealId == source.recordKey })
    let copy = try #require(places.first { $0.1.decision.mealId == split.mealID.recordKey })
    #expect(places.count == 2)
    #expect(copy.1.decision.origin == .auto)
    #expect(copy.1.decision.depth == 0)
    #expect(copy.1.decision.region?.label == name)
    #expect(copy.1.saveId == nil)
    let ordered =
      locateFirst ? [locate, original.0, arrangement] : [arrangement, locate, original.0]
    try await receive(peer, ordered, epoch: epoch, after: seed.count)
    _ = try await peer.recoverOnLaunch()
    #expect(try await queued(peer, kinds: ["place"]).isEmpty)
    try await receive(peer, [copy.0], epoch: epoch, after: seed.count + ordered.count)
    for (meal, expected) in [(source, original.1.decision), (split.mealID, copy.1.decision)] {
      let place = try await review(peer, meal).place
      guard case .decided(let decision, _) = place else {
        let issues = try await peer.readRecordRows { db, owner in
          try String.fetchAll(
            db,
            sql: "SELECT kind || ': ' || reason FROM inbox WHERE account_id = ? AND applied = 0",
            arguments: [owner])
        }
        Issue.record("Expected a synced location for \(meal); held changes: \(issues)")
        continue
      }
      #expect(decision.decisionId == expected.decisionId)
      #expect(decision.region?.label == name)
      #expect(decision.origin == .auto)
      #expect(recordMilliseconds(decision.selectedAt) == recordMilliseconds(expected.selectedAt))
    }
  }

  @Test func lateFixForEmptySourceOnlyQueuesTheSplitPlace() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let source = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let split = try await save(storage, review(storage, source), .split(selected: [second.itemID]))
    _ = try await storage.removeItem(first.itemID, request: req(now + 1))

    let measured = recordDate(second.atMs + 1)
    let location = try #require(
      CaptureLocation(latitude: 35, longitude: 139, accuracy: 5, measuredAt: measured))
    var window = FixWindow(capturedAt: recordDate(second.atMs), recent: [])
    window.resume(at: recordDate(second.atMs))
    window.offer(location, receivedAt: measured)
    window.beginResolving(at: measured)
    _ = try await storage.checkpointLocation(itemID: second.itemID, window: window)
    let name = "Measured area"  // check-literals: allow test input
    let area = Region(
      datasetYear: 2025, areaCode: "1", level: .town, originalName: name, label: name,
      dictionaryVersion: "1")
    #expect(
      try await storage.finishLocation(
        itemID: second.itemID, status: .located(location, area), atMs: now + 2) == .applied)

    let records = try await queued(storage, kinds: ["locate", "place"])
    let locate = try #require(records.first { $0.kind == "locate" })
    let fix = try APICodec.decoder().decode(
      LocateRecordBody.self, from: Data(#require(locate.body).utf8))
    #expect(fix.pairedPlaceId == nil)
    let places = try records.filter { $0.kind == "place" }.map {
      try APICodec.decoder().decode(PlaceRecordBody.self, from: Data(#require($0.body).utf8))
    }
    #expect(places.map(\.decision.mealId) == [split.mealID.recordKey])
    #expect(places.first?.decision.region?.label == name)
  }

  @Test func receivingRemovalPurgesClearedSplitMemo() async throws {
    let source = try openStorage()
    let peer = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let meal = try await take(source, first).mealID
    _ = try await take(source, second)
    let split = try await save(source, review(source, meal), .split(selected: [second.itemID]))
    let text = "Earlier memo"  // check-literals: allow test input
    try await setMemo(source, split.mealID, text: text, time: now)
    let initial = try await queued(source, kinds: ["save", "arrange", "mealMemo"])
    let epoch = UUID().recordKey
    try await peer.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    try await receive(peer, initial, epoch: epoch, after: 0)
    #expect(try await review(peer, split.mealID).memo == text)

    let removalRequest = req(now + 1)
    let confirmation = try #require(
      try await source.removalContext(second.itemID, request: removalRequest))
    _ = try await source.removeItem(
      second.itemID, request: removalRequest, expected: confirmation)
    let null = try #require(try await queued(source, kinds: ["mealMemo"]).last)
    let remove = try #require(try await queued(source, kinds: ["remove"]).first)
    try await receive(peer, [null, remove], epoch: epoch, after: initial.count)
    let earlier = try #require(initial.last)
    let history = try await peer.readRecordRows { db, owner -> (String, Data?) in
      let row = try #require(
        try Row.fetchOne(
          db, sql: "SELECT kind, raw FROM inbox WHERE account_id = ? AND op = ?",
          arguments: [owner, earlier.op]))
      return (row["kind"], row["raw"])
    }
    #expect(history.0 == "purged")
    #expect(history.1 == nil)
    #expect(
      try await peer.readRecordRows { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM meal_memos WHERE account_id = ? AND op = ?",
          arguments: [owner, earlier.op])
      } == 0)
  }

  @Test(arguments: [false, true])
  func arrangementRechecksPlaceAfterRemovalReachedServerFirst(removedOnPeer: Bool) async throws {
    let storage = try openStorage()
    let peer = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let destination = try await take(storage, first, .init(selectedPlace: .home)).mealID
    let source = try await take(storage, second, .init(mode: .new)).mealID
    let third = try cap(fixtureTime + 2_000)
    _ = try await take(storage, third)
    let seed = try await queued(storage, kinds: ["save", "place"])
    let choice = try #require(seed.first { $0.kind == "place" })
    let epoch = UUID().recordKey
    for device in [storage, peer] {
      try await device.acceptSyncHead(
        .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
      try await receive(device, seed, epoch: epoch, after: 0)
      try await device.finishSyncRead(through: seed.count, atMs: now)
    }
    _ = try await save(
      storage, review(storage, source),
      .move(selected: [second.itemID], to: .init(review(storage, destination))))
    let removing = removedOnPeer ? peer : storage
    _ = try await removing.removeItem(first.itemID, request: req(now + 1))
    let remove = try #require(try await queued(removing, kinds: ["remove"]).first)
    let arrange = try #require(try await queued(storage, kinds: ["arrange"]).first)
    try await receive(storage, [remove, arrange], epoch: epoch, after: seed.count)
    #expect(try await queued(storage, kinds: ["place"]) == [choice])
    let attempts = try await storage.syncOutbound(atMs: now + 10, excluding: [], readySaves: [])
    let batch = try #require(attempts.first)
    #expect(batch.operations.first?.op == choice.op)
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: now + 10)
    let originalSeq = try #require(seed.firstIndex(of: choice)) + 1
    try await storage.acceptSyncCommit(
      .init(
        owner: ticket.accountId, epoch: epoch, high: seed.count + 2,
        results: [
          .init(
            op: choice.op, result: .purged,
            entry: .init(seq: originalSeq, op: choice.op, kind: "purged", body: nil, digest: nil),
            photoId: nil)
        ]),
      request: request, atMs: now + 10)
    #expect(try await queued(storage, kinds: ["place"]).isEmpty)
    #expect(try await review(storage, destination).place.selection == nil)
  }

  @Test(arguments: [false, true])
  func mergeAndPeerEditsConvergeInEitherOrder(peerFirst: Bool) async throws {
    let merging = try openStorage()
    let editing = try openStorage()
    let first = try await take(merging, cap()).mealID
    let second = try await take(merging, cap(fixtureTime + 1_000), .init(mode: .new)).mealID
    let firstText = "First"  // check-literals: allow test input
    let secondText = "Second"  // check-literals: allow test input
    let revised = "Second, revised"  // check-literals: allow test input
    let area = "Other area"  // check-literals: allow test input
    _ = try await merging.changeMealPlace(
      mealID: first, shownDecisionID: nil, place: .home, atMs: now - 2)
    try await setMemo(merging, first, text: firstText, time: now - 1)
    try await setMemo(merging, second, text: secondText, time: now - 1)
    let initial = try await queued(merging, kinds: ["save", "place", "mealMemo"])
    let epoch = UUID().recordKey
    for device in [merging, editing] {
      try await device.acceptSyncHead(
        .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
      try await receive(device, initial, epoch: epoch, after: 0)
    }

    let source = try await review(merging, first)
    let target = try await review(merging, second)
    _ = try await save(merging, source, .merge(with: .init(target), selectedPlace: nil))
    let merge = try #require(try await queued(merging, kinds: ["arrange"]).last)
    let changedPlace = try await editing.changeMealPlace(
      mealID: second, shownDecisionID: nil, place: .region(region(area)), atMs: now + 2)
    try await setMemo(editing, second, text: revised, time: now + 2)
    let peerPlace = try #require(try await queued(editing, kinds: ["place"]).last)
    let peerMemo = try #require(try await queued(editing, kinds: ["mealMemo"]).last)
    let new = peerFirst ? [peerPlace, peerMemo, merge] : [merge, peerPlace, peerMemo]
    for device in [merging, editing] {
      try await receive(device, new, epoch: epoch, after: initial.count)
      let unified = try await review(device, first)
      #expect(unified.memo == [firstText, revised].joined(separator: "\n"))
      guard case .decided(let decision, _) = unified.place else {
        Issue.record("Expected the retained meal's place")
        continue
      }
      #expect(decision.kind == .home)
      let old = try await device.readRecordRows { db, owner in
        try String.fetchOne(
          db,
          sql: "SELECT label FROM place_decisions WHERE account_id = ? AND decision_id = ?",
          arguments: [owner, changedPlace.recordKey])
      }
      #expect(old == area)
      let day = try await device.daysSnapshot(req(now))
      let shown = day.days.flatMap(\.meals).first { $0.id == first }
      #expect(shown?.place == .home)
      #expect(shown?.memoExcerpt == [firstText, revised].joined(separator: " "))
    }
  }

  @Test func changedJoinedMemoMayBeShortenedAfterItsSizePreventsSaving() async throws {
    let storage = try openStorage()
    let first = try await take(storage, cap()).mealID
    let second = try await take(storage, cap(fixtureTime + 1_000), .init(mode: .new)).mealID
    let part = String(repeating: "a", count: 34_000)  // check-literals: allow test input
    try await setMemo(storage, first, text: part, time: now - 1)
    try await setMemo(storage, second, text: part, time: now - 1)
    _ = try await save(
      storage, review(storage, first),
      .merge(with: .init(review(storage, second)), selectedPlace: nil))
    let open = try await storage.openMealMemo(first)
    var draft = RecordMealMemoDraftPayload(start: try #require(open.context))
    let joined = [part, part].joined(separator: "\n")
    #expect(draft.text == joined)
    draft.text += "x"  // check-literals: allow test input
    let oversized = draft
    await #expect(throws: RecordEditError.operationTooLarge) {
      try await storage.completeMealMemo(
        oversized, expectedRevision: open.revision, atMs: now, offsetMinutes: 540)
    }
    #expect(try await review(storage, first).memo == joined)
    draft.text = part
    #expect(
      try await storage.completeMealMemo(
        draft, expectedRevision: open.revision, atMs: now, offsetMinutes: 540) == .saved)
    #expect(try await review(storage, first).memo == part)
  }

  @Test(arguments: [false, true])
  func mergeInheritsWithoutAskingAndOnlyCopiesIfNeeded(retainedHasHome: Bool) async throws {
    let storage = try openStorage()
    let first = try await take(storage, cap()).mealID
    let second = try await take(storage, cap(fixtureTime + 1_000), .init(mode: .new)).mealID
    if retainedHasHome {
      _ = try await storage.changeMealPlace(
        mealID: first, shownDecisionID: nil, place: .home, atMs: now - 2)
    }
    let other = try await storage.changeMealPlace(
      mealID: second, shownDecisionID: nil, place: .home, atMs: now - 1)
    let open = try await review(storage, first)
    let target = RecordArrangementMeal(try await review(storage, second))
    #expect(RecordArrangementMeal(open).placeCandidates(with: target).isEmpty)
    let before = try await queued(storage, kinds: ["place"])
    _ = try await save(storage, open, .merge(with: target, selectedPlace: nil))
    let after = try await queued(storage, kinds: ["place"])
    #expect(after.count == before.count + (retainedHasHome ? 0 : 1))
    guard case .decided(let decision, _) = try await review(storage, first).place else {
      Issue.record("Expected the home decision")
      return
    }
    #expect(decision.kind == .home)
    #expect(decision.mealId == first.recordKey)
    #expect(decision.decisionId != other.recordKey)
    #expect(decision.previousId == nil)
    #expect(decision.depth == 1)
  }

  @Test func selectedRegionIsAUserDecisionBasedOnTheRetainedMeal() async throws {
    let storage = try openStorage()
    let first = try await take(storage, cap()).mealID
    let second = try await take(storage, cap(fixtureTime + 1_000), .init(mode: .new)).mealID
    let area = "Region"  // check-literals: allow test input
    let home = try await storage.changeMealPlace(
      mealID: first, shownDecisionID: nil, place: .home, atMs: now - 2)
    _ = try await storage.changeMealPlace(
      mealID: second, shownDecisionID: nil, place: .region(region(area)), atMs: now - 1)
    let source = RecordArrangementMeal(try await review(storage, first))
    let target = RecordArrangementMeal(try await review(storage, second))
    let options = source.placeCandidates(with: target)
    #expect(options.map(\.mealID) == [first, second])
    #expect(options.map(\.kind) == [.home, .region])
    #expect(options.map(\.displayName) == [nil, area])
    let completion = try await storage.commitArrangement(
      from: source, action: .merge(with: target, selectedPlace: second), atMs: now)
    guard case .saved = completion,
      case .decided(let winner, _) = try await review(storage, first).place
    else {
      Issue.record("Expected a saved region choice")
      return
    }
    #expect(winner.origin == .user)
    #expect(winner.previousId == home.recordKey)
    #expect(winner.depth == 2)
    #expect(winner.region?.label == area)
  }

  private func region(_ label: String) -> PlaceRecordBodyDecisionRegion {
    .init(
      datasetYear: 2025, areaCode: "1", level: .town, originalName: label, label: label,
      dictionaryVersion: "1")
  }

  private func queued(_ storage: RecordStorage, kinds: [String]) async throws -> [ReceivedRecord] {
    try await storage.readRecordRows { db, owner in
      let keys = try arrangementKeys(kinds)
      return try Row.fetchAll(
        db,
        sql: """
          SELECT op, kind, body FROM outbox WHERE account_id = ?
            AND kind IN (SELECT value FROM json_each(?)) ORDER BY rowid
          """, arguments: [owner, keys]
      ).map { row in
        let bytes: Data = row["body"]
        return .init(
          seq: 0, op: row["op"], kind: row["kind"], body: String(decoding: bytes, as: UTF8.self),
          digest: OriginalPhoto.digest(bytes))
      }
    }
  }

  private func receive(
    _ storage: RecordStorage, _ records: [ReceivedRecord], epoch: String, after: Int
  ) async throws {
    for (index, record) in records.enumerated() {
      let seq = after + index + 1
      try await storage.receiveSyncPage(
        .init(
          owner: ticket.accountId, epoch: epoch, high: after + records.count,
          entries: [
            .init(
              seq: seq, op: record.op, kind: record.kind, body: record.body,
              digest: record.digest)
          ], more: index + 1 < records.count),
        through: after + records.count, atMs: now)
    }
  }

  private func review(_ storage: RecordStorage, _ meal: UUID) async throws -> RecordMealReview {
    try #require(try await storage.mealSnapshot(id: meal))
  }

  private func save(
    _ storage: RecordStorage, _ source: RecordMealReview, _ action: RecordArrangementAction
  ) async throws -> RecordArrangementSaved {
    let result = try await storage.commitArrangement(from: .init(source), action: action, atMs: now)
    guard case .saved(let value) = result else {
      Issue.record("Expected a saved arrangement, received \(result)")
      throw RecordStoreError.invalidSave
    }
    return value
  }

  private func setMemo(_ storage: RecordStorage, _ meal: UUID, text: String, time: Int64)
    async throws
  {
    let open = try await storage.openMealMemo(meal)
    var draft = RecordMealMemoDraftPayload(start: try #require(open.context))
    draft.text = text
    _ = try await storage.completeMealMemo(
      draft, expectedRevision: open.revision, atMs: time, offsetMinutes: 540)
  }

  private func projectMemo(
    _ storage: RecordStorage, meal: UUID, value: String?, time: Int64
  ) async throws {
    let body = MealMemoRecordBody(
      owner: ticket.accountId, op: try rid(time).recordKey, changedAt: recordDate(time),
      mealId: meal.recordKey, installId: install.recordKey, build: 478, offsetMin: 540,
      memo: .init(value: value))
    try await storage.access { store in
      try store.write { db, _ in try store.projectMealMemo(db, body) }
    }
  }
}
