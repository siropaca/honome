import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import Synchronization
import Testing

@testable import HONOMEStore

private actor OriginalVerificationPause {
  private var started = false
  private var observer: CheckedContinuation<Void, Never>?
  private var verification: CheckedContinuation<Void, Never>?

  /// Waits until the first file check has captured its result.
  func waitForVerification() async {
    if started { return }
    await withCheckedContinuation { observer = $0 }
  }

  /// Holds only the first result while the fixture performs a concurrent write.
  func pauseFirstResult() async {
    guard !started else { return }
    started = true
    await withCheckedContinuation { continuation in
      verification = continuation
      observer?.resume()
      observer = nil
    }
  }

  /// Releases the first result, letting that task reenter the storage actor.
  func resume() {
    verification?.resume()
    verification = nil
  }
}

@Suite("Record synchronization storage")
struct RecordSyncStoreTests {
  typealias Fixture = RecordStorageTests
}

extension RecordSyncStoreTests {
  /// Reads logout counts without requiring a photo folder, while enforcing the same session.
  @Test func signOutSummaryCanReadRowsWithoutAnOriginalFolder() async throws {
    let ticket = Fixture.ticket
    let account = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "fixture@example.invalid", signedInAt: .now)
    let database = try SQLiteAccountDatabase.inMemory(restoring: account)
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 1))
    let summary = try await storage.recordSignOutSummary()
    #expect(summary.unsentCount == 0 && !summary.hasDraft)
    try database.saveSignOut(generation: ticket.generation + 1, at: .now)
    await #expect(throws: RecordStoreError.wrongSession) {
      try await storage.recordSignOutSummary()
    }
  }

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
  @Test(arguments: [nil, ""] as [String?])
  func anUnrecordedLegacyPathStillFindsAnOriginalButCannotShowAMissingFile(path: String?)
    async throws
  {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let capture = try Fixture.capture()
    let bytes = try Fixture.jpeg()
    _ = try await storage.protect(bytes, capture: capture)
    let input = try RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes,
      online: false, preview: .init(capture: capture, newMealID: Fixture.recordID()))
    let shown = try #require(try await storage.recordSnapshot(input).preview)
    _ = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs)
    await storage.stopPreviewWork()
    let original = try await storage.originalURL(for: capture)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE local_photos SET path = ? WHERE account_id = ? AND photo_id = ?",
        arguments: [path, owner, capture.photoID.recordKey])
    }
    #expect(try await storage.syncOriginalURL(photoID: capture.photoID) == original)
    try FileManager.default.removeItem(at: original)
    await #expect(throws: RecordStoreError.invalidOriginal) {
      try await storage.syncOriginalURL(photoID: capture.photoID)
    }
  }

  /// Retrieves only a fully matching original and rejects a reply for another epoch.
  @Test(arguments: [false, true])
  func syncOriginalRequiresHeadersAndMatchingBytes(alternate: Bool) async throws {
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
    let protectedSummary = try await local.recordSignOutSummary()
    #expect(protectedSummary.hasDraft)
    #expect(protectedSummary.unsentCount == 0)
    let snapshot = try await local.recordSnapshot(
      .init(
        nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes, online: false,
        preview: .init(capture: capture, newMealID: Fixture.recordID())))
    let shown = try #require(snapshot.preview)
    let save = try await local.save(capture: capture, shown: shown, atMs: capture.atMs)
    let savedSummary = try await local.recordSignOutSummary()
    #expect(!savedSummary.hasDraft)
    #expect(savedSummary.unsentCount == 1)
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
    let read = RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes, online: true,
      mealID: shown.mealID)
    let withoutPhoto = try await incoming.recordSnapshot(read)
    let original = try #require(try await incoming.syncDownloadCandidates().first)
    let destination =
      if alternate {
        try await incoming.access { store in
          let path = "picked/\(store.owner)/\(UUID().recordKey).original"
          try store.write { db, owner in
            try db.execute(
              sql: "UPDATE local_photos SET path = ? WHERE account_id = ? AND photo_id = ?",
              arguments: [path, owner, capture.photoID.recordKey])
          }
          return store.root.appending(path: path)
        }
      } else { try await incoming.receivedOriginalURL(photoID: capture.photoID) }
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
    let old = try #require(
      try await incoming.beginSyncDownload(original, epoch: epoch, atMs: capture.atMs))
    let work = try #require(
      try await incoming.beginSyncDownload(original, epoch: epoch, atMs: capture.atMs))
    await #expect(throws: RecordSyncError.sessionChanged) {
      try await incoming.finishSyncDownload(
        old,
        photo: .init(
          owner: owner, epoch: epoch, photoID: capture.photoID.recordKey,
          saveID: save.recordKey, mediaType: "image/jpeg", byteCount: bytes.count, bytes: bytes))
    }
    try await incoming.finishSyncDownload(
      work,
      photo: .init(
        owner: owner, epoch: epoch, photoID: capture.photoID.recordKey,
        saveID: save.recordKey, mediaType: "image/jpeg", byteCount: bytes.count, bytes: bytes))
    let url = try await incoming.syncOriginalURL(photoID: capture.photoID)
    #expect(url.path == destination.path)
    #expect(try Data(contentsOf: url) == bytes)
    let withPhoto = try await incoming.recordSnapshot(read)
    #expect(withoutPhoto.meal != withPhoto.meal)
    #expect(withoutPhoto.sheet != withPhoto.sheet)
    #expect(try await incoming.syncDownloadCandidates().isEmpty)
    let removeID = try Fixture.recordID().recordKey
    let removal = RemoveRecordBody(
      owner: owner, op: removeID, changedAt: recordDate(capture.atMs),
      itemId: capture.itemID.recordKey, removedAt: recordDate(capture.atMs),
      photoId: capture.photoID.recordKey)
    let removalBody = String(decoding: try APICodec.encoder().encode(removal), as: UTF8.self)
    try await incoming.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 2,
        entries: [Self.syncEntry(2, removeID, "remove", removalBody)], more: false), through: 2)
    #expect(!FileManager.default.fileExists(atPath: url.path))
  }
}

