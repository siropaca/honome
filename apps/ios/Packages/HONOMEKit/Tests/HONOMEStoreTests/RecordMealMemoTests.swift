import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordMealMemoTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func usageCountsOnlyExplicitChangedCompletion() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let usage = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    for (index, value) in ["fixture", "fixture", ""].enumerated() {
      let opened = try await storage.openMealMemo(meal)
      var input = RecordMealMemoDraftPayload(start: try #require(opened.context))
      input.text = value
      _ = try await storage.completeMealMemo(
        input, expectedRevision: opened.revision, atMs: fixtureTime + Int64(index + 1),
        offsetMinutes: 0, usage: usage)
    }
    _ = try await storage.removeItem(capture.itemID, request: req(fixtureTime + 4))
    let events = try await storage.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT name FROM usage_events WHERE account_id = ? AND detail IS NULL AND answer IS NULL
          ORDER BY rowid
          """, arguments: [owner])
    }
    #expect(events == ["mealMemoSet", "mealMemoCleared"])
  }

  private func saved(_ storage: RecordStorage) async throws -> (CaptureContext, UUID) {
    let capture = try cap()
    _ = try await storage.protect(jpeg(), capture: capture)
    let meal = try rid()
    let snapshot = try await storage.recordSnapshot(
      req(capture.atMs, preview: .init(capture: capture, newMealID: meal)))
    _ = try await storage.save(
      capture: capture, shown: #require(snapshot.preview), atMs: capture.atMs)
    return (capture, meal)
  }

  @Test func revisionsProjectionAndLastRemovalAreAtomic() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let (context, _, revision) = try await storage.openMealMemo(meal)
    var draft = RecordMealMemoDraftPayload(start: try #require(context))
    draft.text = "  first！\r\nsecond "  // check-literals: allow test input
    draft.selection = 2..<5
    let revision2 = try await storage.writeMealMemoDraft(
      draft, expectedRevision: revision, updatedAt: fixtureTime)
    #expect(try await storage.recordSignOutSummary().hasDraft)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.discardMealMemoDraft(meal, expectedRevision: revision, atMs: fixtureTime)
    }
    let request = req(fixtureTime + 3)
    let before = try #require(try await storage.removalContext(capture.itemID, request: request))
    var tooLong = draft
    tooLong.text = String(repeating: "a", count: 65_536)
    await #expect(throws: RecordEditError.operationTooLarge) {
      try await storage.completeMealMemo(
        tooLong, expectedRevision: revision2, atMs: fixtureTime + 1, offsetMinutes: 0)
    }
    #expect(
      try await storage.completeMealMemo(
        draft, expectedRevision: revision2, atMs: fixtureTime + 1, offsetMinutes: 0) == .saved)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.writeMealMemoDraft(
        draft, expectedRevision: revision2, updatedAt: fixtureTime)
    }
    #expect(try await storage.mealSnapshot(id: meal)?.memo == "  first！\nsecond ")
    #expect(
      try await storage.daysSnapshot(request).days.first?.meals.first?.memoExcerpt == "  first！")
    await #expect(throws: RecordMemoError.removalConfirmationChanged) {
      try await storage.removeItem(capture.itemID, request: request, expected: before)
    }
    let shown = try #require(try await storage.removalContext(capture.itemID, request: request))
    #expect(shown.isLastItem && shown.hasMealMemo)
    _ = try await storage.removeItem(capture.itemID, request: request, expected: shown)
    #expect(try await storage.mealSnapshot(id: meal) == nil)
    #expect(try await storage.openMealMemo(meal).draft == nil)
    #expect(try await storage.recordSignOutSummary().unsentCount == 2)
    let rows = try await storage.read { db, owner in
      try Row.fetchAll(
        db,
        sql: """
          SELECT body FROM outbox WHERE account_id = ? AND kind = 'mealMemo'
          """, arguments: [owner]
      ).map { try APICodec.decoder().decode(MealMemoRecordBody.self, from: $0["body"]) }
    }
    #expect(rows.count == 1)
    #expect(rows.first?.memo.value == nil)
    #expect(rows.first?.mealId == meal.recordKey)
  }

  @Test(arguments: [false, true])
  func remoteClearErasesTextInEitherOrder(clearFirst: Bool) async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 3, needPhotoIds: [], more: false))
    let removal = RemoveRecordBody(
      owner: ticket.accountId, op: try rid().recordKey, changedAt: recordDate(fixtureTime),
      itemId: capture.itemID.recordKey, removedAt: recordDate(fixtureTime),
      photoId: capture.photoID.recordKey)
    let text = try memoBody(meal, at: fixtureTime, value: "fixture memo")
    let clear = try memoBody(meal, at: fixtureTime + 1, value: nil)
    let first = try change(1, kind: "mealMemo", op: text.op, body: text)
    let second =
      clearFirst
      ? try change(2, kind: "mealMemo", op: clear.op, body: clear)
      : try change(2, kind: "remove", op: removal.op, body: removal)
    let third =
      clearFirst
      ? try change(3, kind: "remove", op: removal.op, body: removal)
      : try change(3, kind: "mealMemo", op: clear.op, body: clear)
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 3, entries: [first, second, third], more: false
      ),
      through: 3)
    let state = try await storage.read { db, owner in
      let raw = try Row.fetchOne(
        db, sql: "SELECT kind, raw, digest FROM inbox WHERE account_id = ? AND seq = 1",
        arguments: [owner])
      let changes = try Int.fetchOne(
        db, sql: "SELECT count(*) FROM meal_memos WHERE account_id = ? AND value IS NOT NULL",
        arguments: [owner])
      return (
        (raw?["kind"] as String?) == "purged", (raw?["raw"] as Data?) == nil,
        (raw?["digest"] as String?) == nil, changes
      )
    }
    #expect(state.0 && state.1 && state.2 && state.3 == 0)
    #expect(try await storage.syncPosition().cursor == 3)
  }

  @Test func decoderUpgradeRetriesMealMemoWithoutAFetch() async throws {
    let storage = try openStorage()
    let (_, meal) = try await saved(storage)
    let body = try memoBody(meal, at: fixtureTime, value: "fixture memo")
    let raw = try APICodec.encoder().encode(body)
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
          VALUES (?, 1, ?, 'mealMemo', ?, ?, 'unknown_kind', 0);
          UPDATE sync_state SET cursor = 1, anchor = ?, decoder_version = 2 WHERE account_id = ?
          """, arguments: [owner, body.op, raw, OriginalPhoto.digest(raw), body.op, owner])
    }
    try await storage.retryUpdatedSyncDecoder()
    #expect(try await storage.mealSnapshot(id: meal)?.memo == "fixture memo")
    #expect(try await storage.syncStatus().heldCount == 0)
  }

  private func memoBody(_ meal: UUID, at: Int64, value: String?) throws -> MealMemoRecordBody {
    try .init(
      owner: ticket.accountId, op: rid(at).recordKey, changedAt: recordDate(at),
      mealId: meal.recordKey,
      installId: UUID().recordKey, build: 478, offsetMin: 0, memo: .init(value: value))
  }

  private func change<T: Encodable>(
    _ seq: Int, kind: String, op: String, body: T
  ) throws -> RecordsChangesResponseEntriesItem {
    let raw = try APICodec.encoder().encode(body)
    return .init(
      seq: seq, op: op, kind: kind, body: String(decoding: raw, as: UTF8.self),
      digest: OriginalPhoto.digest(raw))
  }
}
