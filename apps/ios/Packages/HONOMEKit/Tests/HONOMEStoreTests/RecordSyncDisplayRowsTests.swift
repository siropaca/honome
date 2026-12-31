import Foundation
import Testing

@testable import HONOMEStore

struct RecordSyncDisplayRowsTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func pendingPrintsFollowLiveWorkAndIgnoreConfirmedRemovals() async throws {
    let storage = try openStorage()
    let kept = try cap()
    let removed = try cap(fixtureTime + 1)
    _ = try await take(storage, kept)
    _ = try await take(storage, removed, .init(mode: .new))
    _ = try await storage.removeItem(removed.itemID, request: req(fixtureTime + 2))
    var values = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    let before = try #require(try await values.next())
    #expect(before.status.unsyncedItemCount == 1)
    #expect(before.status.removedPendingCount == 1)
    #expect(before.pending.map(\.id) == [kept.itemID])
    #expect(before.pending.first?.photoID == kept.photoID)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1 WHERE account_id = ?;
          UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?
          """, arguments: [owner, owner])
    }
    let after = try #require(try await values.next())
    #expect(after.status.unsyncedItemCount == 0)
    #expect(after.status.removedPendingCount == 0)
    #expect(after.pending.isEmpty)
  }

  @Test func aReadablePreviewPreventsAnIncomingPhotoWarning() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let preview = try #require(try await storage.recordPreviewURL(photoID: capture.photoID))
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE local_photos SET state = 'awaiting', path = NULL, needs_upload = 0
          WHERE account_id = ?
          """, arguments: [owner])
    }
    var withPreview = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    #expect(try await withPreview.next()?.awaitsIncomingOriginal == false)
    try FileManager.default.removeItem(at: preview)
    var withoutPreview = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    #expect(try await withoutPreview.next()?.awaitsIncomingOriginal == true)
  }

  @Test func onlyIncomingPhotosEligibleForTransferCountAsNetworkWaits() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var values = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    let local = try #require(try await values.next())
    #expect(!local.awaitsIncomingOriginal)
    let source = UUID().recordKey
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE items SET install_id = ? WHERE account_id = ?;
          UPDATE local_photos
          SET state = 'awaiting', path = NULL, needs_upload = 0, first_upload = 'pending'
          WHERE account_id = ?
          """, arguments: [source, owner, owner])
    }
    let pending = try #require(try await values.next())
    #expect(!pending.awaitsIncomingOriginal)
    try await storage.quietFirstUploadPhotos([capture.photoID])
    let quiet = try #require(try await values.next())
    #expect(!quiet.awaitsIncomingOriginal)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE local_photos SET first_upload = NULL WHERE account_id = ?", arguments: [owner])
    }
    let receiving = try #require(try await values.next())
    #expect(receiving.awaitsIncomingOriginal)
  }
}