extension RecordSyncStoreTests {
  /// A commit reply must match the original bytes before counting a save as delivered.
  @Test func syncCommitReceiptKeepsCursorAndProtectsOriginalUntilVerified() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let backupChanges = Mutex<[(URL, Bool)]>([])
    let storage = RecordStorage(
      database: database, ticket: Fixture.ticket, build: .init(version: "1", number: 478),
      setSyncBackupExclusion: { url, excluded in
        backupChanges.withLock { $0.append((url, excluded)) }
      })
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
    let relocated = try await relocateOriginal(storage, capture: capture)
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
    #expect(original == relocated)
    #expect(try Data(contentsOf: original) == bytes)
    #expect(backupChanges.withLock { $0.isEmpty })
    try await storage.acceptSyncCommit(
      .init(
        owner: owner, epoch: epoch, high: 0,
        results: [
          .init(op: wire.op, result: .needPhoto, entry: nil, photoId: capture.photoID.recordKey)
        ]), request: request, atMs: capture.atMs)
    #expect(try Data(contentsOf: original) == bytes)
    #expect(backupChanges.withLock { $0.isEmpty })
    #expect(try await storage.syncStatus().unsentCount == 1)
    let protected = try await storage.read { db, owner in
      try Bool.fetchOne(
        db, sql: "SELECT needs_upload FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, capture.photoID.recordKey])
    }
    #expect(protected == true)
    let valid = Self.syncCommitReply(owner: owner, epoch: epoch, wire: wire, digest: wire.digest)
    try await storage.acceptSyncCommit(valid, request: request, atMs: capture.atMs)
    #expect(backupChanges.withLock { $0.isEmpty })
    #expect(try await storage.syncPosition().cursor == 0)
    #expect(try await storage.recordSnapshot(input).accountUnsentCount == 1)
    let countBefore = try await storage.read { db, owner in
      try Int.fetchOne(
        db, sql: "SELECT count(*) FROM outbox WHERE account_id = ?", arguments: [owner])
    }
    #expect(countBefore == 1)
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [Self.syncEntry(1, wire.op, "save", wire.body)], more: false), through: 1,
      atMs: capture.atMs)
    let repair = try #require(
      try await storage.syncOutbound(atMs: capture.atMs, excluding: []).first)
    let prepare = try #require(repair.prepare)
    let (upload, uploadURL) = try #require(
      try await storage.beginSyncUpload(prepare, atMs: capture.atMs))
    #expect(uploadURL == relocated)
    try await storage.endSyncPhotoWork(upload)
    let verify = try await storage.beginSyncCommit(repair, epoch: epoch, atMs: capture.atMs)
    try await storage.acceptSyncCommit(valid, request: verify, atMs: capture.atMs)
    #expect(backupChanges.withLock { $0.contains(where: { $0.0 == original && $0.1 }) })
    #expect(try await storage.recordSnapshot(input).accountUnsentCount == 0)
    let countAfter = try await storage.read { db, owner in
      try Int.fetchOne(
        db, sql: "SELECT count(*) FROM outbox WHERE account_id = ?", arguments: [owner])
    }
    #expect(countAfter == 0)
    #expect(try await storage.syncPosition().cursor == 1)
  }

  /// Retries backup exclusion if cancellation follows materialization and cursor advancement.
  @Test func syncRetriesBackupExclusionAfterCancellation() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let build = RecordBuild(version: "1", number: 478)
    let staging = database.recordStorage(ticket: Fixture.ticket, build: build)
    let at = try Fixture.capture().atMs
    let saved = try await Self.queuedSyncSave(staging, at: at)
    await staging.stopPreviewWork()

    let changes = Mutex<[Bool]>([])
    let pause = OriginalVerificationPause()
    let storage = RecordStorage(
      database: database, ticket: Fixture.ticket, build: build,
      verifySyncOriginalFiles: { paths, photo in
        let result = await RecordStorage.verifyOriginalFiles(paths, original: photo)
        await pause.pauseFirstResult()
        return result
      },
      setSyncBackupExclusion: { _, excluded in changes.withLock { $0.append(excluded) } })
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    let page = RecordsChangesResponse(
      owner: owner, epoch: epoch, high: 1,
      entries: [Self.syncEntry(1, saved.op, "save", saved.body)], more: false)
    try await storage.receiveSyncPage(page, through: 1, atMs: at)
    let batch = try #require(try await storage.syncOutbound(atMs: at, excluding: []).first)
    let verify = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: at)
    let wire = try #require(verify.operations.first)
    let result = Self.syncCommitReply(owner: owner, epoch: epoch, wire: wire, digest: wire.digest)
    let receive = Task { try await storage.acceptSyncCommit(result, request: verify, atMs: at) }
    await pause.waitForVerification()
    receive.cancel()
    await pause.resume()
    _ = try? await receive.value
    #expect(try await storage.syncPosition().cursor == 1)
    #expect(changes.withLock { $0.isEmpty })
    try await storage.finishSyncRead(through: 1, atMs: at)
    #expect(changes.withLock { $0 == [true] })
  }

  /// A missing-file result cannot invalidate an original published after verification began.
  @Test func syncReadDoesNotMarkACompletedDownloadCorrupt() async throws {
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
    let pause = OriginalVerificationPause()
    let incoming = RecordStorage(
      database: targetDB, ticket: Fixture.ticket, build: ref,
      verifySyncOriginalFiles: { paths, original in
        let result = await RecordStorage.verifyOriginalFiles(paths, original: original)
        await pause.pauseFirstResult()
        return result
      })
    let at = try Fixture.capture().atMs
    let saved = try await Self.queuedSyncSave(local, at: at)
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    try await incoming.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await incoming.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [
          Self.syncEntry(1, saved.op, "save", saved.body)
        ], more: false), through: 1)
    let photo = try #require(try await incoming.syncDownloadCandidates().first)
    let photoID = try #require(UUID(uuidString: photo.id))
    let localFile = try await local.syncOriginalURL(photoID: photoID)
    let bytes = try Data(contentsOf: localFile)
    let work = try #require(try await incoming.beginSyncDownload(photo, epoch: epoch, atMs: at))
    let read = Task { try await incoming.syncOriginalURL(photoID: photoID) }
    await pause.waitForVerification()
    do {
      try await incoming.finishSyncDownload(
        work,
        photo: .init(
          owner: owner, epoch: epoch, photoID: photo.id, saveID: saved.op,
          mediaType: photo.original.mediaType, byteCount: bytes.count, bytes: bytes))
    } catch {
      await pause.resume()
      _ = try? await read.value
      throw error
    }
    await pause.resume()
    let received = try await read.value
    #expect(try Data(contentsOf: received) == bytes)
    #expect(try await incoming.syncDownloadCandidates().isEmpty)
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
    #expect(status.unsentCount == 1)
  }
}

