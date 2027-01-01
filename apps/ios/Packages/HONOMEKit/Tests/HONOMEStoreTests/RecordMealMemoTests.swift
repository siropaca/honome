import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordMealMemoTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func completionTrimsBothMemosWithoutDroppingLeadingSpace() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let input = "  first\nsecond \t\n"
    let expected = "  first\nsecond"
    #expect(try await completeMemo(storage, meal: meal, text: input) == .saved)
    #expect(try await storage.mealSnapshot(id: meal)?.memo == expected)
    #expect(try await completeMemo(storage, meal: meal, text: input) == .unchanged)

    let start = try await storage.itemEditContext(capture.itemID)
    var draft = RecordEditDraftPayload(start: start)
    draft.memo = input
    let revision = try await storage.itemEditDraftRevision(capture.itemID)
    _ = try await storage.completeItemEdit(
      draft, expectedRevision: revision, unnamedLabel: "unnamed",
      atMs: fixtureTime + 2, offsetMinutes: 0)
    let edited = try await storage.itemEditContext(capture.itemID)
    #expect(edited.fields.memo.value == expected)
  }

  /// Memos saved before the end was trimmed are shown without it and written only when edited.
  @Test func cardsHideTheBlankEndOfStoredMemosWithoutEditingThem() {
    let stored = "note\n\n"
    var dish = RecordEditDraftPayload(
      start: .init(itemID: UUID(), mealID: UUID(), fields: .init(memo: .init(value: stored))))
    #expect(dish.shownMemo == "note")
    dish.shownMemo = "note"
    #expect(dish.memo == stored)
    #expect(!dish.hasEdits)
    dish.shownMemo = "note more\n"
    #expect(dish.hasEdits)
    // Text being written keeps its end until the card is saved.
    #expect(dish.shownMemo == "note more\n")

    var meal = RecordMealMemoDraftPayload(
      start: .init(mealID: UUID(), value: stored, changedAt: nil, sources: nil))
    #expect(meal.shownText == "note")
    meal.shownText = "note"
    #expect(!meal.hasEdits)
    meal.shownText = ""
    #expect(meal.hasEdits)
  }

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

  private func saved(
    _ storage: RecordStorage, in proposedMeal: UUID? = nil,
    capture proposedCapture: CaptureContext? = nil
  ) async throws -> (CaptureContext, UUID) {
    let capture = try proposedCapture ?? cap()
    _ = try await storage.protect(jpeg(), capture: capture)
    let meal = try proposedMeal ?? rid()
    let snapshot = try await storage.recordSnapshot(
      req(capture.atMs, preview: .init(capture: capture, newMealID: meal)))
    _ = try await storage.save(
      capture: capture, shown: #require(snapshot.preview), atMs: capture.atMs)
    return (capture, meal)
  }

  @Test func listReadsPastTheBlankStartOfAMemo() async throws {
    let storage = try openStorage()
    let (_, meal) = try await saved(storage)
    let opened = try await storage.openMealMemo(meal)
    var input = RecordMealMemoDraftPayload(start: try #require(opened.context))
    input.text = String(repeating: "\n", count: 300) + "first\n\nsecond"
    _ = try await storage.completeMealMemo(
      input, expectedRevision: opened.revision, atMs: fixtureTime + 1, offsetMinutes: 0)
    let days = try await storage.daysSnapshot(req(fixtureTime + 2)).days
    #expect(days.first?.meals.first?.memoExcerpt == "first second")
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
    #expect(try await storage.mealSnapshot(id: meal)?.memo == "  first！\nsecond")
    #expect(
      try await storage.daysSnapshot(request).days.first?.meals.first?.memoExcerpt
        == "first！ second")
    await #expect(throws: RecordMemoError.removalConfirmationChanged) {
      try await storage.removeItem(capture.itemID, request: request, expected: before)
    }
    let shown = try #require(try await storage.removalContext(capture.itemID, request: request))
    #expect(shown.isLastItem && shown.hasMealMemo)
    _ = try await storage.removeItem(capture.itemID, request: request, expected: shown)
    #expect(try await storage.mealSnapshot(id: meal) == nil)
    #expect(try await storage.openMealMemo(meal).draft == nil)
    #expect(try await storage.recordSignOutSummary().unsentCount == 1)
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

extension RecordMealMemoTests {
  @Test func replayLeavesHiddenTextQueuedWhenLastItemIsRemoved() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    let memo = try memoBody(meal, at: fixtureTime + 20, value: "fixture")
    try await receive(
      storage, epoch: epoch, entries: [change(1, kind: "mealMemo", op: memo.op, body: memo)])
    let nextEpoch = UUID().recordKey
    try await storage.resetSync(epoch: nextEpoch)
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime + 30)
    #expect(try await storage.syncPosition().mode == .replay)

    let deletion = try removal(capture)
    try await receive(
      storage, epoch: nextEpoch,
      entries: [change(1, kind: "remove", op: deletion.op, body: deletion)])
    try await storage.finishSyncRead(through: 1, atMs: fixtureTime + 31)
    #expect(try await storage.syncPosition().mode == .normal)
    let hidden = try await storage.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [owner, memo.op])
    }
    #expect(hidden == (try APICodec.encoder().encode(memo)))
    #expect(try await storage.recordSignOutSummary().unsentCount == 0)
  }

  @Test func corruptMemoDoesNotBlockComparisonOrOtherEdits() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    let raw = try await saveWire(storage, item: capture.itemID)
    try await receive(
      storage, epoch: epoch,
      entries: [
        .init(
          seq: 1, op: raw.op, kind: "save", body: raw.body, digest: raw.digest)
      ])
    let context = try await storage.itemEditContext(capture.itemID)
    var edit = RecordEditDraftPayload(start: context)
    edit.memo = "fixture edit"
    _ = try await storage.completeItemEdit(
      edit, expectedRevision: 0, unnamedLabel: "fixture", atMs: fixtureTime + 2, offsetMinutes: 0)
    let op = try rid().recordKey
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO outbox (account_id, op, kind, meal_id, body, enqueued_at, attempts, next_at, build)
          VALUES (?, ?, 'mealMemo', ?, ?, 0, 0, 0, 478)
          """, arguments: [owner, op, meal.recordKey, Data("{".utf8)])
    }
    let available = try await storage.syncOutboundEdits(atMs: fixtureTime + 3, limit: 4, after: nil)
    #expect(available.flatMap(\.operations).map(\.kind) == [.edit])
    let nextEpoch = UUID().recordKey
    try await storage.resetSync(epoch: nextEpoch)
    try await receive(
      storage, epoch: nextEpoch,
      entries: [
        .init(
          seq: 1, op: raw.op, kind: "save", body: raw.body, digest: raw.digest)
      ])
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE outbox SET replay_order = 1 WHERE account_id = ? AND op = ?",
        arguments: [owner, op])
    }
    try await storage.finishSyncRead(through: 1, atMs: fixtureTime + 3)
    #expect(try await storage.syncPosition().mode == .normal)
    let remaining = try await storage.syncOutboundEdits(atMs: fixtureTime + 3, limit: 4, after: nil)
    #expect(remaining.flatMap(\.operations).map(\.kind) == [.edit])
  }

  @Test(arguments: [false, true])
  func completionOvertakesRemoteTextOrNull(incomingClear: Bool) async throws {
    let storage = try openStorage()
    let (_, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    var input = RecordMealMemoDraftPayload(
      start: try #require(try await storage.openMealMemo(meal).context))
    input.text = "fixture local"  // check-literals: allow test input
    let revision = try await storage.writeMealMemoDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    let remote = try memoBody(
      meal, at: fixtureTime + 20_000,
      value: incomingClear ? nil : "fixture remote")
    try await receive(
      storage, epoch: epoch,
      entries: [change(1, kind: "mealMemo", op: remote.op, body: remote)])
    #expect(
      try await storage.completeMealMemo(
        input, expectedRevision: revision, atMs: fixtureTime + 1, offsetMinutes: 0) == .saved)
    let opened = try await storage.openMealMemo(meal)
    #expect(opened.context?.value == input.text)
    #expect(opened.context?.changedAt == fixtureTime + 20_001)
    #expect(opened.draft == nil)
  }

  private func startSync(_ storage: RecordStorage) async throws -> String {
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    return epoch
  }

  private func receive(
    _ storage: RecordStorage, epoch: String, entries: [RecordsChangesResponseEntriesItem]
  ) async throws {
    let through = try #require(entries.last?.seq)
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: through, entries: entries, more: false),
      through: through)
  }

  private func saveWire(_ storage: RecordStorage, item: UUID) async throws
    -> RecordsCommitRequestOperationsItem
  {
    let wire = try await storage.read { db, owner in
      try Row.fetchOne(
        db,
        sql: """
          SELECT o.op, o.body FROM outbox o JOIN outbox_items x USING(account_id, op)
          WHERE o.account_id = ? AND o.kind = 'save' AND x.item_id = ?
          """, arguments: [owner, item.recordKey]
      ).map { row in
        let body: Data = row["body"]
        return RecordsCommitRequestOperationsItem(
          op: row["op"], kind: .save, body: String(decoding: body, as: UTF8.self),
          digest: OriginalPhoto.digest(body))
      }
    }
    return try #require(wire)
  }

  private func removal(_ capture: CaptureContext) throws -> RemoveRecordBody {
    try .init(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime),
      itemId: capture.itemID.recordKey, removedAt: recordDate(fixtureTime),
      photoId: capture.photoID.recordKey)
  }
}

extension RecordMealMemoTests {
  @Test func signOutCountsLastRemovalAndAnIndependentNullOnceEach() async throws {
    let storage = try openStorage()
    let (capture, _) = try await saved(storage)
    let epoch = try await startSync(storage)
    _ = try await storage.removeItem(capture.itemID, request: req(fixtureTime + 1))
    #expect(try await storage.recordSignOutSummary().unsentCount == 1)

    let queued = try #require(
      try await storage.syncOutbound(atMs: fixtureTime + 2, excluding: []).first)
    let deletion = try #require(queued.operations.first)
    #expect(deletion.kind == .remove)
    try await receive(
      storage, epoch: epoch,
      entries: [
        .init(seq: 1, op: deletion.op, kind: "remove", body: deletion.body, digest: deletion.digest)
      ])
    // Once removal is confirmed, the unconfirmed clear is still represented once.
    #expect(try await storage.recordSignOutSummary().unsentCount == 1)
    try await storage.resetSync(epoch: UUID().recordKey)
    // Clear the old removal proof before enabling replay, as the next head would do.
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE outbox SET next_at = ? WHERE account_id = ? AND kind = 'remove'",
        arguments: [Int64.max, owner])
    }
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime + 3)
    #expect(try await storage.recordSignOutSummary().unsentCount == 1)
  }

  @Test func emptyMealWaitsForAConfirmedMemberBeforeResending() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    try await receive(
      storage, epoch: epoch, entries: [entry(1, try await saveWire(storage, item: capture.itemID))])
    _ = try await completeMemo(storage, meal: meal, text: "fixture")
    let outbound = try #require(
      try await storage.syncOutboundEdits(
        atMs: fixtureTime + 2, limit: 4, after: nil
      ).first)
    let sent = try await storage.beginSyncCommit(outbound, epoch: epoch, atMs: fixtureTime + 2)
    let op = try #require(sent.operations.first)
    try await storage.acceptSyncCommit(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        results: [.init(op: op.op, result: .emptyMeal, entry: nil, photoId: nil)]),
      request: sent, atMs: fixtureTime + 2)
    #expect(
      try await storage.syncOutboundEdits(atMs: fixtureTime + 90_000, limit: 4, after: nil).isEmpty)
    let held = try await storage.recordSignOutSummary()
    #expect(held.unsentCount == 1 && held.hasDraft)

    let deletion = try removal(capture)
    try await receive(
      storage, epoch: epoch, entries: [change(2, kind: "remove", op: deletion.op, body: deletion)])
    let hidden = try await storage.recordSignOutSummary()
    #expect(hidden.unsentCount == 0 && !hidden.hasDraft)

    let other = try openStorage()
    let (member, _) = try await saved(other, in: meal)
    try await receive(
      storage, epoch: epoch, entries: [entry(3, try await saveWire(other, item: member.itemID))])
    let resumed = try await storage.syncOutboundEdits(
      atMs: recordMilliseconds(.now) + 1, limit: 4, after: nil)
    #expect(resumed.flatMap(\.operations) == [op])
    #expect(try await storage.mealSnapshot(id: meal)?.memo == "fixture")
  }

  @Test func removalWhileWritingKeepsAnUnavailableDraftUntilAMemberReturns() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
    var input = RecordMealMemoDraftPayload(
      start: try #require(try await storage.openMealMemo(meal).context))
    input.text = "fixture draft"  // check-literals: allow test input
    let rev = try await storage.writeMealMemoDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    let refresh = try await storage.beginSyncMissingPhotoCheck()
    let deletion = try removal(capture)
    try await receive(
      storage, epoch: epoch, entries: [change(1, kind: "remove", op: deletion.op, body: deletion)])
    #expect(
      try await storage.completeMealMemo(
        input, expectedRevision: rev, atMs: fixtureTime + 1, offsetMinutes: 0) == .mealGone)
    let unavailable = try #require(try await storage.mealMemoDrafts().first)
    #expect(unavailable.mealID == meal.recordKey && !unavailable.isMealAvailable)
    guard case .read(let draft) = unavailable.draft else {
      Issue.record("Draft could not be read")
      return
    }
    #expect(draft.payload == input && draft.revision == rev)
    #expect(try await storage.recordSignOutSummary().hasDraft)
    #expect(try await storage.mealMemoPresence(meal) == .waitingForSync)

    input.text = "typed while empty"  // check-literals: allow test input
    let newRevision = try await storage.writeMealMemoDraft(
      input, expectedRevision: rev, updatedAt: fixtureTime + 2)
    await #expect(throws: RecordMemoError.mealAvailabilityChanged) {
      try await storage.discardMealMemoDraft(
        meal, expectedRevision: newRevision, atMs: fixtureTime + 3, onlyIfGone: true)
    }

    let other = try openStorage()
    let (member, _) = try await saved(other, in: meal)
    try await receive(
      storage, epoch: epoch, entries: [entry(2, try await saveWire(other, item: member.itemID))])
    try await storage.finishSyncMissingPhotoCheck(refresh, epoch: epoch)
    #expect(try await storage.mealMemoPresence(meal) == .available)
    await #expect(throws: RecordMemoError.mealAvailabilityChanged) {
      try await storage.discardMealMemoDraft(
        meal, expectedRevision: newRevision, atMs: fixtureTime + 4, onlyIfGone: true)
    }
    let visible = try #require(try await storage.mealMemoDrafts().first)
    #expect(visible.isMealAvailable)
    guard case .read(let resumed) = visible.draft else {
      Issue.record("Draft could not be reopened")
      return
    }
    #expect(resumed.payload == input && resumed.revision == newRevision)
    #expect(try await storage.recordSignOutSummary().hasDraft)
  }

  @Test func removedMealKeepsCopyableDraftAfterTheReadFinishes() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    var input = RecordMealMemoDraftPayload(
      start: try #require(try await storage.openMealMemo(meal).context))
    input.text = "copyable input"  // check-literals: allow test input
    let revision = try await storage.writeMealMemoDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    let values = try await storage.observeMealMemoPresence(meal)
    var iterator = values.makeAsyncIterator()
    #expect(try await iterator.next() == .available)
    let refresh = try await storage.beginSyncMissingPhotoCheck()
    let deletion = try removal(capture)
    try await receive(
      storage, epoch: epoch, entries: [change(1, kind: "remove", op: deletion.op, body: deletion)])
    #expect(try await iterator.next() == .waitingForSync)
    try await storage.finishSyncRead(through: 1, atMs: fixtureTime + 1)
    try await storage.finishSyncMissingPhotoCheck(refresh, epoch: epoch)
    #expect(try await iterator.next() == .gone)
    let reopened = try await storage.openMealMemo(meal)
    #expect(reopened.context == nil)
    guard case .read(let draft) = reopened.draft else {
      Issue.record("Removed meal lost its draft")
      return
    }
    #expect(draft.payload == input)
    #expect(try await storage.recordSignOutSummary().hasDraft)
    try await storage.discardMealMemoDraft(
      meal, expectedRevision: revision, atMs: fixtureTime + 2, onlyIfGone: true)
    #expect(try await !storage.recordSignOutSummary().hasDraft)
  }

  @Test func cardRecoveryRanksBothTypesAndRejectsAStaleMemoDiscard() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    var item = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    item.memo = "item draft"
    _ = try await storage.updateItemEditDraft(item, expectedRevision: 0, updatedAt: fixtureTime)
    var memo = RecordMealMemoDraftPayload(
      start: try #require(try await storage.openMealMemo(meal).context))
    memo.text = "meal draft"  // check-literals: allow test input
    let before = try await storage.writeMealMemoDraft(
      memo, expectedRevision: 0, updatedAt: fixtureTime + 1)
    memo.text = "updated in another window"  // check-literals: allow test input
    let latest = try await storage.writeMealMemoDraft(
      memo, expectedRevision: before, updatedAt: fixtureTime)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.discardMealMemoDraft(meal, expectedRevision: before, atMs: fixtureTime + 2)
    }
    let order = try await storage.cardDraftRecoveryOrder()
    #expect(order.map(\.target) == [.mealMemo(meal), .item(capture.itemID)])
    #expect(order.first?.revision == latest)
  }

  @Test func resetReplaysBothTextAndClearWithOriginalBytes() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    let save = try await saveWire(storage, item: capture.itemID)
    let text = try memoBody(meal, at: fixtureTime, value: "fixture")
    let clear = try memoBody(meal, at: fixtureTime + 1, value: nil)
    let changes = try [
      change(2, kind: "mealMemo", op: text.op, body: text),
      change(3, kind: "mealMemo", op: clear.op, body: clear),
    ]
    try await receive(storage, epoch: epoch, entries: [entry(1, save)] + changes)
    let changedEpoch = UUID().recordKey
    try await storage.resetSync(epoch: changedEpoch)
    try await receive(storage, epoch: changedEpoch, entries: [entry(1, save)])
    try await storage.finishSyncRead(through: 1, atMs: recordMilliseconds(.now))
    let sends = try await storage.syncOutboundEdits(
      atMs: recordMilliseconds(.now) + 1, limit: 4, after: nil
    ).flatMap(\.operations)
    #expect(sends.map(\.op) == changes.map(\.op))
    #expect(sends.map(\.body) == changes.compactMap(\.body))
    #expect(sends.map(\.digest) == changes.compactMap(\.digest))
  }

  @Test func decoderUpgradeRestoresRetainedMemoAndChecksItsDigest() async throws {
    let storage = try openStorage()
    let (capture, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    try await receive(
      storage, epoch: epoch, entries: [entry(1, try await saveWire(storage, item: capture.itemID))])
    try await storage.finishSyncRead(through: 1, atMs: fixtureTime)
    let memo = try memoBody(meal, at: fixtureTime, value: "fixture")
    let damaged = try memoBody(meal, at: fixtureTime + 1, value: "fixture damaged")
    let raw = try APICodec.encoder().encode(memo)
    let bad = try APICodec.encoder().encode(damaged)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO retained_changes VALUES (?, ?, 'mealMemo', ?, ?, 'unknown_kind'),
            (?, ?, 'mealMemo', ?, ?, 'unknown_kind');
          UPDATE sync_state SET decoder_version = 2 WHERE account_id = ?
          """,
        arguments: [
          owner, memo.op, raw, OriginalPhoto.digest(raw),
          owner, damaged.op, bad, OriginalPhoto.digest(raw), owner,
        ])
    }
    try await storage.retryUpdatedSyncDecoder()
    #expect(try await storage.mealSnapshot(id: meal)?.memo == memo.memo.value)
    #expect(try await storage.syncStatus().heldCount == 1)
    let sends = try await storage.syncOutboundEdits(
      atMs: recordMilliseconds(.now) + 1, limit: 4, after: nil
    ).flatMap(\.operations)
    #expect(sends.count == 1 && sends.first?.body == String(decoding: raw, as: UTF8.self))
  }

  @Test(arguments: [false, true])
  func sqlBreaksTimestampTiesWithTheHigherOperationID(reverseOrder: Bool) async throws {
    let storage = try openStorage()
    let (_, meal) = try await saved(storage)
    let epoch = try await startSync(storage)
    let ids = try [rid(), rid()].map(\.recordKey).sorted()
    let installID = UUID().recordKey
    let bodies = ids.enumerated().map { index, op in
      MealMemoRecordBody(
        owner: ticket.accountId, op: op, changedAt: recordDate(fixtureTime), mealId: meal.recordKey,
        installId: installID, build: 478, offsetMin: 0,
        memo: .init(value: index == 0 ? "fixture" : nil))
    }
    let ordered = reverseOrder ? Array(bodies.reversed()) : bodies
    let entries = try ordered.enumerated().map { index, body in
      try change(index + 1, kind: "mealMemo", op: body.op, body: body)
    }
    try await receive(storage, epoch: epoch, entries: entries)
    let opened = try await storage.openMealMemo(meal)
    #expect(opened.context?.value == nil && opened.context?.changedAt == fixtureTime)
    #expect(
      try await storage.read { db, owner in
        try String.fetchOne(
          db,
          sql: """
            SELECT op FROM meal_memos WHERE account_id = ? AND meal_id = ?
            ORDER BY changed_at DESC, op DESC LIMIT 1
            """, arguments: [owner, meal.recordKey])
      } == ids.last)
  }

  @Test func competingSaveLeavesMemoOnTheOriginalMeal() async throws {
    let local = try openStorage()
    let remote = try openStorage()
    let (capture, originalMeal) = try await saved(local)
    let (_, canonicalMeal) = try await saved(remote, capture: capture)
    try #require(originalMeal != canonicalMeal)
    _ = try await completeMemo(local, meal: originalMeal, text: "fixture")
    let epoch = try await startSync(local)
    try await receive(
      local, epoch: epoch, entries: [entry(1, try await saveWire(remote, item: capture.itemID))])
    #expect(try await local.mealSnapshot(id: originalMeal) == nil)
    #expect(try await local.mealSnapshot(id: canonicalMeal)?.memo == nil)
    let newcomer = try openStorage()
    let (member, _) = try await saved(newcomer, in: originalMeal)
    try await receive(
      local, epoch: epoch, entries: [entry(2, try await saveWire(newcomer, item: member.itemID))])
    #expect(try await local.mealSnapshot(id: originalMeal)?.memo == "fixture")
    #expect(try await local.mealSnapshot(id: canonicalMeal)?.memo == nil)
  }

  @Test func switchingAccountKeepsMealMemoDraftAndArchivePrivate() async throws {
    let database = try openDatabase()
    let folder = try #require(database.recordsFolder?.deletingLastPathComponent())
    let build = RecordBuild(version: "1", number: 478)
    let first = database.recordStorage(ticket: ticket, build: build)
    let (_, meal) = try await saved(first)
    _ = try await completeMemo(first, meal: meal, text: "fixture")
    let opened = try await first.openMealMemo(meal)
    var input = RecordMealMemoDraftPayload(start: try #require(opened.context))
    input.text = "fixture unfinished"  // check-literals: allow test input
    _ = try await first.writeMealMemoDraft(
      input, expectedRevision: opened.revision, updatedAt: fixtureTime)
    let tree = folder.appending(path: "honome.unreadable-fixture.sqlite.records")
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let archive = try SQLiteAccountDatabase.connect(path: tree.deletingPathExtension().path)
    try SQLiteAccountDatabase.migrate(archive)
    try await archive.write { db in
      try db.execute(
        sql: "INSERT INTO meal_memo_drafts VALUES (?, ?, 1, ?, x'00')",
        arguments: [ticket.accountId, meal.recordKey, fixtureTime])
    }
    try archive.close()
    #expect(try await first.recoveryBatches().count == 1)
    let secondTicket = SessionTicket(
      accountId: UUID().recordKey, sessionId: "fixture", generation: 2)
    try database.saveSignIn(
      .init(ticket: secondTicket, subject: "fixture", email: "", signedInAt: .now))
    let second = database.recordStorage(ticket: secondTicket, build: build)
    #expect(try await second.mealSnapshot(id: meal) == nil)
    #expect(try await second.mealMemoDrafts().isEmpty)
    #expect(try await second.recoveryBatches().isEmpty)
    let returningTicket = SessionTicket(
      accountId: ticket.accountId, sessionId: "fixture", generation: 3)
    try database.saveSignIn(
      .init(ticket: returningTicket, subject: "fixture", email: "", signedInAt: .now))
    let returning = database.recordStorage(ticket: returningTicket, build: build)
    #expect(try await returning.mealSnapshot(id: meal)?.memo == "fixture")
    let restored = try #require(try await returning.mealMemoDrafts().first)
    guard case .read(let draft) = restored.draft else {
      Issue.record("Draft could not be read")
      return
    }
    #expect(draft.payload == input)
    #expect(try await returning.recoveryBatches().count == 1)
  }

  private func entry(_ seq: Int, _ wire: RecordsCommitRequestOperationsItem)
    -> RecordsChangesResponseEntriesItem
  {
    .init(seq: seq, op: wire.op, kind: wire.kind.rawValue, body: wire.body, digest: wire.digest)
  }

  private func completeMemo(_ storage: RecordStorage, meal: UUID, text: String) async throws
    -> RecordMealMemoCompletion
  {
    let opened = try await storage.openMealMemo(meal)
    var input = RecordMealMemoDraftPayload(start: try #require(opened.context))
    input.text = text
    return try await storage.completeMealMemo(
      input, expectedRevision: opened.revision, atMs: fixtureTime + 1, offsetMinutes: 0)
  }
}
