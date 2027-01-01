import Foundation
import GRDB
import Testing

@testable import HONOMEStore

struct RecordSyncDisplayRowsTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  /// Supplies the effective name immediately when the name of a pending print changes.
  @Test func pendingPrintsFollowNamesWithoutPhotos() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    try await storage.write { db, owner in
      try db.execute(sql: "DELETE FROM item_photos WHERE account_id = ?", arguments: [owner])
    }
    var values = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    let unnamed = try #require(try await values.next()?.pending.first)
    #expect(unnamed.photoID == nil)
    #expect(unnamed.name == nil)

    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    edit.name = "Test dish"
    #expect(
      try await storage.completeItemEdit(
        edit, expectedRevision: 0, unnamedLabel: "Unnamed", atMs: fixtureTime + 1,
        offsetMinutes: 0) == .saved)
    let named = try #require(try await values.next()?.pending.first)
    #expect(named.id == capture.itemID)
    #expect(named.photoID == nil)
    #expect(named.name == edit.name)
  }

  /// Uses the selected name of a pair alongside its lead photo and earliest pending time.
  @Test func pairedWorkUsesTheSameLeadAndEarliestTimeAcrossSurfaces() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1)
    let meal = try await take(storage, first).mealID
    _ = try await take(storage, second, .init(mode: .join))
    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(second.itemID))
    edit.name = "Paired dish"
    #expect(
      try await storage.completeItemEdit(
        edit, expectedRevision: 0, unnamedLabel: "Unnamed", atMs: fixtureTime + 2,
        offsetMinutes: 0) == .saved)
    let shown = RecordArrangementMeal(try #require(try await storage.mealSnapshot(id: meal)))
    let arrangedAt = fixtureTime + 20
    guard
      case .saved = try await storage.commitArrangement(
        from: shown,
        action: .pair(selected: [first.itemID, second.itemID], selectedName: second.itemID),
        atMs: arrangedAt)
    else {
      Issue.record("Expected a saved pair")
      return
    }
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1 WHERE account_id = ? AND kind <> 'arrange';
          UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?
          """, arguments: [owner, owner])
    }
    var values = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    let arrange = try #require(try await values.next())
    #expect(arrange.status.unsyncedItemCount == 1)
    #expect(arrange.pending.map(\.id) == [first.itemID])
    #expect(arrange.pending.first?.name == edit.name)
    #expect(arrange.pending.first?.firstPendingAt == arrangedAt)

    let photoWait = fixtureTime + 10
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE local_photos SET needs_upload = 1, last_use = ?
          WHERE account_id = ? AND photo_id = ?
          """, arguments: [photoWait, owner, second.photoID.recordKey])
    }
    let withPhoto = try #require(try await values.next())
    #expect(withPhoto.pending.map(\.id) == [first.itemID])
    #expect(withPhoto.pending.first?.firstPendingAt == photoWait)
    #expect(withPhoto.pending.first?.photoID == first.photoID)
    #expect(withPhoto.status.unsyncedItemCount == 1)
    #expect(try await storage.recordSignOutSummary().unsentCount == 1)
    let snapshot = try await storage.recordSnapshot(
      .init(nowMs: arrangedAt + 1, offsetMinutes: 540, online: false, mealID: meal))
    #expect(snapshot.meal?.unsentCount == 1)
    #expect(snapshot.sheet?.unsentCount == 1)
    #expect(snapshot.accountUnsentCount == 1)
  }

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