extension RecordSyncStoreTests {
  /// Replays a corrected deletion without consuming a restored save that comes first in the page.
  @Test(arguments: (0..<8))
  func syncCorrectionRestoresOnlyTheSpecifiedRemoval(_ scenario: Int) async throws {
    let matching = scenario & 1 == 0
    let saveFirst = scenario & 2 == 0
    let split = scenario & 4 != 0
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
    let saved = Self.syncEntry(
      saveFirst ? 1 : 2, save.recordKey, "save", String(decoding: raw, as: UTF8.self))
    let voided = Self.syncEntry(
      saveFirst ? 2 : 1, correction.op, "voidRemove",
      String(decoding: correctedBytes, as: UTF8.self))
    let entries = [saved, voided].sorted { $0.seq < $1.seq }
    let pages = split ? entries.map { [$0] } : [entries]
    for (index, page) in pages.enumerated() {
      try await incoming.receiveSyncPage(
        .init(owner: owner, epoch: epoch, high: 2, entries: page, more: index + 1 < pages.count),
        through: 2)
      if split, saveFirst, index == 0 {
        let bytes = try await incoming.read { db, account in
          try Data.fetchOne(
            db, sql: "SELECT raw FROM inbox WHERE account_id = ? AND op = ?",
            arguments: [account, saved.op])
        }
        #expect(bytes == nil)
        #expect(try await incoming.recordSnapshot(request).meal == nil)
      }
    }
    if matching && split && saveFirst {
      let correctionRead = try #require(try await incoming.nextSyncCorrectionRead())
      #expect(correctionRead.after == 0)
      #expect(correctionRead.anchor == nil)
      #expect(correctionRead.through == saved.seq)
      let corrupted = Self.syncEntry(saved.seq, saved.op, "save", "{}")
      await #expect(throws: RecordSyncError.invalidPage) {
        try await incoming.applySyncCorrectionRead(
          .init(owner: owner, epoch: epoch, high: 2, entries: [corrupted], more: false),
          request: correctionRead)
      }
      try await incoming.applySyncCorrectionRead(
        .init(owner: owner, epoch: epoch, high: 2, entries: [saved], more: false),
        request: correctionRead)
    }
    #expect(try await incoming.nextSyncCorrectionRead() == nil)
    #expect(try await incoming.syncPosition().cursor == 2)
    #expect(
      try await incoming.syncDownloadCandidates().map(\.id)
        == (matching ? [capture.photoID.recordKey] : []))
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
    #expect(try await storage.syncStatus().unsentCount == 1)
    let archived = try await storage.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM superseded WHERE account_id = ? AND op = ?",
        arguments: [owner, losing.0])
    }
    #expect(archived == losing.2)
  }
}

