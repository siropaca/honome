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
