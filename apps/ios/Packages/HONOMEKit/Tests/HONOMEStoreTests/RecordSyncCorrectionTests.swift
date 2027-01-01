import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

@Suite("Record correction reads")
struct RecordSyncCorrectionTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  /// Restores only corrected facts, even when place, save, roll and correction arrive separately.
  @Test(arguments: [false, true], [(false, false), (false, true), (true, false), (true, true)])
  func restoresShopCoordinatesAndRoll(split: Bool, state: (sharedShop: Bool, corrected: Bool))
    async throws
  {
    let (sharedShop, corrected) = state
    let source = try openStorage()
    let incoming = try openStorage()
    let position = CapturePosition(
      point: .init(lat: 12.345, lon: 98.765, accuracyM: 5), measuredAtMs: fixtureTime,
      source: .photo, reduced: false)
    let capture = try cap(position: position)
    let shop = try rid()
    _ = try await take(
      source, capture, .init(selectedPlace: .newShop(id: shop, name: "Fixture Shop")))
    let other = try cap(fixtureTime + 1_000)
    if sharedShop {
      _ = try await take(source, other, .init(selectedPlace: .shop(shop)))
    }
    let entries = try await source.read { db, account in
      try Row.fetchAll(
        db,
        sql: """
          SELECT op, kind, body FROM outbox WHERE account_id = ?
          ORDER BY enqueued_at, CASE kind WHEN 'place' THEN 0 ELSE 1 END
          """, arguments: [account]
      )
      .enumerated().map { offset, row in
        RecordSyncPerformanceTests.entry(offset + 1, row["op"], row["kind"], row["body"])
      }
    }
    let save = try #require(entries.first { $0.kind == "save" })
    let rollID = try rid().recordKey
    let now = recordDate(fixtureTime)
    let roll = RollRecordBody(
      owner: ticket.accountId, op: rollID, changedAt: now, photoId: capture.photoID.recordKey,
      saveId: save.op, installId: install.recordKey, state: .written,
      localId: "fixture-roll-receipt", cloudId: nil, finishedAt: now)
    let stream =
      entries + [
        RecordSyncPerformanceTests.entry(
          entries.count + 1, rollID, "roll", try APICodec.encoder().encode(roll))
      ]
    let removeID = try rid().recordKey
    let remove = RemoveRecordBody(
      owner: ticket.accountId, op: removeID, changedAt: now, itemId: capture.itemID.recordKey,
      removedAt: now, photoId: capture.photoID.recordKey)
    let correction = VoidRemoveRecordBody(
      owner: ticket.accountId, op: removeID, changedAt: now, itemId: capture.itemID.recordKey)
    let high = stream.count + 1
    let deletion = RecordSyncPerformanceTests.entry(
      high, removeID, "remove", try APICodec.encoder().encode(remove))
    let voided = RecordSyncPerformanceTests.entry(
      high, removeID, "voidRemove", try APICodec.encoder().encode(correction))

    let original = UUID().recordKey
    try await incoming.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: original, high: high, needPhotoIds: [], more: false))
    try await receive(incoming, original, high, stream)
    try await expectProjection(incoming, shop: shop, coordinates: true, roll: roll.localId)
    try await receive(incoming, original, high, [deletion])
    try await expectProjection(incoming, shop: shop, coordinates: sharedShop, roll: nil)
    try await expectRedaction(incoming, shopShared: sharedShop)

    let epoch = UUID().recordKey
    try await incoming.resetSync(epoch: epoch)
    let last = corrected ? voided : deletion
    if split {
      for entry in stream { try await receive(incoming, epoch, high, [entry]) }
      try await expectProjection(incoming, shop: shop, coordinates: sharedShop, roll: nil)
      try await expectRedaction(incoming, shopShared: sharedShop)
      #expect(try await incoming.syncStatus().removedItemIDs == [capture.itemID])
      #expect(try await incoming.nextSyncCorrectionRead() == nil)
      try await receive(incoming, epoch, high, [last])
    } else {
      try await receive(incoming, epoch, high, stream + [last])
    }

    var reread: [String] = []
    while let request = try await incoming.nextSyncCorrectionRead() {
      try #require(reread.count < stream.count)
      let entry = stream[request.through - 1]
      reread.append(entry.kind)
      #expect(request.anchor == (request.after == 0 ? nil : stream[request.after - 1].op))
      if entry.kind == "roll" {
        let wrongRoll = RollRecordBody(
          owner: roll.owner, op: roll.op, changedAt: roll.changedAt,
          photoId: other.photoID.recordKey,
          saveId: roll.saveId, installId: roll.installId, state: roll.state, localId: roll.localId,
          cloudId: nil, finishedAt: roll.finishedAt)
        let wrongEntry = RecordSyncPerformanceTests.entry(
          entry.seq, roll.op, "roll", try APICodec.encoder().encode(wrongRoll))
        await #expect(throws: RecordSyncError.invalidPage) {
          try await incoming.applySyncCorrectionRead(
            .init(
              owner: ticket.accountId, epoch: epoch, high: high, entries: [wrongEntry], more: false),
            request: request)
        }
      }
      try await incoming.applySyncCorrectionRead(
        .init(owner: ticket.accountId, epoch: epoch, high: high, entries: [entry], more: false),
        request: request)
    }
    let expected = corrected && split ? ["save"] + (sharedShop ? [] : ["place"]) + ["roll"] : []
    #expect(reread == expected)
    #expect(try await incoming.syncPosition().cursor == high)
    #expect(try await incoming.syncStatus().heldCount == 0)
    #expect(try await incoming.syncStatus().removedItemIDs == (corrected ? [] : [capture.itemID]))
    try await expectProjection(
      incoming, shop: shop, coordinates: corrected || sharedShop,
      roll: corrected ? roll.localId : nil)
    if !corrected { try await expectRedaction(incoming, shopShared: sharedShop) }
  }

  @Test(arguments: [false, true], [false, true])
  func upgradeRefetchesOnlyRedactedShopsUsedByArrangedMeals(merged: Bool, removed: Bool)
    async throws
  {
    let source = try openStorage()
    let incoming = try openStorage()
    let position = CapturePosition(
      point: .init(lat: 12.345, lon: 98.765, accuracyM: 5), measuredAtMs: fixtureTime,
      source: .photo, reduced: false)
    let shop = try rid()
    let unusedShop = try rid()
    let existingShop = try rid()
    let shopName = "Fixture Shop"  // check-literals: allow test input
    let destination = try await take(
      source, cap(position: position),
      .init(mode: .new, selectedPlace: .newShop(id: shop, name: shopName))
    ).mealID
    _ = try await take(
      source, cap(fixtureTime + 1, position: position),
      .init(mode: .new, selectedPlace: .newShop(id: unusedShop, name: shopName)))
    let existingCapture = try cap(fixtureTime + 2, position: position)
    _ = try await take(
      source, existingCapture,
      .init(mode: .new, selectedPlace: .newShop(id: existingShop, name: shopName)))
    let places = try await source.read { db, owner in
      try [shop, unusedShop, existingShop].enumerated().map { offset, id in
        let row = try #require(
          try Row.fetchOne(
            db,
            sql:
              "SELECT op, body FROM outbox WHERE account_id = ? AND kind = 'place' AND shop_id = ?",
            arguments: [owner, id.recordKey]))
        return RecordSyncPerformanceTests.entry(offset + 1, row["op"], "place", row["body"])
      }
    }
    let existingSave = try await source.read { db, owner in
      let row = try #require(
        try Row.fetchOne(
          db,
          sql: """
            SELECT b.op, b.body FROM outbox b JOIN outbox_items x USING (account_id, op)
            WHERE b.account_id = ? AND b.kind = 'save' AND x.item_id = ?
            """, arguments: [owner, existingCapture.itemID.recordKey]))
      return RecordSyncPerformanceTests.entry(4, row["op"], "save", row["body"])
    }

    let first = try cap(fixtureTime + 3)
    let moved = try cap(fixtureTime + 4)
    let origin = try await take(incoming, first, .init(mode: .new)).mealID
    _ = try await take(incoming, moved)
    let target = merged ? try rid() : destination
    let split = try SplitArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 5),
      from: origin.recordKey, itemId: moved.itemID.recordKey, to: target.recordKey,
      items: [moved.itemID.recordKey], pending: nil)
    let splitRaw = try APICodec.encoder().encode(split)
    var held = [(split.op, splitRaw)]
    if merged {
      let merge = try MergeArrangeRecordBody(
        owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 6),
        from: target.recordKey, itemId: moved.itemID.recordKey,
        other: destination.recordKey, earlier: target.recordKey)
      held.append((merge.op, try APICodec.encoder().encode(merge)))
    }
    let holds = held
    let high = 4 + holds.count
    let epoch = UUID().recordKey
    try await incoming.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
    try await receive(incoming, epoch, high, places + [existingSave])
    try await expectProjection(incoming, shop: shop, coordinates: false, roll: nil)
    try await expectProjection(incoming, shop: unusedShop, coordinates: false, roll: nil)
    try await expectProjection(incoming, shop: existingShop, coordinates: true, roll: nil)
    try await incoming.write { db, owner in
      for (offset, hold) in holds.enumerated() {
        try db.execute(
          sql: """
            INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
            VALUES (?, ?, ?, 'arrange', ?, ?, 'unknown_kind', 0)
            """, arguments: [owner, 5 + offset, hold.0, hold.1, OriginalPhoto.digest(hold.1)])
      }
      try db.execute(
        sql:
          "UPDATE sync_state SET decoder_version = 3, cursor = ?, anchor = ?, initial_done = 1 WHERE account_id = ?",
        arguments: [high, holds.last?.0, owner])
    }

    try await incoming.retryUpdatedSyncDecoder()
    let meal = try #require(try await incoming.mealSnapshot(id: target))
    guard case .decided(let choice, _) = meal.place else {
      Issue.record("The arranged meal lost its place")
      return
    }
    #expect(choice.shopId == shop.recordKey)
    let request = try #require(try await incoming.nextSyncCorrectionRead())
    #expect(request.through == 1)
    #expect(request.anchor == nil)
    if removed {
      _ = try await incoming.removeItem(moved.itemID, request: req(fixtureTime + 7))
    }
    try await incoming.applySyncCorrectionRead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, entries: [places[0]], more: false),
      request: request)
    try await expectProjection(incoming, shop: shop, coordinates: !removed, roll: nil)
    try await expectProjection(incoming, shop: unusedShop, coordinates: false, roll: nil)
    try await expectProjection(incoming, shop: existingShop, coordinates: true, roll: nil)
    #expect(try await incoming.nextSyncCorrectionRead() == nil)
    #expect(try await incoming.syncPosition().cursor == high)
  }

  /// Checks the query plans of the actual deletion, shop redaction and refetch statements.
  @Test func inboxUpdatesUseSpecificIndexes() async throws {
    let storage = try openStorage()
    let item = try rid().recordKey
    let photo = try rid()
    let shop = try rid().recordKey
    let place = try rid().recordKey
    let plans = try await storage.access { store in
      try store.write { db, account in
        try db.execute(
          sql: "INSERT INTO shops VALUES (?,?,?,?,?,NULL,1,2,5,?,'device',0)",
          arguments: [account, shop, "Fixture Shop", fixtureTime, place, fixtureTime])
        var updates: [String] = []
        db.trace { event in
          if event.description.hasPrefix("UPDATE inbox") {
            updates.append(event.expandedDescription)
          }
        }
        defer { db.trace(options: []) }
        try store.purgeRemovedInbox(db, item: item, photos: [photo])
        try store.pruneUnusedPlaces(db)
        try store.requestRedactedSyncShops(db)
        return try updates.flatMap { sql in
          try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] as String }
        }
      }
    }
    let keys = [
      ("inbox_by_item", "item_id"), ("inbox_by_suppressed_item", "suppressed_item_id"),
      ("inbox_by_photo", "photo_id"), ("inbox_by_precise_shop", "precise_shop_id"),
      ("inbox_by_redacted_shop", "redacted_shop_id"),
    ]
    for (index, column) in keys {
      #expect(plans.contains { $0.contains(index) && $0.contains("\(column)=?") }, "\(plans)")
    }
    #expect(plans.filter { $0.hasPrefix("SEARCH inbox") }.count == keys.count, "\(plans)")
  }

  /// Delivers one contiguous page with the original stream high-water mark.
  private func receive(
    _ storage: RecordStorage, _ epoch: String, _ high: Int, _ entries: [ReceivedRecord]
  ) async throws {
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: high, entries: entries,
        more: entries.last?.seq != high),
      through: high)
  }

  /// Checks the exact coordinates and receipt in the durable projection.
  private func expectProjection(
    _ storage: RecordStorage, shop: UUID, coordinates: Bool, roll: String?
  ) async throws {
    let projection = try await storage.read { db, account in
      let row = try Row.fetchOne(
        db, sql: "SELECT lat, lon FROM shops WHERE account_id = ? AND shop_id = ?",
        arguments: [account, shop.recordKey])
      let rolls = try String.fetchAll(
        db, sql: "SELECT local_id FROM roll_results WHERE account_id = ?", arguments: [account])
      return (row?["lat"] as Double?, row?["lon"] as Double?, rolls)
    }
    #expect(projection.0 == (coordinates ? 12.345 : nil))
    #expect(projection.1 == (coordinates ? 98.765 : nil))
    #expect(projection.2 == (roll.map { [$0] } ?? []))
  }

  /// Checks that correction bookkeeping contains neither the redacted bodies nor a roll digest.
  private func expectRedaction(_ storage: RecordStorage, shopShared: Bool) async throws {
    let bodies = try await storage.read { db, account in
      try Row.fetchAll(
        db,
        sql:
          "SELECT kind, raw, digest FROM inbox WHERE account_id = ? AND kind IN ('place', 'roll')",
        arguments: [account]
      ).map { ($0["kind"] as String, $0["raw"] as Data?, $0["digest"] as String?) }
    }
    #expect(bodies.contains { $0.0 == "roll" })
    for (kind, body, digest) in bodies {
      if kind == "roll" {
        #expect(body == nil)
        #expect(digest == nil)
      } else if !shopShared {
        #expect(body == nil)
      }
    }
  }
}
