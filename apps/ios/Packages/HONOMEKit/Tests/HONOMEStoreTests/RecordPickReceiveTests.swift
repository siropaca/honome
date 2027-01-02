import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

#if os(macOS)
  import Darwin
#endif

struct RecordPickReceiveTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private let epoch = UUID().recordKey
  private let sourceInstall = UUID().recordKey
  private let time = recordDate(fixtureTime)

  @Test(arguments: [false, true])
  func pairedPlaceAndPickConvergeInEitherOrder(placeFirst: Bool) async throws {
    let storage = try openStorage()
    let pair = try rid().recordKey
    let pick = try picked(pair: pair)
    let place = PlaceRecordBody(
      owner: pick.owner, op: pair, changedAt: time, saveId: pick.op,
      decision: .init(
        decisionId: pair, mealId: pick.membership.mealId, saveId: pick.op,
        kind: .home, shopId: nil, region: nil, origin: .user, surface: .preview,
        selectedAt: time, previousId: nil, depth: 1), shop: nil)
    let chosen = try picked(meal: pick.membership.mealId, chosen: true)
    let primary = try entry(pick, op: pick.op, kind: pick.kind, seq: placeFirst ? 2 : 1)
    let paired = try entry(place, op: place.op, kind: place.kind, seq: placeFirst ? 1 : 2)
    let added = try entry(chosen, op: chosen.op, kind: chosen.kind, seq: 3)
    try await begin(storage, high: 3)
    try await receive(storage, [placeFirst ? paired : primary], high: 3)
    #expect(try await storage.mealSnapshot(id: uuid(pick.membership.mealId)) == nil)
    try await receive(storage, [placeFirst ? primary : paired, added], high: 3)
    let meal = try #require(try await storage.mealSnapshot(id: uuid(pick.membership.mealId)))
    #expect(meal.place.selection == .home)
    #expect(
      Set(meal.items.map(\.id)) == Set(try [uuid(pick.item.itemId), uuid(chosen.item.itemId)]))
    let item = try #require(meal.items.first { $0.photoID?.recordKey == pick.photo.photoId })
    #expect(item.name == "Picked dish" && item.nameOp == pick.op)
    try await storage.read { (db, _) throws -> Void in
      let saved = try #require(
        try Row.fetchOne(
          db,
          sql: """
            SELECT i.install_id AS item_install, s.install_id AS photo_install, s.local_id,
              s.original_sha256, s.original_type, p.media_type,
              q.state AS local_state, m.counts_as_latest
            FROM items i JOIN memberships m USING (account_id, item_id)
            JOIN item_photos x USING (account_id, item_id) JOIN photos p USING (account_id, photo_id)
            JOIN photo_sources s USING (account_id, photo_id)
            JOIN local_photos q USING (account_id, photo_id)
            WHERE i.item_id = ?
            """, arguments: [chosen.item.itemId]))
      #expect(saved["item_install"] as String == chosen.item.installId)
      #expect(saved["photo_install"] as String == chosen.source.installId)
      #expect(saved["local_id"] as String == chosen.source.localId)
      #expect(saved["original_sha256"] as String == chosen.source.originalSha256)
      #expect(saved["original_type"] as String == chosen.source.originalType)
      #expect(saved["media_type"] as String == "image/png")
      #expect(saved["local_state"] as String == "awaiting")
      #expect(saved["counts_as_latest"] as Bool == false)
      #expect(
        try Bool.fetchOne(
          db, sql: "SELECT counts_as_latest FROM memberships WHERE item_id = ?",
          arguments: [pick.item.itemId]) == true)
    }
  }

  @Test(arguments: [false, true])
  func pickKeepsItemTimeAndReadsNoPhotoInstant(hasWallTime: Bool) async throws {
    let storage = try openStorage()
    let pick = try picked(hasWallTime: hasWallTime)
    try await begin(storage, high: 1)
    try await receive(storage, [entry(pick, op: pick.op, kind: pick.kind, seq: 1)], high: 1)
    try await storage.access { store in
      try store.read { (db, _) throws -> Void in
        let saved = try #require(
          try Row.fetchOne(
            db,
            sql: """
              SELECT i.at AS item_at, p.at AS photo_sort_at, p.wall_time, inbox.raw
              FROM items i JOIN item_photos x USING (account_id, item_id)
              JOIN photos p USING (account_id, photo_id)
              JOIN inbox ON inbox.account_id = i.account_id AND inbox.op = i.save_id
              WHERE i.account_id = ? AND i.item_id = ?
              """, arguments: [store.owner, pick.item.itemId]))
        #expect(saved["item_at"] as Int64 == recordMilliseconds(pick.item.at))
        #expect(saved["photo_sort_at"] as Int64 == recordMilliseconds(pick.item.at))
        #expect(saved["wall_time"] as String? == pick.photo.wallTime)
        #expect(try store.photoCapturedAt(db, photo: pick.photo.photoId) == nil)
        let raw: Data = saved["raw"]
        #expect(try APICodec.decoder().decode(PickRecordBody.self, from: raw).photo.at == nil)
      }
    }
  }

  @Test func pickStoresPositionWithTheItem() async throws {
    let storage = try openStorage()
    let pick = try picked()
    try await begin(storage, high: 1)
    try await receive(storage, [entry(pick, op: pick.op, kind: pick.kind, seq: 1)], high: 1)
    try await storage.read { (db, owner) throws -> Void in
      let location = try #require(
        try Row.fetchOne(
          db,
          sql: """
            SELECT state, source, lat, lon FROM item_locations
            WHERE account_id = ? AND item_id = ? AND save_id = ?
            """, arguments: [owner, pick.item.itemId, pick.op]))
      #expect(location["state"] as String == "fixed")
      #expect(location["source"] as String == "photo")
      #expect(location["lat"] as Double? == pick.location.position?.lat)
      #expect(location["lon"] as Double? == pick.location.position?.lon)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photo_locations") == 0)
    }
  }

  @Test(arguments: [false, true])
  func samePhotoOnTwoDevicesAndRepeatedItem(
    addedFirst: Bool
  ) async throws {
    let storage = try openStorage()
    let first = try picked()
    let second = try picked(meal: first.membership.mealId, chosen: true, source: UUID().recordKey)
    let conflicting = try picked(meal: first.membership.mealId, item: first.item.itemId)
    let inOrder = addedFirst ? [second, first, conflicting] : [first, second, conflicting]
    try await begin(storage, high: inOrder.count)
    for (index, pick) in inOrder.enumerated() {
      try await receive(
        storage, [entry(pick, op: pick.op, kind: pick.kind, seq: index + 1)], high: inOrder.count)
    }
    let meal = try #require(try await storage.mealSnapshot(id: uuid(first.membership.mealId)))
    #expect(
      Set(meal.items.map(\.id)) == Set(try [uuid(first.item.itemId), uuid(second.item.itemId)]))
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photos") == 2)
      #expect(try Int.fetchOne(db, sql: "SELECT count(DISTINCT sha256) FROM photos") == 1)
      #expect(
        try String.fetchOne(
          db, sql: "SELECT reason FROM inbox WHERE op = ?",
          arguments: [conflicting.op]) == "invalid_body")
    }
  }

  @Test(arguments: [false, true])
  func removedPickStaysRemovedInEitherOrder(removeFirst: Bool) async throws {
    let storage = try openStorage()
    let pick = try picked()
    let removal = try RemoveRecordBody(
      owner: pick.owner, op: rid().recordKey, changedAt: time,
      itemId: pick.item.itemId, removedAt: time, photoId: pick.photo.photoId)
    let creation = try entry(pick, op: pick.op, kind: pick.kind, seq: removeFirst ? 2 : 1)
    let deletion = try entry(removal, op: removal.op, kind: removal.kind, seq: removeFirst ? 1 : 2)
    try await begin(storage, high: 2)
    try await receive(storage, [removeFirst ? deletion : creation], high: 2)
    try await receive(storage, [removeFirst ? creation : deletion], high: 2)
    #expect(try await storage.mealSnapshot(id: uuid(pick.membership.mealId)) == nil)
    try await storage.read { (db, _) throws -> Void in
      #expect(
        try Bool.fetchOne(
          db, sql: "SELECT raw IS NULL AND applied = 1 FROM inbox WHERE op = ?",
          arguments: [pick.op]) == true)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_photos") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_edits") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photo_sources") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photo_locations") == 0)
    }
  }

  @Test func pickReceiptKeepsItsKindAndMatchesTheStreamWithoutRepeatingTheItem() async throws {
    let storage = try openStorage()
    let pick = try picked()
    let change = try entry(pick, op: pick.op, kind: pick.kind, seq: 1)
    let body = try #require(change.body)
    let digest = try #require(change.digest)
    try await begin(storage, high: 1)
    try await storage.access { store in
      try store.write { db, _ in
        var removals = SyncRemovals()
        try store.materializeSyncRecord(db, body: .pick(pick), seq: 1, removals: &removals)
        try store.enqueue(
          db, bytes: Data(body.utf8), op: pick.op, kind: pick.kind, save: pick.op,
          meal: pick.membership.mealId, atMs: fixtureTime, items: [pick.item.itemId])
      }
    }
    try await storage.acceptSyncCommit(
      .init(
        owner: pick.owner, epoch: epoch, high: 1,
        results: [
          .init(
            op: pick.op, result: .committed,
            entry: .init(seq: 1, op: pick.op, kind: pick.kind, body: body, digest: digest),
            photoId: nil)
        ]),
      request: .init(
        owner: pick.owner, epoch: epoch, recordFirst: true,
        operations: [
          .init(op: pick.op, kind: .pick, body: body, digest: digest)
        ]),
      atMs: fixtureTime)
    #expect(try await storage.syncPosition().cursor == 0)
    try await storage.read { (db, _) throws -> Void in
      #expect(try String.fetchOne(db, sql: "SELECT kind FROM inbox") == pick.kind)
    }
    let wrong = RecordsChangesResponseEntriesItem(
      seq: 1, op: pick.op, kind: "save", body: body, digest: digest)
    await #expect(throws: RecordSyncError.reset(epoch)) {
      try await receive(storage, [wrong], high: 1)
    }
    try await receive(storage, [change], high: 1)
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM items") == 1)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_photos") == 1)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_edits") == 1)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox") == 0)
      #expect(
        try Bool.fetchOne(db, sql: "SELECT applied = 1 AND reason IS NULL FROM inbox") == true)
    }
  }

  @Test(arguments: [false, true])
  func attachmentConvergesWithWritePairAndRemoval(removed: Bool) async throws {
    let written = try written()
    let meal = try uuid(written.membership.mealId)
    // Both items share an instant, so their IDs decide which one leads the pair.
    let companion = try picked(
      op: rid(fixtureTime + 1).recordKey, meal: meal.recordKey,
      item: rid(fixtureTime + 1).recordKey, chosen: true)
    let attach = try attachment(to: written.item.itemId)
    let pair = try PairArrangeRecordBody(
      owner: written.owner, op: rid(fixtureTime + 2).recordKey, changedAt: time,
      from: meal.recordKey, itemId: written.item.itemId,
      items: [written.item.itemId, companion.item.itemId], nameOp: nil, feelingOp: nil)
    let removal = try RemoveRecordBody(
      owner: written.owner, op: rid(fixtureTime + 3).recordKey, changedAt: time,
      itemId: written.item.itemId, removedAt: time, photoId: nil)
    let changes =
      try [
        entry(written, op: written.op, kind: written.kind, seq: 0),
        entry(attach, op: attach.op, kind: attach.kind, seq: 0),
        entry(pair, op: pair.op, kind: pair.kind, seq: 0),
      ] + (removed ? [entry(removal, op: removal.op, kind: removal.kind, seq: 0)] : [])
    let first = try entry(companion, op: companion.op, kind: companion.kind, seq: 1)
    for order in permutations(changes) {
      let storage = try openStorage()
      let high = order.count + 1
      try await begin(storage, high: high)
      try await receive(storage, [first], high: high)
      for (offset, change) in order.enumerated() {
        try await receive(
          storage,
          [
            .init(
              seq: offset + 2, op: change.op, kind: change.kind, body: change.body,
              digest: change.digest)
          ],
          high: high)
      }

      let request = req(fixtureTime + 4, sheet: meal)
      let snapshot = try await storage.arrangementPresentation(request)
      let item = try #require(snapshot.review?.items.first)
      let companionID = try uuid(companion.photo.photoId)
      let expected = removed ? [companionID] : [try uuid(attach.photo.photoId), companionID]
      #expect(snapshot.review?.items.count == 1)
      #expect(item.photos.map(\.photoID) == expected)
      #expect(item.members.count == (removed ? 1 : 2))
      #expect(snapshot.review?.appearances.first?.photo?.photoID == expected.first)
      #expect(snapshot.band.sheet?.items.first?.photos.map(\.photoID) == expected)
      #expect(snapshot.days.days.flatMap(\.meals).flatMap(\.items).first?.photoID == expected.first)
      try await storage.access { store in
        try store.read { (db, _) throws -> Void in
          #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM inbox WHERE applied = 0") == 0)
          #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_photos") == expected.count)
          #expect(
            try Int.fetchOne(db, sql: "SELECT count(*) FROM photo_locations") == (removed ? 0 : 1))
          let raw = try Data.fetchOne(
            db, sql: "SELECT raw FROM inbox WHERE op = ?", arguments: [attach.op])
          #expect((raw == nil) == removed)
          guard !removed else { return }
          #expect(item.atMs == recordMilliseconds(written.item.at))
          #expect(item.position == nil)
          #expect(try store.photoCapturedAt(db, photo: attach.photo.photoId) == nil)
          #expect(
            try Double.fetchOne(db, sql: "SELECT lat FROM photo_locations")
              == attach.photoLocation.position?.lat)
          #expect(
            try String.fetchOne(
              db, sql: "SELECT save_id FROM item_photos WHERE photo_id = ?",
              arguments: [attach.photo.photoId]) == attach.op)
        }
      }
    }
  }

  @Test(arguments: [false, true], [false, true])
  func twoAttachmentsOrderByServerSequenceAndMatchOwnReceipt(
    receiptFirst: Bool, recordFirst: Bool
  ) async throws {
    let storage = try openStorage()
    let written = try written()
    let item = written.item.itemId
    let meal = try uuid(written.membership.mealId)
    let localInstall = try await storage.read { db, _ in
      try #require(try String.fetchOne(db, sql: "SELECT install_id FROM install"))
    }
    let local = try attachment(to: item, source: localInstall, localID: "selected-asset")
    let remote = try attachment(to: item, source: sourceInstall, localID: "other-asset")
    let first = try entry(remote, op: remote.op, kind: remote.kind, seq: 2)
    let second = try entry(local, op: local.op, kind: local.kind, seq: 3)
    let body = try #require(second.body)
    let digest = try #require(second.digest)
    try await begin(storage, high: 3)
    try await receive(
      storage, [entry(written, op: written.op, kind: written.kind, seq: 1)], high: 3)
    try await storage.access { store in
      try store.write { db, owner in
        try store.receiveSyncAttach(db, local, seq: second.seq)
        try store.enqueue(
          db, bytes: Data(body.utf8), op: second.op, kind: second.kind, save: local.op,
          meal: meal.recordKey, atMs: fixtureTime, items: [item])
        if !recordFirst {
          try db.execute(
            sql: "UPDATE outbox SET repair = 1 WHERE account_id = ? AND op = ?",
            arguments: [owner, local.op])
        }
      }
    }

    if !receiptFirst { try await receive(storage, [first], high: 3) }
    try await storage.acceptSyncCommit(
      .init(
        owner: local.owner, epoch: epoch, high: 3,
        results: [
          .init(
            op: local.op, result: .committed,
            entry: .init(seq: 3, op: local.op, kind: local.kind, body: body, digest: digest),
            photoId: nil)
        ]),
      request: .init(
        owner: local.owner, epoch: epoch, recordFirst: recordFirst,
        operations: [.init(op: local.op, kind: .attach, body: body, digest: digest)]),
      atMs: fixtureTime)
    #expect(try await storage.syncPosition().cursor == (receiptFirst ? 1 : 2))
    let receipt = try await storage.read { db, _ in
      try String.fetchOne(db, sql: "SELECT kind FROM inbox WHERE seq = 3")
    }
    #expect(receipt == "attach")
    if receiptFirst { try await receive(storage, [first], high: 3) }
    let wrong = RecordsChangesResponseEntriesItem(
      seq: 3, op: local.op, kind: "pick", body: body, digest: digest)
    await #expect(throws: RecordSyncError.reset(epoch)) {
      try await receive(storage, [wrong], high: 3)
    }
    try await receive(storage, [second], high: 3)

    let review = try #require(try await storage.mealSnapshot(id: meal))
    let dish = try #require(review.items.first)
    let expected = try [uuid(remote.photo.photoId), uuid(local.photo.photoId)]
    #expect(dish.photos.map(\.photoID) == expected)
    #expect(dish.photos.map(\.isInCameraRoll) == [false, true])
    #expect(!dish.isGrouped)
    let library = Library(.notDetermined)
    let roll = try await RecordCameraRoll.current(storage: storage, library: library)
    #expect(try await roll.add(photoID: expected[0], intent: .automatic) == .unavailable)
    #expect(
      try await roll.add(photoID: expected[1], intent: .automatic)
        == .written(localID: "selected-asset"))
    #expect(await library.n == 0)

    // Results reference the photo operation even when both photos have the same item.
    let rollEntries = try [remote, local].enumerated().map { index, attached in
      let roll = try RollRecordBody(
        owner: attached.owner, op: rid(fixtureTime + 4).recordKey, changedAt: time,
        photoId: attached.photo.photoId, saveId: attached.op, installId: sourceInstall,
        state: index == 0 ? .written : .denied, localId: index == 0 ? "result-asset" : nil,
        cloudId: nil, finishedAt: time)
      return try entry(roll, op: roll.op, kind: roll.kind, seq: index + 4)
    }
    try await begin(storage, high: 5)
    try await receive(storage, rollEntries, high: 5)
    try await storage.finishSyncRead(through: 5, atMs: fixtureTime)
    try await storage.read { (db, _) throws -> Void in
      let rows = try Row.fetchAll(
        db,
        sql:
          "SELECT r.save_id, r.state FROM roll_results r JOIN item_photos p USING (account_id, photo_id, save_id) ORDER BY p.ordinal"
      )
      #expect(rows.map { $0["save_id"] as String } == [remote.op, local.op])
      #expect(rows.map { $0["state"] as String } == ["written", "denied"])
    }

    let shown = try #require(try await storage.removalConfirmation(for: .item(dish.id)))
    #expect(shown.items.first?.photos.map(\.isInCameraRoll) == [false, true])
    guard case .removed = try await storage.remove(shown, request: req(fixtureTime + 4)) else {
      Issue.record("Expected a removed item")
      return
    }
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photo_locations") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM roll_jobs") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM roll_results") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox WHERE kind = 'attach'") == 0)
      let deletion = try #require(
        try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE kind = 'remove'"))
      #expect(try APICodec.decoder().decode(RemoveRecordBody.self, from: deletion).photoId == nil)
    }
  }

  @Test func removedReceiptRetiresAQueuedAttachmentBeforeItsStreamEntry() async throws {
    let storage = try openStorage()
    let written = try written()
    let item = written.item.itemId
    let attach = try attachment(to: item)
    let meal = try uuid(written.membership.mealId)
    let removal = try RemoveRecordBody(
      owner: written.owner, op: rid(fixtureTime + 2).recordKey, changedAt: time,
      itemId: item, removedAt: time, photoId: nil)
    let attached = try entry(attach, op: attach.op, kind: attach.kind, seq: 2)
    let removed = try entry(removal, op: removal.op, kind: removal.kind, seq: 2)
    let attachRaw = try #require(attached.body)
    let attachDigest = try #require(attached.digest)
    try await begin(storage, high: 2)
    try await receive(
      storage, [entry(written, op: written.op, kind: written.kind, seq: 1)], high: 2)
    try await storage.access { store in
      try store.write { db, _ in
        try store.receiveSyncAttach(db, attach, seq: 2)
        try store.enqueue(
          db, bytes: Data(attachRaw.utf8), op: attach.op, kind: attach.kind, save: attach.op,
          meal: meal.recordKey, atMs: fixtureTime, items: [item])
      }
    }
    try await storage.acceptSyncCommit(
      .init(
        owner: attach.owner, epoch: epoch, high: 2,
        results: [
          .init(
            op: attach.op, result: .removed,
            entry: .init(
              seq: 2, op: removed.op, kind: removed.kind, body: removed.body, digest: removed.digest
            ),
            photoId: nil)
        ]),
      request: .init(
        owner: attach.owner, epoch: epoch, recordFirst: true,
        operations: [.init(op: attach.op, kind: .attach, body: attachRaw, digest: attachDigest)]),
      atMs: fixtureTime)
    #expect(try await storage.syncPosition().cursor == 1)
    #expect(try await storage.mealSnapshot(id: meal) == nil)
    try await receive(storage, [removed], high: 2)
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_photos") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photo_locations") == 0)
    }
  }

  @Test(arguments: [false, true])
  func emptyNameBecomesVisibleOnlyAfterItsPhoto(editFirst: Bool) async throws {
    let storage = try openStorage()
    let written = try written()
    let item = written.item.itemId
    let meal = try uuid(written.membership.mealId)
    let attach = try attachment(to: item)
    let edit = try EditRecordBody(
      owner: written.owner, op: rid(fixtureTime + 2).recordKey,
      changedAt: recordDate(fixtureTime + 2),
      itemId: item, installId: sourceInstall, build: 1178, offsetMin: 0,
      name: .init(value: nil), memo: .init(value: "Edited memo"), feeling: nil)
    let attachment = try entry(attach, op: attach.op, kind: attach.kind, seq: editFirst ? 3 : 2)
    let edited = try entry(edit, op: edit.op, kind: edit.kind, seq: editFirst ? 2 : 3)
    try await begin(storage, high: 3)
    try await receive(
      storage, [entry(written, op: written.op, kind: written.kind, seq: 1)], high: 3)
    try await receive(storage, [editFirst ? edited : attachment], high: 3)
    #expect(try await storage.mealSnapshot(id: meal)?.items.first?.name == written.name?.value)
    try await receive(storage, [editFirst ? attachment : edited], high: 3)
    let final = try #require(try await storage.mealSnapshot(id: meal)?.items.first)
    #expect(final.name == nil && final.memo == "Edited memo")
    #expect(final.photoID?.recordKey == attach.photo.photoId)
  }

  @Test func oneOfTwoAttachmentsArrivesWhileTheItemAuthorEditsItsName() async throws {
    let storage = try openStorage()
    let localInstall = try #require(try await storage.recordInstallID())
    let written = try written(source: localInstall.recordKey)
    let item = try uuid(written.item.itemId)
    let meal = try uuid(written.membership.mealId)
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let png = try fixture.encoded(.png, width: 8, height: 6)
    let first = try attachment(to: item.recordKey)
    let second = try attachment(to: item.recordKey, bytes: png)
    let firstID = try uuid(first.photo.photoId)
    let secondID = try uuid(second.photo.photoId)

    try await begin(storage, high: 3)
    try await receive(
      storage, [entry(written, op: written.op, kind: written.kind, seq: 1)], high: 3)
    #expect(try await storage.firstUploadPhotos().waitingElsewhere.isEmpty)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(item))
    draft.name = "Name in progress"
    draft.focus = .name
    let revision = try await storage.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime)

    try await receive(
      storage,
      [
        entry(first, op: first.op, kind: first.kind, seq: 2),
        entry(second, op: second.op, kind: second.kind, seq: 3),
      ], high: 3)
    let waiting = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(
      waiting, epoch: epoch, pending: [first.photo.photoId, second.photo.photoId])
    #expect(try await storage.firstUploadPhotos().waitingElsewhere == [firstID, secondID])
    #expect(try await storage.syncStatus().otherPhonePhotoCount == 2)
    try await storage.quietFirstUploadPhotos([firstID])
    #expect(try await storage.syncStatus().visibleOtherPhonePhotoCount == 1)

    let arrived = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(
      arrived, epoch: epoch, pending: [first.photo.photoId])
    let candidate = try #require(try await storage.syncDownloadCandidates().first)
    #expect(candidate.id == second.photo.photoId && candidate.saveID == second.op)
    let work = try #require(
      try await storage.beginSyncDownload(candidate, epoch: epoch, atMs: fixtureTime))
    try await storage.finishSyncDownload(
      work,
      photo: .init(
        owner: ticket.accountId, epoch: epoch, photoID: candidate.id, saveID: second.op,
        mediaType: candidate.original.mediaType, byteCount: png.count, bytes: png))
    let states = try await storage.firstUploadPhotos()
    #expect(states.waitingElsewhere == [firstID] && states.quietElsewhere == [firstID])
    #expect(states.lostHere.isEmpty)
    let status = try await storage.syncStatus()
    #expect(status.otherPhonePhotoCount == 1 && status.visibleOtherPhonePhotoCount == 0)
    #expect(try await storage.itemEditDraft(item)?.payload == draft)
    #expect(
      try await storage.completeItemEdit(
        draft, expectedRevision: revision, unnamedLabel: "Unnamed", atMs: fixtureTime + 1,
        offsetMinutes: 0) == .saved)
    let displayed = try #require(try await storage.mealSnapshot(id: meal)?.items.first)
    #expect(displayed.name == draft.name)
    #expect(displayed.photos.map(\.photoID) == [firstID, secondID])
  }

  @Test(arguments: [false, true], [false, true])
  func attachmentAuthorCanProveLossAfterCommitOrRestart(restart: Bool, missing: Bool) async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 1178)
    let before = database.recordStorage(ticket: ticket, build: build)
    let localInstall = try #require(try await before.recordInstallID())
    let written = try written()
    let item = written.item.itemId
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let png = try fixture.encoded(.png, width: 8, height: 6)
    let local = try attachment(to: item, source: localInstall.recordKey, bytes: png)
    let remote = try attachment(to: item)
    let localID = try uuid(local.photo.photoId)
    let remoteID = try uuid(remote.photo.photoId)
    let first = try entry(local, op: local.op, kind: local.kind, seq: 2)
    let second = try entry(remote, op: remote.op, kind: remote.kind, seq: 3)
    let raw = try #require(first.body)
    try await begin(before, high: 3)
    try await receive(before, [entry(written, op: written.op, kind: written.kind, seq: 1)], high: 3)
    let (original, proof, remoteProof) = try await before.access { store in
      let files = PickedPhotoFiles(root: store.root, owner: store.ownerID)
      let original = files.original(localID)
      try DurableRecordFiles.directory(original.deletingLastPathComponent())
      try png.write(to: original)
      try store.write { db, owner in
        try store.receiveSyncAttach(db, local, seq: nil)
        try store.enqueue(
          db, bytes: Data(raw.utf8), op: local.op, kind: local.kind, save: local.op,
          meal: written.membership.mealId, atMs: fixtureTime, items: [item])
        try db.execute(
          sql: """
            UPDATE local_photos SET path = ?, needs_upload = 1, state = 'available'
            WHERE account_id = ? AND photo_id = ?
            """,
          arguments: [
            store.originalRelativePath(original, in: store.root), owner, local.photo.photoId,
          ])
      }
      let proof = store.captureUploadProof(local.photo.photoId)
      #expect(!FileManager.default.fileExists(atPath: proof.path))
      if !restart { try store.rememberPendingPhotoUploads([localID]) }
      return (original, proof, store.captureUploadProof(remote.photo.photoId))
    }
    let storage: RecordStorage
    if restart {
      let stale = proof.deletingLastPathComponent().appending(path: UUID().recordKey)
      try DurableRecordFiles.directory(stale.deletingLastPathComponent())
      try Data().write(to: stale)
      await before.stopPreviewWork()
      let root = try #require(database.recordsFolder).deletingLastPathComponent()
      try database.queue.close()
      let files = SQLiteAccountFiles(folder: root)
      guard case .ready(let reopened) = try files.openExisting(),
        let reopened = reopened as? SQLiteAccountDatabase
      else { throw RecordStoreError.unavailable }
      storage = reopened.recordStorage(ticket: ticket, build: build)
      _ = try await storage.recoverOnLaunch()
      #expect(!FileManager.default.fileExists(atPath: stale.path))
    } else {
      storage = before
    }
    #expect(FileManager.default.fileExists(atPath: proof.path))
    #expect(FileManager.default.fileExists(atPath: original.path))
    try await receive(storage, [first, second], high: 3)
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(
      check, epoch: epoch, pending: [local.photo.photoId, remote.photo.photoId])
    #expect(try await storage.firstUploadPhotos().waitingElsewhere == [remoteID])
    #expect(try await storage.syncStatus().otherPhonePhotoCount == 1)
    #expect(!FileManager.default.fileExists(atPath: remoteProof.path))

    if missing {
      try FileManager.default.removeItem(at: original)
    } else {
      // A metadata mismatch blocks upload but does not prove the PNG was lost.
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE photos SET pixel_w = pixel_w + 1 WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, local.photo.photoId])
      }
    }
    #expect(try await storage.firstUploadPhotos().lostHere.isEmpty)
    let outbound = try await storage.syncOutbound(atMs: fixtureTime, excluding: [])
    let prepare = try #require(outbound.compactMap(\.prepare).first)
    #expect(prepare.photoId == local.photo.photoId && prepare.saveId == local.op)
    let (work, file) = try #require(try await storage.beginSyncUpload(prepare, atMs: fixtureTime))
    #expect(file == nil)
    try await storage.noteUnrecoverableSyncUpload(work)
    #expect(try await storage.firstUploadPhotos().lostHere.isEmpty)
    try await storage.endSyncPhotoWork(work)
    let result = try await storage.firstUploadPhotos()
    #expect(result.waitingElsewhere == [remoteID] && result.lostHere == (missing ? [localID] : []))
    #expect(
      try await storage.mealSnapshot(id: uuid(written.membership.mealId))?.items.first?.name
        == written.name?.value)
  }

  @Test func epochChangeRequeuesPhotosHeldByAnOlderDecoderWithoutTheirOriginals() async throws {
    let storage = try openStorage()
    let pick = try picked()
    let attach = try attachment(to: pick.item.itemId)
    let held = try [
      entry(attach, op: attach.op, kind: attach.kind, seq: 1),
      entry(pick, op: pick.op, kind: pick.kind, seq: 2),
    ]
    try await begin(storage, high: 2)
    try await storage.write { db, owner in
      for entry in held {
        let raw = entry.body.map { Data($0.utf8) }
        try db.execute(
          sql: """
            INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
            VALUES (?, ?, ?, ?, ?, ?, 'unknown_kind', 0)
            """, arguments: [owner, entry.seq, entry.op, entry.kind, raw, entry.digest])
      }
      try db.execute(
        sql: "UPDATE sync_state SET cursor = 2, anchor = ? WHERE account_id = ?",
        arguments: [pick.op, owner])
    }
    let replacement = UUID().recordKey
    try await storage.resetSync(epoch: replacement)
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
    let first = try #require(
      try await storage.syncOutbound(atMs: fixtureTime, excluding: []).first)
    let request = try await storage.beginSyncCommit(first, epoch: replacement, atMs: fixtureTime)
    #expect(request.recordFirst == true)
    #expect(request.operations.first?.body == held[1].body)
    #expect(first.prepare == nil)
    let item = try #require(
      try await storage.mealSnapshot(id: uuid(pick.membership.mealId))?.items.first)
    #expect(
      item.photos.map(\.photoID) == (try [uuid(pick.photo.photoId), uuid(attach.photo.photoId)]))
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM retained_changes") == 0)
      #expect(
        try Int.fetchOne(db, sql: "SELECT count(*) FROM local_photos WHERE needs_upload = 1") == 0)
      #expect(
        try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE op = ?", arguments: [attach.op])
          == held[0].body.map { Data($0.utf8) })
    }
  }

  #if os(macOS)
    @Test func replayOf1177HoldsUsesSequenceAndRollsBackOnInterruption() async throws {
      let first = try picked(op: rid(fixtureTime + 1).recordKey)
      let rejected = try picked(op: rid(fixtureTime).recordKey, item: first.item.itemId)
      let attach = try attachment(to: first.item.itemId)
      let record = PhotoRecord(attach)
      #expect(record.op == attach.op && record.saveID == attach.photo.saveId)
      #expect(record.itemID == attach.itemId && record.installID == attach.source.installId)
      let held = try [
        entry(first, op: first.op, kind: first.kind, seq: 1),
        entry(rejected, op: rejected.op, kind: rejected.kind, seq: 2),
        entry(attach, op: attach.op, kind: attach.kind, seq: 3),
      ]
      let folder = workspace.directory
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let files = SQLiteAccountFiles(folder: folder)
      let legacy = try SQLiteAccountDatabase.connect(path: files.file.path)
      _ = try SQLiteAccountDatabase.make(
        queue: legacy, build: 1177, at: time,
        restoring: .init(ticket: ticket, subject: "fixture", email: "", signedInAt: time),
        through: "v9")
      let epoch = epoch
      try await legacy.write { db in
        // Build 1177 assigned unknown_kind, retained the original bytes and advanced its cursor.
        for entry in held {
          try db.execute(
            sql: """
              INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
              VALUES (?, ?, ?, ?, ?, ?, 'unknown_kind', 0)
              """,
            arguments: [
              ticket.accountId, entry.seq, entry.op, entry.kind, entry.body.map { Data($0.utf8) },
              entry.digest,
            ])
        }
        try db.execute(
          sql: """
            INSERT INTO sync_state (account_id, epoch, cursor, anchor, decoder_version)
            VALUES (?, ?, ?, ?, ?)
            """,
          arguments: [ticket.accountId, epoch, held.count, attach.op, writtenRecordDecoderVersion])
      }
      try legacy.close()
      _ = try await #require(processExitsWith: .exitCode(77)) { [folder = folder as URL] in
        let child = try Self.openReplayStorage(folder)
        try await child.write { db, _ in
          db.add(
            function: DatabaseFunction("interrupt_replay", argumentCount: 0) { _ in
              Darwin._exit(77)
            })
          try db.execute(
            sql: """
              CREATE TEMP TRIGGER interrupt_pick_replay BEFORE UPDATE OF applied ON inbox
              WHEN OLD.seq = 3
              BEGIN SELECT interrupt_replay(); END
              """)
        }
        try await child.retryUpdatedSyncDecoder()
      }
      let storage = try Self.openReplayStorage(folder)
      try await storage.read { (db, _) throws -> Void in
        #expect(try Int.fetchOne(db, sql: "SELECT decoder_version FROM sync_state") == 5)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM items") == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photos") == 0)
        #expect(
          try Data.fetchAll(db, sql: "SELECT raw FROM inbox ORDER BY seq")
            == held.compactMap { $0.body.map { Data($0.utf8) } })
        #expect(
          try String.fetchAll(db, sql: "SELECT reason FROM inbox ORDER BY seq")
            == Array(repeating: "unknown_kind", count: held.count))
      }
      try await storage.retryUpdatedSyncDecoder()
      try await storage.write { db, _ in
        try db.execute(
          sql: """
            CREATE TEMP TRIGGER reject_second_replay BEFORE UPDATE OF applied ON inbox
            BEGIN SELECT RAISE(ABORT, 'Unexpected second replay'); END
            """)
      }
      try await storage.retryUpdatedSyncDecoder()
      let meal = try #require(try await storage.mealSnapshot(id: uuid(first.membership.mealId)))
      #expect(meal.items.map(\.photoID) == [try uuid(first.photo.photoId)])
      #expect(
        meal.items.first?.photos.map(\.photoID)
          == (try [uuid(first.photo.photoId), uuid(attach.photo.photoId)]))
      #expect(try await storage.syncPosition().cursor == held.count)
      try await storage.read { (db, _) throws -> Void in
        #expect(
          try Int.fetchOne(db, sql: "SELECT decoder_version FROM sync_state")
            == 6)
        #expect(
          try String.fetchAll(db, sql: "SELECT reason FROM inbox WHERE applied = 0 ORDER BY seq")
            == ["invalid_body"])
        #expect(
          try Data.fetchAll(db, sql: "SELECT raw FROM inbox ORDER BY seq")
            == held.compactMap { $0.body.map { Data($0.utf8) } })
      }
    }

    private static func openReplayStorage(_ folder: URL) throws -> RecordStorage {
      guard case .ready(let database) = try SQLiteAccountFiles(folder: folder).openExisting(),
        let sqlite = database as? SQLiteAccountDatabase
      else { throw RecordStoreError.unavailable }
      return sqlite.recordStorage(ticket: ticket, build: .init(version: "1", number: 1178))
    }
  #endif

  private func picked(
    op: String? = nil, meal: String? = nil, item: String? = nil, pair: String? = nil,
    chosen: Bool = false, source: String? = nil, hasWallTime: Bool = false
  ) throws -> PickRecordBody {
    let op = try op ?? rid().recordKey
    let meal = try meal ?? rid().recordKey
    let item = try item ?? rid().recordKey
    let wallTime = hasWallTime ? "2027-01-15T17:00:00" : nil
    return try .init(
      owner: ticket.accountId, op: op, changedAt: time,
      item: .init(
        at: time, offsetMin: hasWallTime ? nil : 540, zone: nil,
        clockSource: hasWallTime ? .exif : .opened, wallTime: wallTime,
        itemId: item, saveId: op, savedAt: time, appVersion: "1", build: 1178,
        installId: install.recordKey),
      name: chosen ? nil : .init(value: "Picked dish"),
      photo: .init(
        at: nil, offsetMin: nil, zone: nil, clockSource: hasWallTime ? .exif : .unknown,
        wallTime: wallTime,
        photoId: rid().recordKey, sha256: String(repeating: "a", count: 64), byteCount: 16,
        mediaType: .imagePng, pixelW: 8, pixelH: 6, orientation: 1, saveId: op),
      source: .init(
        installId: source ?? sourceInstall, localId: "asset",
        originalSha256: String(repeating: "b", count: 64), originalType: "public.png"),
      pairedPlaceId: pair,
      location: .init(
        state: .fixed,
        position: .init(lat: 1, lon: 2, accuracyM: nil, measuredAt: nil, reduced: false),
        region: nil, resolvedAt: time, itemId: item, op: op, saveId: op),
      membership: .init(
        itemId: item, op: op, mealId: meal, saveId: op, action: chosen ? .add : .new,
        basis: chosen ? .chosen : .automatic, rule: 4, dayKey: nil,
        shownDecisionId: pair, choice: pair == nil ? .automatic : .selected,
        decidedAt: time, countsAsLatest: !chosen))
  }

  private func written(source: String? = nil) throws -> WriteRecordBody {
    let op = try rid().recordKey
    let meal = try rid().recordKey
    let item = try rid().recordKey
    return .init(
      owner: ticket.accountId, op: op, changedAt: time, saveId: op,
      item: .init(
        at: time, offsetMin: 0, zone: nil, clockSource: .opened, wallTime: nil, itemId: item,
        saveId: op, savedAt: time, appVersion: "1", build: 1177, installId: source ?? sourceInstall),
      name: .init(value: "Written dish"),
      membership: .init(
        itemId: item, op: op, mealId: meal, saveId: op, action: .new, basis: .automatic,
        rule: 3, dayKey: nil, shownDecisionId: nil, choice: .automatic, decidedAt: time),
      location: .init(
        itemId: item, op: op, saveId: op, state: .unavailable, position: nil,
        region: nil, resolvedAt: time),
      pairedPlaceId: nil, shownDecision: nil, shownShop: nil)
  }

  private func attachment(
    to item: String, source: String? = nil, localID: String? = nil, bytes: Data? = nil
  ) throws -> AttachRecordBody {
    let op = try rid().recordKey
    return try .init(
      owner: ticket.accountId, op: op, changedAt: time, itemId: item,
      photo: .init(
        at: nil, offsetMin: nil, zone: nil, clockSource: .unknown, wallTime: nil,
        photoId: rid().recordKey,
        sha256: bytes.map(OriginalPhoto.digest) ?? String(repeating: "c", count: 64),
        byteCount: bytes?.count ?? 16,
        mediaType: .imagePng, pixelW: 8, pixelH: 6, orientation: 1, saveId: op),
      source: .init(installId: source ?? sourceInstall, localId: localID),
      photoLocation: .init(
        state: .fixed,
        position: .init(lat: 0.5, lon: 0.5, accuracyM: nil, measuredAt: nil, reduced: false),
        region: nil, resolvedAt: time))
  }

  private func permutations<T>(_ values: [T]) -> [[T]] {
    guard !values.isEmpty else { return [[]] }
    return values.indices.flatMap { index in
      var remaining = values
      let first = remaining.remove(at: index)
      return permutations(remaining).map { [first] + $0 }
    }
  }

  private func uuid(_ key: String) throws -> UUID { try #require(UUID(uuidString: key)) }

  private func begin(_ storage: RecordStorage, high: Int) async throws {
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
  }

  private func entry(
    _ body: some Encodable, op: String, kind: String, seq: Int
  ) throws -> RecordsChangesResponseEntriesItem {
    let raw = try APICodec.encoder().encode(body)
    return .init(
      seq: seq, op: op, kind: kind, body: String(decoding: raw, as: UTF8.self),
      digest: OriginalPhoto.digest(raw))
  }

  private func receive(
    _ storage: RecordStorage, _ entries: [RecordsChangesResponseEntriesItem], high: Int
  ) async throws {
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: high, entries: entries,
        more: entries.last?.seq != high),
      through: high, atMs: fixtureTime)
  }
}
