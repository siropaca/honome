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
              WHEN OLD.seq = 2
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
      try await storage.retryUpdatedSyncDecoder()
      let meal = try #require(try await storage.mealSnapshot(id: uuid(first.membership.mealId)))
      #expect(meal.items.map(\.photoID) == [try uuid(first.photo.photoId)])
      #expect(try await storage.syncPosition().cursor == held.count)
      try await storage.read { (db, _) throws -> Void in
        #expect(
          try Int.fetchOne(db, sql: "SELECT decoder_version FROM sync_state")
            == writtenRecordDecoderVersion)
        #expect(
          try String.fetchAll(db, sql: "SELECT reason FROM inbox WHERE applied = 0 ORDER BY seq")
            == ["invalid_body", "unknown_kind"])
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

  private func attachment(to item: String) throws -> AttachRecordBody {
    let op = try rid().recordKey
    return try .init(
      owner: ticket.accountId, op: op, changedAt: time, itemId: item,
      photo: .init(
        at: nil, offsetMin: nil, zone: nil, clockSource: .unknown, wallTime: nil,
        photoId: rid().recordKey, sha256: String(repeating: "c", count: 64), byteCount: 16,
        mediaType: .imagePng, pixelW: 8, pixelH: 6, orientation: 1, saveId: op),
      source: .init(installId: sourceInstall, localId: nil),
      photoLocation: .init(state: .unavailable, position: nil, region: nil, resolvedAt: nil))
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
