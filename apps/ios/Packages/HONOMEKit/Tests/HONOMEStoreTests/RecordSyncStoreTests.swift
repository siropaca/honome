import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

@Suite("Record synchronization storage")
struct RecordSyncStoreTests {
  typealias Fixture = RecordStorageTests
}

extension RecordSyncStoreTests {
  /// Holds unreadable entries, rolls back a gap, and advances with a valid tombstone.
  @Test func receivesContiguousPagesAndPreservesUnreadableBytes() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let first = try Fixture.recordID().recordKey
    let second = try Fixture.recordID().recordKey
    let third = try Fixture.recordID().recordKey
    let item = try Fixture.recordID().recordKey
    let now = recordDate(1_800_000_000_000)
    let remove = RemoveRecordBody(
      owner: owner, op: third, changedAt: now, itemId: item, removedAt: now, photoId: nil)
    let raw = String(decoding: try APICodec.encoder().encode(remove), as: UTF8.self)
    let entries = [
      Self.syncEntry(1, first, "future", "{}"),
      Self.syncEntry(2, second, "save", "{"),
      Self.syncEntry(3, third, "remove", raw),
    ]
    try await storage.acceptSyncHead(
      .init(
        owner: owner, epoch: epoch, high: 3, needPhotoIds: [], more: false))
    await #expect(throws: RecordSyncError.invalidPage) {
      try await storage.receiveSyncPage(
        .init(owner: owner, epoch: epoch, high: 3, entries: [entries[0], entries[2]], more: false),
        through: 3)
    }
    #expect(try await storage.syncPosition().cursor == 0)
    try await storage.receiveSyncPage(
      .init(owner: owner, epoch: epoch, high: 3, entries: entries, more: false), through: 3)
    let position = try await storage.syncPosition()
    #expect(position.cursor == 3)
    #expect(position.anchor == third)
    let held = try await storage.read { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT raw FROM inbox WHERE account_id = ? AND applied = 0 ORDER BY seq",
        arguments: [owner])
    }
    #expect(held == [Data("{}".utf8), Data("{".utf8)])
    let removed = try await storage.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT op FROM removed_items WHERE account_id = ?", arguments: [owner])
    }
    #expect(removed == third)
  }

  /// Preserves the prior confirmed operations when consecutive restores interrupt comparison.
  @Test func repeatedlyResetSyncPreservesOriginalOperationAndSequence() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let removeID = try Fixture.recordID().recordKey
    let item = try Fixture.recordID().recordKey
    let now = recordDate(1_800_000_000_000)
    let removal = RemoveRecordBody(
      owner: owner, op: removeID, changedAt: now, itemId: item, removedAt: now, photoId: nil)
    let bytes = try APICodec.encoder().encode(removal)
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [Self.syncEntry(1, removeID, "remove", String(decoding: bytes, as: UTF8.self))],
        more: false), through: 1)
    try await storage.resetSync(epoch: epoch)
    let next = UUID().recordKey
    try await storage.resetSync(epoch: next)
    let position = try await storage.syncPosition()
    #expect(position.mode == .compare)
    #expect(position.epoch == next)
    #expect(position.cursor == 0)
    #expect(position.anchor == nil)
    let saved = try await storage.read { db, owner in
      try Row.fetchOne(
        db, sql: "SELECT body, replay_order FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [owner, removeID]
      )
      .map { ($0["body"] as Data, $0["replay_order"] as Int) }
    }
    #expect(saved?.0 == bytes)
    #expect(saved?.1 == 1)
  }

  /// Builds a wire entry without normalizing its JSON body.
  private static func syncEntry(
    _ seq: Int, _ op: String, _ kind: String, _ body: String
  ) -> RecordsChangesResponseEntriesItem {
    .init(seq: seq, op: op, kind: kind, body: body, digest: OriginalPhoto.digest(Data(body.utf8)))
  }
}

