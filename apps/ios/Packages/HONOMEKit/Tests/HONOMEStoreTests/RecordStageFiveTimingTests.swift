import Foundation
import GRDB
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordStageFiveTimingTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(arguments: ["change", "original", "accepted"])
  func legacyWaitingStartsAtObservationAndClampsOnlyFutureTimes(kind: String) async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 963))
    let capture = try cap()
    _ = try await take(storage, capture)
    try await database.queue.write { db in
      try db.execute(
        sql: "UPDATE sync_state SET wait_since = NULL WHERE account_id = ?",
        arguments: [ticket.accountId])
      if kind != "change" {
        try db.execute(
          sql: "UPDATE outbox SET accepted_seq = 1 WHERE account_id = ?",
          arguments: [ticket.accountId])
      }
      if kind != "original" {
        try db.execute(
          sql: "UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?",
          arguments: [ticket.accountId])
      }
    }
    let firstRead = fixtureTime + 80 * 60 * 60 * 1_000
    let waiting = kind == "accepted" ? nil : firstRead
    #expect(try await storage.refreshSyncTiming(atMs: firstRead).waitSince == waiting)
    try database.expire(expected: ticket, at: recordDate(firstRead + 50))
    let corrected = try await storage.refreshSyncTiming(atMs: firstRead + 25)
    #expect(corrected.waitSince == waiting)
    #expect(corrected.expiredAt == firstRead + 25)
    let rolledBack = try await storage.refreshSyncTiming(atMs: firstRead - 10)
    #expect(rolledBack.waitSince == (waiting == nil ? nil : firstRead - 10))
    #expect(rolledBack.expiredAt == firstRead - 10)
    #expect(try await storage.refreshSyncTiming(atMs: firstRead + 100) == rolledBack)
    try await database.queue.read { db in
      let version = try Int.fetchOne(
        db,
        sql: "SELECT decoder_version FROM sync_state WHERE account_id = ?",
        arguments: [ticket.accountId])
      #expect(version == syncDecoderVersion)
    }
  }

  @Test func draftNoticeIsRecordedOnlyOnAcknowledgementAndRemainsAfterReopen() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 963)
    let storage = database.recordStorage(ticket: ticket, build: build)
    let draft = try cap()
    _ = try await storage.protect(jpeg(), capture: draft)
    let original = try await storage.originalURL(for: draft)
    let photo = draft.photoID
    #expect(try await storage.unnotifiedDamagedDraftPhotos([photo]).isEmpty)
    #expect(try await !storage.acknowledgeDamagedDraftPhoto(photo, atMs: fixtureTime))
    try FileManager.default.removeItem(at: original)
    let result = try await storage.recoverOnLaunch()
    #expect(result.damagedPhotoIDs == [photo])
    #expect(try await storage.unnotifiedDamagedDraftPhotos(result.damagedPhotoIDs) == [photo])
    let folder = try #require(database.recordsFolder).deletingLastPathComponent()
    try database.queue.close()
    let files = SQLiteAccountFiles(folder: folder)
    guard case .ready(let reopened) = try files.openExisting(),
      let reopened = reopened as? SQLiteAccountDatabase
    else {
      Issue.record("Draft database did not reopen")
      return
    }
    let afterLaunch = reopened.recordStorage(ticket: ticket, build: build)
    #expect(try await afterLaunch.unnotifiedDamagedDraftPhotos([photo]) == [photo])
    #expect(try await afterLaunch.acknowledgeDamagedDraftPhoto(photo, atMs: fixtureTime + 1))
    #expect(try await !afterLaunch.acknowledgeDamagedDraftPhoto(photo, atMs: fixtureTime + 2))
    try reopened.queue.close()
    guard case .ready(let final) = try files.openExisting(),
      let final = final as? SQLiteAccountDatabase
    else {
      Issue.record("Acknowledged draft database did not reopen")
      return
    }
    let afterAcknowledgement = final.recordStorage(ticket: ticket, build: build)
    #expect(try await afterAcknowledgement.unnotifiedDamagedDraftPhotos([photo]).isEmpty)
    try await final.queue.read { db in
      let timestamp = try Int64.fetchOne(
        db, sql: "SELECT notified_at FROM drafts WHERE photo_id = ?",
        arguments: [photo.recordKey])
      #expect(timestamp == fixtureTime + 1)
    }
  }
}
