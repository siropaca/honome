import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

struct RecordSyncProgressTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(arguments: [true, false])
  func recordReceiptAndOriginalProofEachAdvanceTheWaitOnce(replyFirst: Bool) async throws {
    let storage = try openStorage()
    let first = try cap()
    _ = try await take(storage, first)
    #expect(try await storage.syncStatus().timing.waitSince == fixtureTime)
    _ = try await take(storage, cap(fixtureTime + 1_000), .init(mode: .new))
    #expect(try await storage.syncStatus().timing.waitSince == fixtureTime)

    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let batch = try #require(
      try await storage.syncOutbound(atMs: fixtureTime + 2_000, excluding: []).first)
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: fixtureTime + 2_000)
    let wire = try #require(request.operations.first)
    let received = RecordsChangesResponseEntriesItem(
      seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest)
    let reply = RecordsCommitResponse(
      owner: ticket.accountId, epoch: epoch, high: 1,
      results: [
        .init(
          op: wire.op, result: .committed,
          entry: .init(seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest),
          photoId: nil)
      ])
    let receiptAt = fixtureTime + 3_000
    if replyFirst {
      try await storage.acceptSyncCommit(reply, request: request, atMs: receiptAt)
      #expect(try await storage.syncStatus().timing.waitSince == receiptAt)
    }
    let listAt = fixtureTime + 4_000
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, entries: [received], more: false),
      through: 1, atMs: listAt)
    let recordAt = replyFirst ? receiptAt : listAt
    #expect(try await storage.syncStatus().timing.waitSince == recordAt)
    #expect(try await storage.syncStatus().unsyncedItemCount == 2)

    let next = try #require(try await storage.syncOutbound(atMs: listAt, excluding: []).first)
    let excluded = Set(next.operations.map(\.op)).subtracting([wire.op])
    let repair = try #require(
      try await storage.syncOutbound(atMs: listAt, excluding: excluded).first)
    #expect(repair.operations == [wire])
    #expect(repair.prepare?.photoId == first.photoID.recordKey)
    let verification = try await storage.beginSyncCommit(repair, epoch: epoch, atMs: listAt)
    await #expect(throws: RecordSyncError.sessionChanged) {
      try await storage.acceptSyncCommit(reply, request: request, atMs: fixtureTime + 5_000)
    }
    #expect(try await storage.syncStatus().timing.waitSince == recordAt)

    let originalAt = fixtureTime + 6_000
    try await storage.acceptSyncCommit(reply, request: verification, atMs: originalAt)
    #expect(try await storage.syncStatus().timing.waitSince == originalAt)
    #expect(try await storage.syncStatus().unsyncedItemCount == 1)
    try await storage.acceptSyncCommit(reply, request: verification, atMs: fixtureTime + 7_000)
    #expect(try await storage.syncStatus().timing.waitSince == originalAt)
  }

  @Test(arguments: [true, false])
  func downloadAdvancesTheWaitOnlyForALocallyOwedOriginal(owedOriginal: Bool) async throws {
    let source = try openStorage()
    let storage = try openStorage()
    let start = recordMilliseconds(.now) - 60_000
    let remote = try cap(start)
    let local = try cap(start + 1_000)
    _ = try await take(source, remote)
    _ = try await take(storage, local)
    let epoch = UUID().recordKey
    let head = RecordsHeadResponse(
      owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false)
    try await source.acceptSyncHead(head)
    try await storage.acceptSyncHead(head)
    let batch = try #require(try await source.syncOutbound(atMs: start, excluding: []).first)
    let wire = try #require(batch.operations.first)
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        entries: [.init(seq: 1, op: wire.op, kind: "save", body: wire.body, digest: wire.digest)],
        more: false), through: 1, atMs: start + 2_000)
    #expect(try await storage.syncStatus().timing.waitSince == local.atMs)
    if owedOriginal {
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE local_photos SET needs_upload = 1 WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, remote.photoID.recordKey])
      }
    }
    let original = try #require(try await storage.syncDownloadCandidates().first)
    let work = try #require(
      try await storage.beginSyncDownload(original, epoch: epoch, atMs: start + 3_000))
    let downloaded = DownloadedRecordPhoto(
      owner: ticket.accountId, epoch: epoch, photoID: original.id, saveID: original.saveID,
      mediaType: original.original.mediaType, byteCount: original.original.byteCount, bytes: jpeg())
    let earliestProof = recordMilliseconds(.now)
    try await storage.finishSyncDownload(work, photo: downloaded)
    let wait = try #require(try await storage.syncStatus().timing.waitSince)
    if owedOriginal {
      #expect((earliestProof...recordMilliseconds(.now)).contains(wait))
    } else {
      #expect(wait == local.atMs)
    }
    await #expect(throws: RecordSyncError.sessionChanged) {
      try await storage.finishSyncDownload(work, photo: downloaded)
    }
    #expect(try await storage.syncStatus().timing.waitSince == wait)
  }

  @Test func aWinningRemovalFromTheListSettlesOnlyTheLocalRemoval() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    _ = try await storage.removeItem(capture.itemID, request: req(fixtureTime + 1_000))
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let arrival = fixtureTime + 2_000
    let winning = try RemoveRecordBody(
      owner: ticket.accountId, op: rid(arrival).recordKey, changedAt: recordDate(arrival),
      itemId: capture.itemID.recordKey, removedAt: recordDate(arrival),
      photoId: capture.photoID.recordKey)
    let raw = try APICodec.encoder().encode(winning)
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        entries: [
          .init(
            seq: 1, op: winning.op, kind: "remove", body: String(decoding: raw, as: UTF8.self),
            digest: OriginalPhoto.digest(raw))
        ], more: false), through: 1, atMs: arrival)
    let remaining = try await storage.syncStatus()
    #expect(remaining.removedPendingCount == 1)
    #expect(remaining.timing.waitSince == arrival)
  }

  @Test func restoringQueuedBytesStartsWaitingAtTheCurrentTransaction() async throws {
    let storage = try openStorage()
    let archivedAt = recordMilliseconds(.now) - 7 * 86_400_000
    let capture = try cap(archivedAt)
    _ = try await take(storage, capture)
    let observedAt = recordMilliseconds(.now)
    try await storage.access { store in
      try store.write { db, owner in
        let row = try Row.fetchOne(
          db,
          sql: "SELECT op, body, meal_id FROM outbox WHERE account_id = ? AND kind = 'save'",
          arguments: [owner])
        let old = try #require(row)
        try db.execute(
          sql: """
            DELETE FROM outbox WHERE account_id = ?;
            UPDATE sync_state SET wait_since = NULL WHERE account_id = ?
            """, arguments: [owner, owner])
        let op: String = old["op"]
        try store.enqueue(
          db, bytes: old["body"], op: op, kind: "save", save: op, meal: old["meal_id"],
          atMs: archivedAt, items: [capture.itemID.recordKey])
      }
    }
    let wait = try #require(try await storage.syncStatus().timing.waitSince)
    #expect((observedAt...recordMilliseconds(.now)).contains(wait))
  }
}