extension RecordSyncStoreTests {
  /// Retrieves only a fully matching original and rejects a reply for another epoch.
  @Test func syncOriginalRequiresHeadersAndMatchingBytes() async throws {
    let source = try Fixture.folder()
    let target = try Fixture.folder()
    defer {
      try? FileManager.default.removeItem(at: source)
      try? FileManager.default.removeItem(at: target)
    }
    let (_, sourceDB) = try Fixture.create(source)
    let (_, targetDB) = try Fixture.create(target)
    let ref = RecordBuild(version: "1", number: 478)
    let local = sourceDB.recordStorage(ticket: Fixture.ticket, build: ref)
    let incoming = targetDB.recordStorage(ticket: Fixture.ticket, build: ref)
    let bytes = try Fixture.jpeg()
    let capture = try Fixture.capture()
    _ = try await local.protect(bytes, capture: capture)
    let snapshot = try await local.recordSnapshot(
      .init(
        nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes, online: false,
        preview: .init(capture: capture, newMealID: Fixture.recordID())))
    let shown = try #require(snapshot.preview)
    let save = try await local.save(capture: capture, shown: shown, atMs: capture.atMs)
    let raw = try await local.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'save'",
        arguments: [owner])
    }
    let epoch = UUID().recordKey
    let owner = Fixture.ticket.accountId
    try await incoming.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await incoming.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [
          Self.syncEntry(
            1, save.recordKey, "save", String(decoding: try #require(raw), as: UTF8.self))
        ],
        more: false), through: 1)
    let original = try #require(try await incoming.syncDownloadCandidates().first)
    let corrupt = Data(repeating: 0, count: bytes.count)
    for (replyEpoch, content) in [(UUID().recordKey, bytes), (epoch, corrupt)] {
      let work = try #require(
        try await incoming.beginSyncDownload(original, epoch: epoch, atMs: capture.atMs))
      await #expect(throws: RecordStoreError.invalidOriginal) {
        try await incoming.finishSyncDownload(
          work,
          photo: .init(
            owner: owner, epoch: replyEpoch, photoID: capture.photoID.recordKey,
            saveID: save.recordKey, mediaType: "image/jpeg", byteCount: bytes.count, bytes: content)
        )
      }
      try await incoming.endSyncPhotoWork(work)
    }
    let work = try #require(
      try await incoming.beginSyncDownload(original, epoch: epoch, atMs: capture.atMs))
    try await incoming.finishSyncDownload(
      work,
      photo: .init(
        owner: owner, epoch: epoch, photoID: capture.photoID.recordKey,
        saveID: save.recordKey, mediaType: "image/jpeg", byteCount: bytes.count, bytes: bytes))
    let url = try await incoming.syncOriginalURL(photoID: capture.photoID)
    #expect(try Data(contentsOf: url) == bytes)
    #expect(try await incoming.syncDownloadCandidates().isEmpty)
  }
}