extension RecordSyncStoreTests {
  /// Keeps a committed prefix when the next chunk fails and allows that suffix to be read again.
  @Test func syncInterruptionBetweenChunksKeepsCursorAndRowsTogether() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let entries = try (1...24).map { sequence in
      Self.syncEntry(sequence, try Fixture.recordID().recordKey, "future", "{}")
    }
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 24, needPhotoIds: [], more: false))
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER interrupt_chunk BEFORE UPDATE OF cursor ON sync_state
          WHEN NEW.cursor > 16 BEGIN SELECT raise(ABORT, 'fixture interruption'); END
          """)
    }
    await #expect(throws: DatabaseError.self) {
      try await storage.receiveSyncPage(
        .init(owner: owner, epoch: epoch, high: 24, entries: entries, more: false), through: 24)
    }
    #expect(try await storage.syncPosition().cursor == 16)
    #expect(try await storage.syncPosition().anchor == entries[15].op)
    #expect(try await storage.syncStatus().heldCount == 16)
    try await storage.write { db, _ in try db.execute(sql: "DROP TRIGGER interrupt_chunk") }
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 24, entries: Array(entries.dropFirst(16)), more: false),
      through: 24)
    #expect(try await storage.syncPosition().cursor == 24)
    #expect(try await storage.syncStatus().heldCount == 24)
  }

  /// Applies a tombstone before a subsequently received save can re-create the removed item.
  @Test func syncDoesNotMaterializeADeletedItem() async throws {
    let source = try Fixture.folder()
    let target = try Fixture.folder()
    defer {
      try? FileManager.default.removeItem(at: source)
      try? FileManager.default.removeItem(at: target)
    }
    let (_, originDB) = try Fixture.create(source)
    let (_, targetDB) = try Fixture.create(target)
    let build = RecordBuild(version: "1", number: 478)
    let origin = originDB.recordStorage(ticket: Fixture.ticket, build: build)
    let receiver = targetDB.recordStorage(ticket: Fixture.ticket, build: build)
    let capture = try Fixture.capture()
    _ = try await origin.protect(Fixture.jpeg(), capture: capture)
    let request = try RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: 0, online: false,
      preview: .init(capture: capture, newMealID: Fixture.recordID()))
    let shown = try #require(try await origin.recordSnapshot(request).preview)
    let saved = try await origin.save(capture: capture, shown: shown, atMs: capture.atMs).recordKey
    let body = try #require(
      try await origin.read { db, _ in
        try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE op = ?", arguments: [saved])
      })
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let op = try Fixture.recordID().recordKey
    let now = recordDate(capture.atMs)
    let remove = RemoveRecordBody(
      owner: owner, op: op, changedAt: now,
      itemId: capture.itemID.recordKey, removedAt: now, photoId: capture.photoID.recordKey)
    let raw = try APICodec.encoder().encode(remove)
    try await receiver.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await receiver.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 2,
        entries: [
          Self.syncEntry(1, op, "remove", String(decoding: raw, as: UTF8.self)),
          Self.syncEntry(2, saved, "save", String(decoding: body, as: UTF8.self)),
        ], more: false), through: 2)
    let representation = try await receiver.read { db, owner in
      try Row.fetchOne(
        db,
        sql: """
          SELECT raw, applied, EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ?) AS live
          FROM inbox WHERE account_id = ? AND op = ?
          """, arguments: [owner, capture.itemID.recordKey, owner, saved]
      )
      .map { (raw: $0["raw"] as Data?, applied: $0["applied"] as Bool, live: $0["live"] as Bool) }
    }
    let row = try #require(representation)
    #expect(row.applied)
    #expect(!row.live)
    #expect(row.raw == nil)
    #expect(try await receiver.syncDownloadCandidates().isEmpty)
  }
}

extension RecordSyncStoreTests {
  /// Schedules previously confirmed saves in their server sequence before any new captures.
  @Test func syncReplayUsesFormerServerOrder() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let at = try Fixture.capture().atMs
    let first = try await Self.queuedSyncSave(storage, at: at)
    let second = try await Self.queuedSyncSave(storage, at: at + 10_000)
    let initial = [
      Self.syncEntry(1, second.op, "save", second.body),
      Self.syncEntry(2, first.op, "save", first.body),
    ]
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(owner: owner, epoch: epoch, high: 2, entries: initial, more: false), through: 2)
    try await storage.resetSync(epoch: UUID().recordKey)
    let new = try await Self.queuedSyncSave(storage, at: at + 20_000)
    try await storage.finishSyncRead(through: 0, atMs: at + 30_000)
    let replayTime = at + 40_000
    var seen: Set<String> = []
    for id in [second.op, first.op, new.op] {
      let batch = try #require(
        try await storage.syncOutbound(atMs: replayTime, excluding: seen).first)
      #expect(batch.operations.first?.op == id)
      seen.formUnion(batch.operations.map(\.op))
    }
  }

  /// Restores a redacted automatic region without changing its automatic precedence.
  @Test func syncRestoredAutomaticRegionHasDepthZero() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Fixture.create(folder)
    let storage = database.recordStorage(
      ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let next = UUID().recordKey
    let at = try Fixture.capture().atMs
    let fixtureName = "Fixture"
    let region = Region(
      datasetYear: 2025, areaCode: "00000", level: .municipality,
      originalName: fixtureName, label: fixtureName, dictionaryVersion: "fixture")
    let saved = try await Self.queuedSyncSave(storage, at: at, region: region)
    let queued = try #require(
      try await storage.read { db, owner in
        try Row.fetchOne(
          db, sql: "SELECT op, body FROM outbox WHERE account_id = ? AND kind = 'place'",
          arguments: [owner]
        ).map { (op: $0["op"] as String, body: $0["body"] as Data) }
      })
    let place = queued.op
    let original = String(decoding: queued.body, as: UTF8.self)
    let saveEntry = Self.syncEntry(1, saved.op, "save", saved.body)
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 2,
        entries: [
          saveEntry, Self.syncEntry(2, place, "place", original),
        ], more: false), through: 2)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE inbox SET raw = NULL WHERE account_id = ? AND op = ?",
        arguments: [owner, place])
    }
    try await storage.resetSync(epoch: next)
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: next, high: 2,
        entries: [
          saveEntry, .init(seq: 2, op: place, kind: "purged", body: nil, digest: nil),
        ], more: false), through: 2)
    try await storage.finishSyncRead(through: 2, atMs: at + 30_000)
    try await storage.restoreSyncPlaces(atMs: at + 30_000)
    let batch = try #require(try await storage.syncOutbound(atMs: at + 30_000, excluding: []).first)
    let wire = try #require(batch.operations.first)
    let recovered = try APICodec.decoder().decode(PlaceRecordBody.self, from: Data(wire.body.utf8))
    #expect(recovered.op != place)
    #expect(recovered.decision.origin == .auto)
    #expect(recovered.decision.depth == 0)
    #expect(recovered.decision.previousId == nil)
    #expect(recovered.decision.region?.areaCode == region.areaCode)
  }

  /// Protects one capture and records its exact queued body for a synthetic stream.
  private static func queuedSyncSave(
    _ storage: RecordStorage, at: Int64, region: Region? = nil
  ) async throws -> (op: String, body: String) {
    let capture = try CaptureContext(
      itemID: Fixture.recordID(), photoID: Fixture.recordID(), atMs: at, offsetMinutes: 0,
      timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
    _ = try await storage.protect(
      Fixture.jpeg(), capture: capture, intent: .init(mode: .new, selectedPlace: nil),
      finderRegion: region)
    if let region {
      let timestamp = recordDate(at)
      let location = try #require(
        CaptureLocation(
          latitude: 0, longitude: 0, accuracy: 5, measuredAt: timestamp))
      var window = FixWindow(capturedAt: timestamp, recent: [])
      window.resume(at: timestamp)
      window.offer(location, receivedAt: timestamp)
      window.beginResolving(at: timestamp)
      try #require(
        try await storage.checkpointLocation(itemID: capture.itemID, window: window) == .applied)
      try #require(
        try await storage.finishLocation(
          itemID: capture.itemID, status: .located(location, region), atMs: at + 1) == .applied)
    }
    let request = try RecordReadRequest(
      nowMs: at, offsetMinutes: 0, online: false,
      preview: .init(capture: capture, newMealID: Fixture.recordID()))
    let shown = try #require(try await storage.recordSnapshot(request).preview)
    let op = try await storage.save(capture: capture, shown: shown, atMs: at).recordKey
    let raw = try #require(
      try await storage.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [owner, op])
      })
    return (op, String(decoding: raw, as: UTF8.self))
  }
}
