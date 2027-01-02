import Foundation
import GRDB
import HONOMEAPI
import Synchronization
import Testing

@testable import HONOMEStore

struct RecordFirstTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(arguments: [false, true])
  func repairRemainsEligibleWhileTheSaveCannotBeRead(heldSave: Bool) async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let epoch = UUID().recordKey
    let at = capture.atMs
    let initialHead = RecordsHeadResponse(
      owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false)
    try await storage.acceptSyncHead(initialHead)
    let batch = try #require(try await storage.syncOutbound(atMs: at, excluding: []).first)
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: at)
    let wire = try #require(request.operations.first)
    let reply = confirmation(wire, epoch: epoch)
    try await storage.acceptSyncCommit(reply, request: request, atMs: at + 1)
    await #expect(throws: RecordSyncError.reset(epoch)) {
      try await storage.acceptSyncHead(initialHead)
    }
    #expect(try await storage.syncPosition().cursor == 0)
    let repair = try #require(try await storage.syncOutbound(atMs: at + 1, excluding: []).first)
    #expect(repair.operations == [wire])
    #expect(!repair.recordFirst)

    if heldSave {
      try await storage.write { db, owner in
        let conflictingMeal = try rid().recordKey
        try db.execute(
          sql: """
            INSERT INTO meals VALUES (?, ?);
            UPDATE memberships SET meal_id = ? WHERE account_id = ? AND item_id = ?
            """,
          arguments: [owner, conflictingMeal, conflictingMeal, owner, capture.itemID.recordKey])
      }
      try await receive(wire, storage: storage, epoch: epoch, atMs: at + 2)
      let reason = try await storage.read { db, owner in
        try String.fetchOne(
          db, sql: "SELECT reason FROM inbox WHERE account_id = ? AND op = ?",
          arguments: [owner, wire.op])
      }
      #expect(reason == "invalid_body")
    }

    let selected = try #require(try await storage.syncOutbound(atMs: at + 2, excluding: []).first)
    let prepare = try #require(selected.prepare)
    let verification = try await storage.beginSyncCommit(selected, epoch: epoch, atMs: at + 2)
    let (lease, file) = try #require(try await storage.beginSyncUpload(prepare, atMs: at + 2))
    let original = try #require(file)
    #expect(try Data(contentsOf: original) == jpeg())
    try await storage.acceptSyncCommit(reply, request: verification, atMs: at + 3)
    try await storage.endSyncPhotoWork(lease)
    #expect(try await storage.syncStatus().unsentCount == 0)
    if !heldSave {
      try await receive(wire, storage: storage, epoch: epoch, atMs: at + 4)
      #expect(try await storage.syncPosition().cursor == 1)
      #expect(try await storage.syncOutbound(atMs: at + 4, excluding: []).isEmpty)
      let proof = try await storage.read { db, owner in
        try String.fetchOne(
          db, sql: "SELECT confirmed_epoch FROM local_photos WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, capture.photoID.recordKey])
      }
      #expect(proof == epoch)
    }
  }

  @Test func resettingBeforeTheListReplaysTheRecordBeforeItsOriginal() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let at = capture.atMs
    let firstEpoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: firstEpoch, high: 0, needPhotoIds: [], more: false))
    let pending = try #require(try await storage.syncOutbound(atMs: at, excluding: []).first)
    let request = try await storage.beginSyncCommit(pending, epoch: firstEpoch, atMs: at)
    let wire = try #require(request.operations.first)
    try await storage.acceptSyncCommit(
      confirmation(wire, epoch: firstEpoch), request: request, atMs: at + 1)
    #expect(try await storage.syncPosition().cursor == 0)

    let newEpoch = UUID().recordKey
    try await storage.resetSync(epoch: newEpoch)
    try await storage.finishSyncRead(through: 0, atMs: at + 2)
    let replay = try #require(try await storage.syncOutbound(atMs: at + 2, excluding: []).first)
    #expect(replay.recordFirst && replay.prepare == nil)
    #expect(replay.operations == [wire])
    let resend = try await storage.beginSyncCommit(replay, epoch: newEpoch, atMs: at + 2)
    try await storage.acceptSyncCommit(
      confirmation(wire, epoch: newEpoch), request: resend, atMs: at + 2)
    let repair = try #require(try await storage.syncOutbound(atMs: at + 2, excluding: []).first)
    #expect(repair.prepare?.epoch == newEpoch)
    #expect(repair.operations == [wire])
  }

  @Test func firstUploadDoesNotOccupyOriginalOrPreviewDownloadSlots() async throws {
    let author = try openStorage()
    let receiver = try openStorage()
    let pending = try cap()
    let ready = try cap(fixtureTime + 1_000)
    let ids = [pending.photoID, ready.photoID]
    let epoch = UUID().recordKey
    var entries: [RecordsChangesResponseEntriesItem] = []
    for (index, capture) in [pending, ready].enumerated() {
      _ = try await take(author, capture)
      let raw = try #require(
        try await author.read { db, owner in
          try Data.fetchOne(
            db,
            sql:
              "SELECT body FROM outbox WHERE account_id = ? AND kind = 'save' ORDER BY enqueued_at DESC LIMIT 1",
            arguments: [owner])
        })
      let save = try APICodec.decoder().decode(SaveRecordBody.self, from: raw)
      entries.append(
        .init(
          seq: index + 1, op: save.op, kind: "save", body: String(decoding: raw, as: UTF8.self),
          digest: OriginalPhoto.digest(raw)))
    }
    try await receiver.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await receiver.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, entries: entries, more: false),
      through: 2, atMs: fixtureTime)
    let check = try await receiver.beginSyncMissingPhotoCheck()
    try await receiver.finishSyncMissingPhotoCheck(
      check, epoch: epoch, pending: [pending.photoID.recordKey])
    #expect(
      try await receiver.syncDownloadCandidates(preferred: Set(ids)).map(\.id) == [
        ready.photoID.recordKey
      ])
    #expect(
      try await receiver.missingRecordPreviews(ordered: ids, excluding: []) == [ready.photoID])
    try await receiver.quietFirstUploadPhotos(Set(ids))
    #expect(try await receiver.firstUploadPhotos().waitingElsewhere == [pending.photoID])
    #expect(try await receiver.firstUploadPhotos().quietElsewhere == [pending.photoID])
    let stale = try await receiver.beginSyncMissingPhotoCheck()
    let current = try await receiver.beginSyncMissingPhotoCheck()
    await #expect(throws: RecordSyncError.sessionChanged) {
      try await receiver.finishSyncMissingPhotoCheck(stale, epoch: epoch, pending: [])
    }
    #expect(try await receiver.firstUploadPhotos().quietElsewhere == [pending.photoID])

    let available = try #require(try await receiver.syncDownloadCandidates().first)
    let work = try #require(
      try await receiver.beginSyncDownload(available, epoch: epoch, atMs: fixtureTime))
    try await receiver.finishSyncDownload(
      work,
      photo: .init(
        owner: ticket.accountId, epoch: epoch, photoID: available.id,
        saveID: available.saveID, mediaType: available.original.mediaType,
        byteCount: available.original.byteCount, bytes: jpeg()))
    #expect(
      try await receiver.markSyncOriginalsMissing(
        [available.id], atMs: fixtureTime, epoch: epoch, check: current
      ).isEmpty)
    try await receiver.finishSyncMissingPhotoCheck(
      current, epoch: epoch, pending: [available.id, pending.photoID.recordKey])
    #expect(try await receiver.firstUploadPhotos().waitingElsewhere == [pending.photoID])
    #expect(try await receiver.firstUploadPhotos().quietElsewhere == [pending.photoID])
    let complete = try await receiver.beginSyncMissingPhotoCheck()
    try await receiver.finishSyncMissingPhotoCheck(complete, epoch: epoch, pending: [])
    #expect(try await receiver.firstUploadPhotos().waitingElsewhere.isEmpty)
    #expect(try await receiver.syncDownloadCandidates().map(\.id) == [pending.photoID.recordKey])
  }

  @Test(arguments: [true, false])
  func receiptOrListKeepsOriginalUntilASeparateCommit(receivesReply: Bool) async throws {
    let db = try openDatabase()
    let build = RecordBuild(version: "1", number: 963)
    let starting = db.recordStorage(ticket: ticket, build: build)
    let capture = try cap()
    _ = try await take(starting, capture)
    let epoch = UUID().recordKey
    let at = capture.atMs
    try await starting.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let batch = try #require(
      try await starting.syncOutbound(
        atMs: at, excluding: [], readySaves: []
      ).first)
    let request = try await starting.beginSyncCommit(batch, epoch: epoch, atMs: at)
    #expect(batch.prepare == nil)
    #expect(request.recordFirst == true)
    let wire = try #require(request.operations.first)
    let receipt = RecordsCommitResponse(
      owner: ticket.accountId, epoch: epoch, high: 1,
      results: [
        .init(
          op: wire.op, result: .committed,
          entry: .init(
            seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest), photoId: nil)
      ])
    let storage: RecordStorage
    if receivesReply {
      try await starting.acceptSyncCommit(receipt, request: request, atMs: at)
      #expect(try await starting.syncStatus().unsentCount == 1)
      await starting.stopPreviewWork()
      try db.queue.close()
      storage = try reopen(db).recordStorage(ticket: ticket, build: build)
    } else {
      storage = starting
    }
    let page = RecordsChangesResponse(
      owner: ticket.accountId, epoch: epoch, high: 1,
      entries: [.init(seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest)],
      more: false)
    try await storage.receiveSyncPage(page, through: 1, atMs: at)
    try await expectProtectedOriginal(storage, capture: capture, epoch: epoch)
    let repair = try #require(try await storage.syncOutbound(atMs: at, excluding: []).first)
    #expect(repair.prepare?.photoId == capture.photoID.recordKey)
    let requestAfterUpload = try await storage.beginSyncCommit(repair, epoch: epoch, atMs: at)
    #expect(requestAfterUpload.recordFirst == nil)
    #expect(requestAfterUpload.operations == [wire])
    await #expect(throws: RecordSyncError.sessionChanged) {
      try await storage.acceptSyncCommit(receipt, request: request, atMs: at)
    }
    try await storage.acceptSyncCommit(receipt, request: requestAfterUpload, atMs: at)
    #expect(try await storage.syncStatus().unsentCount == 0)
  }

  @Test(arguments: [true, false])
  func competingSaveRepairsTheWinningOperationAndKeepsTheOriginal(replyFirst: Bool) async throws {
    let local = try openStorage()
    let peer = try openStorage()
    let capture = try cap()
    _ = try await take(local, capture)
    _ = try await take(peer, capture)
    let epoch = UUID().recordKey
    let at = capture.atMs
    let head = RecordsHeadResponse(
      owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false)
    try await local.acceptSyncHead(head)
    try await peer.acceptSyncHead(head)
    let batch = try #require(try await local.syncOutbound(atMs: at, excluding: []).first)
    let other = try #require(try await peer.syncOutbound(atMs: at, excluding: []).first)
    let winning = try #require(other.operations.first)
    let sent = try await local.beginSyncCommit(batch, epoch: epoch, atMs: at)
    let first = try #require(sent.operations.first)
    #expect(first.op != winning.op)
    if replyFirst {
      try await local.acceptSyncCommit(
        .init(
          owner: ticket.accountId, epoch: epoch, high: 1,
          results: [
            .init(
              op: first.op, result: .alreadySaved,
              entry: .init(
                seq: 1, op: winning.op, kind: "save", body: winning.body, digest: winning.digest),
              photoId: nil)
          ]), request: sent, atMs: at)
      #expect(try await local.syncStatus().unsentCount == 1)
    }
    try await receive(winning, storage: local, epoch: epoch, atMs: at)
    let repair = try #require(try await local.syncOutbound(atMs: at, excluding: []).first)
    #expect(repair.prepare?.saveId == winning.op)
    #expect(repair.operations == [winning])
    try await expectProtectedOriginal(local, capture: capture, epoch: epoch)
  }

  @Test(arguments: [true, false])
  func reopenedDuringAResetNeverTrimsAnUnverifiedOriginal(serverRetainedSave: Bool) async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 963)
    let starting = database.recordStorage(ticket: ticket, build: build)
    let capture = try cap()
    _ = try await take(starting, capture)
    let earlier = UUID().recordKey
    let epoch = UUID().recordKey
    let at = capture.atMs
    try await starting.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: earlier, high: 0, needPhotoIds: [], more: false))
    let batch = try #require(try await starting.syncOutbound(atMs: at, excluding: []).first)
    let wire = try #require(batch.operations.first)
    try await receive(wire, storage: starting, epoch: earlier, atMs: at)
    let repair = try #require(try await starting.syncOutbound(atMs: at, excluding: []).first)
    let verify = try await starting.beginSyncCommit(repair, epoch: earlier, atMs: at)
    try await starting.acceptSyncCommit(
      confirmation(wire, epoch: earlier), request: verify, atMs: at)
    #expect(try await starting.syncStatus().unsentCount == 0)
    try await starting.resetSync(epoch: epoch)
    await starting.stopPreviewWork()
    try database.queue.close()

    let storage = try reopen(database).recordStorage(ticket: ticket, build: build)
    if !serverRetainedSave {
      try await storage.finishSyncRead(through: 0, atMs: at)
      let replay = try #require(try await storage.syncOutbound(atMs: at, excluding: []).first)
      #expect(replay.prepare == nil)
      #expect(replay.operations == [wire])
      let resend = try await storage.beginSyncCommit(replay, epoch: epoch, atMs: at)
      try await storage.acceptSyncCommit(
        confirmation(wire, epoch: epoch), request: resend, atMs: at)
    }
    try await receive(wire, storage: storage, epoch: epoch, atMs: at)
    try await expectProtectedOriginal(storage, capture: capture, epoch: epoch)
  }

  @Test(arguments: ["missing", "invalid", "io", "foreign", "no-device-proof", "metadata"])
  func lossRequiresAnUploadReservationAndConclusiveLocalDamage(fault: String) async throws {
    let folder = workspace.directory.appending(path: UUID().uuidString)
    let files = SQLiteAccountFiles(folder: folder)
    let db = try #require(
      try files.create(build: 963, at: recordDate(fixtureTime), restoring: nil)
        as? SQLiteAccountDatabase)
    try db.saveSignIn(
      .init(ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime)))
    let storage = db.recordStorage(ticket: ticket, build: .init(version: "1", number: 963))
    let id = try #require(try await storage.recordInstallID())
    let capture = try CaptureContext(
      itemID: rid(), photoID: rid(), atMs: fixtureTime, offsetMinutes: 0, timeZone: nil,
      position: nil, appVersion: "1", build: 963, installID: fault == "foreign" ? UUID() : id)
    _ = try await take(storage, capture)
    await storage.stopPreviewWork()
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let selected = try #require(
      try await storage.syncOutbound(atMs: fixtureTime, excluding: []).first)
    let wire = try #require(selected.operations.first)
    try await receive(wire, storage: storage, epoch: epoch, atMs: fixtureTime)
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(
      check, epoch: epoch, pending: [capture.photoID.recordKey])
    let original = try await relocateOriginal(storage, capture: capture)
    if fault != "foreign" {
      try await storage.access { try $0.rememberPendingCapture(capture) }
    }
    if fault == "metadata" {
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE photos SET pixel_w = pixel_w + 1 WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, capture.photoID.recordKey])
      }
    } else {
      try FileManager.default.removeItem(at: original)
    }
    if fault == "no-device-proof" {
      let proof = try await storage.access { $0.captureUploadProof(capture.photoID.recordKey) }
      try FileManager.default.removeItem(at: proof)
    }
    if fault == "invalid" {
      try Data([0]).write(to: original)
    } else if fault == "io" {
      try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
    }
    #expect(try await storage.firstUploadPhotos().lostHere.isEmpty)
    let repair = try #require(
      try await storage.syncOutbound(atMs: fixtureTime, excluding: []).first)
    let prepare = try #require(repair.prepare)
    let (work, file) = try #require(try await storage.beginSyncUpload(prepare, atMs: fixtureTime))
    #expect(file == nil)
    try await storage.noteUnrecoverableSyncUpload(work)
    #expect(try await storage.firstUploadPhotos().lostHere.isEmpty)
    try await storage.endSyncPhotoWork(work)
    let expected: Set<UUID> = fault == "missing" || fault == "invalid" ? [capture.photoID] : []
    #expect(try await storage.firstUploadPhotos().lostHere == expected)
    #expect(try await storage.syncStatus().unsentCount == 1)
    if fault == "invalid" { #expect(try Data(contentsOf: original) == Data([0])) }
  }

  @Test func missingCheckDoesNotDecodeAnOriginalAlreadyQueuedForRepair() async throws {
    let db = try openDatabase()
    let build = RecordBuild(version: "1", number: 963)
    let author = db.recordStorage(ticket: ticket, build: build)
    let capture = try cap()
    _ = try await take(author, capture)
    await author.stopPreviewWork()
    let verifications = Mutex(0)
    let storage = RecordStorage(
      database: db, ticket: ticket, build: build,
      verifySyncOriginalFiles: { _, _ in
        verifications.withLock { $0 += 1 }
        return nil
      })
    let epoch = UUID().recordKey
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let batch = try #require(try await storage.syncOutbound(atMs: fixtureTime, excluding: []).first)
    try await receive(
      try #require(batch.operations.first), storage: storage, epoch: epoch, atMs: fixtureTime)
    let id = capture.photoID.recordKey
    #expect(
      try await storage.markSyncOriginalsMissing(
        [id], atMs: fixtureTime, epoch: epoch, check: check) == [id])
    #expect(verifications.withLock { $0 } == 0)
  }

  private func receive(
    _ wire: RecordsCommitRequestOperationsItem, storage: RecordStorage, epoch: String, atMs: Int64
  )
    async throws
  {
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        entries: [
          .init(seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest)
        ], more: false), through: 1, atMs: atMs)
  }

  private func reopen(_ db: SQLiteAccountDatabase) throws -> SQLiteAccountDatabase {
    let folder = try #require(db.recordsFolder).deletingLastPathComponent()
    guard case .ready(let reopened) = try SQLiteAccountFiles(folder: folder).openExisting(),
      let reopened = reopened as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    return reopened
  }

  private func confirmation(_ wire: RecordsCommitRequestOperationsItem, epoch: String)
    -> RecordsCommitResponse
  {
    .init(
      owner: ticket.accountId, epoch: epoch, high: 1,
      results: [
        .init(
          op: wire.op, result: .committed,
          entry: .init(
            seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest), photoId: nil)
      ])
  }

  private func expectProtectedOriginal(
    _ storage: RecordStorage, capture: CaptureContext, epoch: String
  )
    async throws
  {
    try await storage.finishSyncRead(through: 1, atMs: capture.atMs)
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(
      check, epoch: epoch, pending: [capture.photoID.recordKey])
    try await storage.write { db, owner in
      try db.execute(sql: "DELETE FROM roll_jobs WHERE account_id = ?", arguments: [owner])
    }
    let file = try await storage.syncOriginalURL(photoID: capture.photoID)
    // Preview work started at capture may still refer to a superseded save.
    await storage.stopPreviewWork()
    _ = try await storage.recordPreviewURL(photoID: capture.photoID)
    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
    #expect(try Data(contentsOf: file) == jpeg())
    #expect(try await storage.syncStatus().unsentCount == 1)
  }
}