extension RecordSyncStoreTests {
  /// A commit reply must match the original bytes before counting a save as delivered.
  @Test func syncCommitReceiptKeepsCursorAndProtectsOriginalUntilVerified() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let capture = try Fixture.capture()
    let bytes = try Fixture.jpeg()
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    _ = try await storage.protect(bytes, capture: capture)
    let input = try RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes,
      online: false, preview: .init(capture: capture, newMealID: Fixture.recordID()))
    let before = try await storage.recordSnapshot(input)
    let shown = try #require(before.preview)
    let save = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs)
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let batch = try #require(
      try await storage.syncOutbound(atMs: capture.atMs, excluding: []).first)
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: capture.atMs)
    let wire = try #require(request.operations.first)
    #expect(wire.op == save.recordKey)
    #expect(try await storage.recordSnapshot(input).accountUnsentCount == 1)
    let wrong = Self.syncCommitReply(
      owner: owner, epoch: epoch, wire: wire, digest: String(repeating: "0", count: 64))
    await #expect(throws: RecordSyncError.invalidReply) {
      try await storage.acceptSyncCommit(wrong, request: request, atMs: capture.atMs)
    }
    #expect(try await storage.recordSnapshot(input).accountUnsentCount == 1)
    let original = try await storage.syncOriginalURL(photoID: capture.photoID)
    #expect(try Data(contentsOf: original) == bytes)
    let valid = Self.syncCommitReply(owner: owner, epoch: epoch, wire: wire, digest: wire.digest)
    try await storage.acceptSyncCommit(valid, request: request, atMs: capture.atMs)
    #expect(try await storage.syncPosition().cursor == 0)
    #expect(try await storage.recordSnapshot(input).accountUnsentCount == 0)
    let countBefore = try await storage.read { db, owner in
      try Int.fetchOne(
        db, sql: "SELECT count(*) FROM outbox WHERE account_id = ?", arguments: [owner])
    }
    #expect(countBefore == 1)
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [Self.syncEntry(1, wire.op, "save", wire.body)], more: false), through: 1)
    let countAfter = try await storage.read { db, owner in
      try Int.fetchOne(
        db, sql: "SELECT count(*) FROM outbox WHERE account_id = ?", arguments: [owner])
    }
    #expect(countAfter == 0)
    #expect(try await storage.syncPosition().cursor == 1)
  }

  /// Makes the wire receipt independently of the database's acknowledgment handling.
  private static func syncCommitReply(
    owner: String, epoch: String, wire: RecordsCommitRequestOperationsItem, digest: String
  ) -> RecordsCommitResponse {
    .init(
      owner: owner, epoch: epoch, high: 1,
      results: [
        .init(
          op: wire.op, result: .committed,
          entry: .init(
            seq: 1, op: wire.op, kind: wire.kind.rawValue, body: wire.body, digest: digest),
          photoId: nil)
      ])
  }
}

extension RecordSyncStoreTests {
  /// An error at cursor update must roll back materialization and the original inbox write.
  @Test func syncReceiveRollsBackBeforeCursorCommit() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let item = try Fixture.recordID().recordKey
    let op = try Fixture.recordID().recordKey
    let now = recordDate(1_800_000_000_000)
    let removal = RemoveRecordBody(
      owner: owner, op: op, changedAt: now, itemId: item, removedAt: now, photoId: nil)
    let raw = String(decoding: try APICodec.encoder().encode(removal), as: UTF8.self)
    let page = RecordsChangesResponse(
      owner: owner, epoch: epoch, high: 1,
      entries: [Self.syncEntry(1, op, "remove", raw)], more: false)
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER stop_sync_cursor BEFORE UPDATE OF cursor ON sync_state
          BEGIN SELECT RAISE(ABORT, 'interrupted cursor write'); END
          """)
    }
    await #expect(throws: DatabaseError.self) {
      try await storage.receiveSyncPage(page, through: 1)
    }
    let interrupted = try await storage.syncPosition()
    #expect(interrupted.cursor == 0)
    #expect(try await storage.syncStatus().removedItemIDs.isEmpty)
    #expect(
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM inbox WHERE account_id = ?", arguments: [owner])
      } == 0)
    try await storage.write { db, _ in try db.execute(sql: "DROP TRIGGER stop_sync_cursor") }
    try await storage.receiveSyncPage(page, through: 1)
    #expect(try await storage.syncPosition().cursor == 1)
    #expect(try await storage.syncStatus().removedItemIDs.map(\.recordKey) == [item])
  }

  /// Duplicate JSON keys cannot change an item's identity in only one decoder.
  @Test func syncDuplicatePropertyStaysInInboxWithoutApplication() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let item = try Fixture.recordID().recordKey
    let op = try Fixture.recordID().recordKey
    let now = recordDate(1_800_000_000_000)
    let removal = RemoveRecordBody(
      owner: owner, op: op, changedAt: now, itemId: item, removedAt: now, photoId: nil)
    let raw = String(decoding: try APICodec.encoder().encode(removal), as: UTF8.self)
    let duplicate = "{\"itemId\":\"\(item)\"," + raw.dropFirst()
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    let entry = Self.syncEntry(1, op, "remove", duplicate)
    try await storage.receiveSyncPage(
      .init(owner: owner, epoch: epoch, high: 1, entries: [entry], more: false), through: 1)
    #expect(try await storage.syncPosition().cursor == 1)
    let status = try await storage.syncStatus()
    #expect(status.heldCount == 1)
    #expect(status.removedItemIDs.isEmpty)
  }
}

extension RecordSyncStoreTests {
  /// An ISO parse and a SQLite timestamp may differ below a millisecond for the same decision.
  @Test func syncMatchesExistingPlaceAtWirePrecision() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let capture = try Fixture.capture()
    let meal = try Fixture.recordID()
    let time: Int64 = 1_798_195_200_001
    let draft = try await storage.protect(Fixture.jpeg(), capture: capture)
    _ = try await storage.selectPreviewPlace(
      itemID: capture.itemID, revision: draft.revision,
      place: .newShop(id: Fixture.recordID(), name: "Fixture Cafe"), surface: .preview)
    let read = RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: 0, online: false,
      preview: .init(capture: capture, newMealID: meal))
    let shown = try #require(try await storage.recordSnapshot(read).preview)
    _ = try await storage.save(capture: capture, shown: shown, atMs: time)
    let entries = try await storage.read { db, owner in
      try Row.fetchAll(
        db, sql: "SELECT op, kind, body FROM outbox WHERE account_id = ? ORDER BY kind DESC",
        arguments: [owner]
      ).enumerated().map { index, row in
        let bytes: Data = row["body"]
        return Self.syncEntry(
          index + 1, row["op"], row["kind"], String(decoding: bytes, as: UTF8.self))
      }
    }
    let epoch = UUID().recordKey
    let owner = Fixture.ticket.accountId
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 2, entries: entries, more: false), through: 2)
    let status = try await storage.syncStatus()
    #expect(status.heldCount == 0)
    #expect(status.unsentCount == 0)
  }
}

extension RecordSyncStoreTests {
  /// Replays a corrected deletion without consuming a restored save that comes first in the page.
  @Test(arguments: [true, false])
  func syncCorrectionRestoresOnlyTheSpecifiedRemoval(matching: Bool) async throws {
    let source = try Fixture.folder()
    let target = try Fixture.folder()
    defer {
      try? FileManager.default.removeItem(at: source)
      try? FileManager.default.removeItem(at: target)
    }
    let (_, sourceDB) = try Fixture.create(source)
    let (_, targetDB) = try Fixture.create(target)
    let ref = RecordBuild(version: "1", number: 478)
    let local = sourceDB.recordStorage(ticket: Fixture.ticket, build: ref)
    let incoming = targetDB.recordStorage(ticket: Fixture.ticket, build: ref)
    let owner = Fixture.ticket.accountId
    let capture = try Fixture.capture()
    let request = try RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: 0, online: false,
      preview: .init(capture: capture, newMealID: Fixture.recordID()))
    _ = try await local.protect(Fixture.jpeg(), capture: capture)
    let shown = try #require(try await local.recordSnapshot(request).preview)
    let save = try await local.save(capture: capture, shown: shown, atMs: capture.atMs)
    let raw = try #require(
      try await local.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [owner, save.recordKey])
      })
    let removal = try Fixture.recordID().recordKey
    let item = capture.itemID.recordKey
    let now = recordDate(capture.atMs)
    let oldEpoch = UUID().recordKey
    let old = RemoveRecordBody(
      owner: owner, op: removal, changedAt: now, itemId: item,
      removedAt: now, photoId: capture.photoID.recordKey)
    let oldBytes = try APICodec.encoder().encode(old)
    try await incoming.acceptSyncHead(
      .init(owner: owner, epoch: oldEpoch, high: 1, needPhotoIds: [], more: false))
    try await incoming.receiveSyncPage(
      .init(
        owner: owner, epoch: oldEpoch, high: 1,
        entries: [Self.syncEntry(1, removal, "remove", String(decoding: oldBytes, as: UTF8.self))],
        more: false), through: 1)
    let epoch = UUID().recordKey
    try await incoming.resetSync(epoch: epoch)
    let correctedOp = matching ? removal : try Fixture.recordID().recordKey
    let correction = VoidRemoveRecordBody(
      owner: owner, op: correctedOp, changedAt: now, itemId: item)
    let correctedBytes = try APICodec.encoder().encode(correction)
    let incomingEntries = [
      Self.syncEntry(1, save.recordKey, "save", String(decoding: raw, as: UTF8.self)),
      Self.syncEntry(
        2, correction.op, "voidRemove", String(decoding: correctedBytes, as: UTF8.self)),
    ]
    try await incoming.receiveSyncPage(
      .init(owner: owner, epoch: epoch, high: 2, entries: incomingEntries, more: false), through: 2)
    let status = try await incoming.syncStatus()
    #expect(status.removedItemIDs == (matching ? [] : [capture.itemID]))
    let shownItems = try await incoming.recordSnapshot(request).meal?.items.map(\.id) ?? []
    #expect(shownItems == (matching ? [capture.itemID] : []))
  }
}

extension RecordSyncStoreTests {
  /// A received terminal measurement resolves an earlier local proposal for the same saved item.
  @Test func syncReplacesCompetingLateLocation() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let capture = try Fixture.capture()
    let item = capture.itemID.recordKey
    let request = try RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: 0, online: false,
      preview: .init(capture: capture, newMealID: Fixture.recordID()))
    _ = try await storage.protect(Fixture.jpeg(), capture: capture)
    let shown = try #require(try await storage.recordSnapshot(request).preview)
    let save = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs).recordKey
    let at = capture.atMs + 12
    let local = try await storage.finishLocation(itemID: capture.itemID, status: .denied, atMs: at)
    #expect(local == .applied)
    let queued = try await storage.read { db, owner in
      try Row.fetchAll(
        db, sql: "SELECT op, kind, body FROM outbox WHERE account_id = ?", arguments: [owner]
      )
      .map { ($0["op"] as String, $0["kind"] as String, $0["body"] as Data) }
    }
    let original = try #require(queued.first(where: { $0.1 == "save" }))
    let losing = try #require(queued.first(where: { $0.1 == "locate" }))
    let op = try Fixture.recordID().recordKey
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let winner = LocateRecordBody(
      owner: owner, op: op, changedAt: recordDate(at), itemId: item, saveId: save,
      location: .init(
        itemId: item, op: op, saveId: save, state: .unavailable,
        position: nil, region: nil, resolvedAt: recordDate(at)), pairedPlaceId: nil)
    let winnerBytes = try APICodec.encoder().encode(winner)
    let entries = [
      Self.syncEntry(1, original.0, "save", String(decoding: original.2, as: UTF8.self)),
      Self.syncEntry(2, op, "locate", String(decoding: winnerBytes, as: UTF8.self)),
    ]
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(owner: owner, epoch: epoch, high: 2, entries: entries, more: false), through: 2)
    let states = try await storage.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT state FROM item_locations WHERE account_id = ? AND item_id = ? ORDER BY op = save_id DESC
          """, arguments: [owner, item])
    }
    #expect(states == ["pending", "unavailable"])
    #expect(try await storage.syncStatus().unsentCount == 0)
    let archived = try await storage.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM superseded WHERE account_id = ? AND op = ?",
        arguments: [owner, losing.0])
    }
    #expect(archived == losing.2)
  }
}
