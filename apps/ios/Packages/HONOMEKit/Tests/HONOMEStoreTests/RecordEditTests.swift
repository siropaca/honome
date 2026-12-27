import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite struct RecordEditTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let label = "名前なし"

  @Test func editorDoesNotKeepAFocusOnlyDraftAndChecksItsRevisionBeforeClearing() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var focused = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    focused.focus = .name
    let clean = focused
    #expect(
      try await storage.updateItemEditDraft(clean, expectedRevision: 0, updatedAt: fixtureTime) == 0
    )
    #expect(try await storage.itemEditDraft(capture.itemID) == nil)
    var edited = clean
    edited.name = "fixture"
    let revision = try await storage.updateItemEditDraft(
      edited, expectedRevision: 0, updatedAt: fixtureTime)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.updateItemEditDraft(clean, expectedRevision: 0, updatedAt: fixtureTime)
    }
    #expect(try await storage.itemEditDraft(capture.itemID)?.payload.name == "fixture")
    let cleared = try await storage.updateItemEditDraft(
      clean, expectedRevision: revision, updatedAt: fixtureTime)
    #expect(cleared == revision + 1)
    #expect(try await storage.itemEditDraft(capture.itemID) == nil)
  }

  @Test func cardUsesFrozenValuesAndWritesOneEdit() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let itemID = capture.itemID
    let opened = try await storage.itemEditContext(itemID)
    var draft = RecordEditDraftPayload(start: opened)
    draft.name = "  dish  "
    draft.memo = " \r\n"
    draft.setFeeling(.like, answeredAt: fixtureTime - 1)
    try await writeDraft(storage, draft, updatedAt: fixtureTime)
    let result = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime + 1, offsetMinutes: 540)
    #expect(result == .saved)
    #expect(try await storage.itemEditDraft(itemID) == nil)
    let item = try #require(
      try await storage.recordSnapshot(req(fixtureTime + 1, sheet: saved.mealID)).sheet?.items.first
    )
    #expect(item.name == "dish")
    #expect(item.memo == " \n")
    #expect(item.feeling == .like)
    #expect(item.feelingAnsweredAt == fixtureTime - 1)
    #expect(item.editFields.name.changedAt == fixtureTime + 1)
    let bytes = try #require(
      try await storage.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'edit'",
          arguments: [owner])
      })
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(
      Set(json.keys) == [
        "owner", "op", "kind", "itemId", "installId", "build", "changedAt",
        "offsetMin", "name", "memo", "feeling",
      ])
    #expect(json["changedAt"] as? String == "2027-01-15T08:00:00.001Z")
  }

  @Test func oversizedCompletionPreservesDraftAndPlace() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let opened = try await storage.itemEditContext(capture.itemID)
    var draft = RecordEditDraftPayload(start: opened)
    draft.memo = String(repeating: "🍵", count: 16_384)
    draft.placeSelection = .init(mealID: opened.mealID, place: .home, parentDecisionID: nil)
    try await writeDraft(storage, draft, updatedAt: fixtureTime)
    let oversized = draft
    await #expect(throws: RecordEditError.operationTooLarge) {
      try await completeDraft(
        storage, oversized, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    }
    #expect(try await storage.itemEditDraft(capture.itemID)?.payload == draft)
    #expect(
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM outbox WHERE account_id = ? AND kind IN ('edit', 'place')",
          arguments: [owner])
      } == 0)
  }

  @Test func acceptsExactlyTheWireByteLimit() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.memo = "x"
    _ = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    let overhead = try #require(try await latestEditSize(storage)) - 1
    draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.memo = String(repeating: "a", count: RecordLimits.operationBytes - overhead)
    let at = fixtureTime + 1
    #expect(
      try await completeDraft(storage, draft, unnamedLabel: label, atMs: at, offsetMinutes: 0)
        == .saved)
    #expect(try await latestEditSize(storage) == RecordLimits.operationBytes)
    draft.memo += "a"
    let oversized = draft
    await #expect(throws: RecordEditError.operationTooLarge) {
      try await completeDraft(
        storage, oversized, unnamedLabel: label, atMs: at + 1, offsetMinutes: 0)
    }
    #expect(try await queuedEditOps(storage).count == 2)
  }

  private func latestEditSize(_ storage: RecordStorage) async throws -> Int? {
    try await storage.read { db, owner in
      try Int.fetchOne(
        db,
        sql: """
          SELECT length(body) FROM outbox WHERE account_id = ? AND kind = 'edit'
          ORDER BY enqueued_at DESC LIMIT 1
          """, arguments: [owner])
    }
  }

  @Test func underPhotoReplacesAndThenReturnsToStart() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    #expect(round.start.value == nil)
    try await storage.saveUnderPhotoFeeling(.like, in: round, atMs: fixtureTime, offsetMinutes: 0)
    let first = try #require(try await queuedEditOps(storage).first)
    #expect(await storage.excludedItemEditOps() == [first])
    try await storage.saveUnderPhotoFeeling(
      .love, in: round, atMs: fixtureTime + 1, offsetMinutes: 0)
    let second = try #require(try await queuedEditOps(storage).first)
    #expect(first != second)
    #expect(try await queuedEditOps(storage) == [second])
    #expect(await storage.excludedItemEditOps() == [second])
    try await storage.saveUnderPhotoFeeling(nil, in: round, atMs: fixtureTime + 2, offsetMinutes: 0)
    #expect(try await queuedEditOps(storage).isEmpty)
    #expect(await storage.excludedItemEditOps().isEmpty)
    await storage.finishUnderPhotoFeeling(round)
    #expect(try await storage.itemEditContext(capture.itemID).fields.feeling.value == nil)
  }

  @Test func localRemovalKeepsTheDraft() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.name = "dish"
    _ = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    try await writeDraft(storage, draft, updatedAt: fixtureTime)
    _ = try await storage.removeItem(
      capture.itemID, request: req(fixtureTime + 1, sheet: saved.mealID))
    #expect(try await queuedEditOps(storage).isEmpty)
    #expect(try await storage.itemEditDraft(capture.itemID)?.payload == draft)
    #expect(
      try await completeDraft(
        storage, draft, unnamedLabel: label, atMs: fixtureTime + 1, offsetMinutes: 0) == .itemGone)
  }

  @Test func textNormalizationMatchesJavaScriptByCodePoint() throws {
    #expect(
      try normalizeItemName("\u{feff}\u{3000}\tか\u{3099} \n", unnamedLabel: label)?.utf8
        .elementsEqual("か\u{3099}".utf8) == true)
    #expect(try normalizeItemName(" \(label) ", unnamedLabel: label) == nil)
    #expect(try normalizeItemName("\u{85}", unnamedLabel: label) == "\u{85}")
    #expect(try normalizeItemMemo(" \r\n\r\u{2028}\u{2029} ") == " \n\n\n\n ")
    #expect(throws: ItemEditValueError.invalidText) { try normalizeItemMemo("a\0b") }
  }

  @Test func unchangedCardKeepsAConcurrentEditAndOnlyClearsTheDraft() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let opened = try await storage.itemEditContext(capture.itemID)
    var draft = RecordEditDraftPayload(start: opened)
    draft.name = "  \(label)  "
    let op = try rid().recordKey
    let key = capture.itemID.recordKey
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO item_edits VALUES (?, ?, 'memo', ?, 'received', ?, NULL)",
        arguments: [owner, op, key, fixtureTime + 500])
    }
    try await writeDraft(storage, draft, updatedAt: fixtureTime)
    let result = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime + 1, offsetMinutes: 0)
    #expect(result == .unchanged)
    #expect(try await storage.itemEditDraft(capture.itemID) == nil)
    #expect(try await queuedEditOps(storage).isEmpty)
    #expect(try await storage.itemEditContext(capture.itemID).fields.memo.value == "received")

    draft.name = "only the name"
    #expect(
      try await completeDraft(
        storage, draft, unnamedLabel: label, atMs: fixtureTime + 2, offsetMinutes: 0) == .saved)
    let fields = try await storage.itemEditContext(capture.itemID).fields
    #expect(fields.name.value == "only the name")
    #expect(fields.name.changedAt == fixtureTime + 2)
    #expect(fields.memo.value == "received")
    #expect(fields.memo.changedAt == fixtureTime + 500)
  }

  @Test func cardUsesPlaceAncestryAndRequiresReselectionAfterMovingMeals() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let joining = try cap(fixtureTime + 1)
    _ = try await take(storage, joining)
    let start = try await storage.itemEditContext(capture.itemID)
    var draft = RecordEditDraftPayload(start: start)
    draft.name = "dish"
    draft.placeSelection = .init(mealID: saved.mealID, place: .home, parentDecisionID: nil)
    let earlier = try await storage.changeMealPlace(
      mealID: saved.mealID, shownDecisionID: nil, place: .noPlace, atMs: fixtureTime + 2)
    let result = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime + 3, offsetMinutes: 0)
    #expect(result == .saved)
    let branches = try await storage.read { db, owner in
      try Row.fetchAll(
        db,
        sql: """
          SELECT d.kind, d.previous_id, d.save_id, d.origin, d.surface,
            (SELECT count(*) FROM outbox_items x WHERE x.account_id = d.account_id
              AND x.op = d.decision_id) AS affected
          FROM place_decisions d WHERE d.account_id = ? ORDER BY d.local_order
          """, arguments: [owner]
      ).map { row in
        (
          kind: row["kind"] as String, parent: row["previous_id"] as String?,
          save: row["save_id"] as String?, origin: row["origin"] as String,
          surface: row["surface"] as String, affected: row["affected"] as Int
        )
      }
    }
    #expect(branches.count == 2)
    let card = try #require(branches.last)
    #expect(card.kind == "home")
    #expect(card.parent == nil)
    #expect(card.save == nil)
    #expect(card.origin == "user")
    #expect(card.surface == "sheet")
    #expect(card.affected == 2)
    let snapshot = try await storage.recordSnapshot(req(fixtureTime + 3, sheet: saved.mealID))
    let shown = try #require(snapshot.sheet)
    guard case .decided(let decision, _) = shown.place else {
      Issue.record("Expected a committed place")
      return
    }
    #expect(decision.decisionId == earlier.recordKey)

    let newMeal = try rid().recordKey
    try await storage.write { db, owner in
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, newMeal])
      try db.execute(
        sql: "UPDATE memberships SET meal_id = ? WHERE account_id = ? AND item_id = ?",
        arguments: [newMeal, owner, capture.itemID.recordKey])
    }
    draft.memo = "unsaved"
    try await writeDraft(storage, draft, updatedAt: fixtureTime + 4)
    let waiting = draft
    await #expect(throws: RecordEditError.placeSelectionRequired) {
      try await completeDraft(
        storage, waiting, unnamedLabel: label, atMs: fixtureTime + 4, offsetMinutes: 0)
    }
    #expect(try await storage.itemEditDraft(capture.itemID)?.payload == waiting)
    #expect(try await storage.itemEditContext(capture.itemID).fields.memo.value == nil)
  }

  @Test func draftReadsAcrossWindowsAndRejectsOlderRevisions() async throws {
    let (storage, window) = try openWindows()
    let first = try cap()
    let second = try cap(fixtureTime + 1)
    _ = try await take(storage, first)
    _ = try await take(storage, second)
    var changed = RecordEditDraftPayload(start: try await storage.itemEditContext(first.itemID))
    let original = changed
    let firstRevision = try await storage.writeItemEditDraft(
      original, expectedRevision: 0, updatedAt: fixtureTime)
    let next = RecordEditDraftPayload(start: try await window.itemEditContext(second.itemID))
    _ = try await window.writeItemEditDraft(next, expectedRevision: 0, updatedAt: fixtureTime + 1)
    changed.memo = "updated after the clock moved backward"
    let latest = changed
    let newRevision = try await window.writeItemEditDraft(
      latest, expectedRevision: firstRevision, updatedAt: fixtureTime - 10_000)
    #expect(newRevision == firstRevision + 1)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.writeItemEditDraft(
        original, expectedRevision: firstRevision, updatedAt: fixtureTime + 20_000)
    }
    let drafts = try await storage.itemEditDrafts()
    let updated = try #require(try await storage.itemEditDraft(first.itemID))
    #expect(updated.updatedAt == fixtureTime + 2)
    #expect(drafts.first == .read(updated))
    #expect(updated.payload == latest)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.discardItemEditDraft(first.itemID, expectedRevision: firstRevision)
    }
    try await window.discardItemEditDraft(first.itemID, expectedRevision: newRevision)
    #expect(try await storage.itemEditDrafts().count == 1)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.writeItemEditDraft(
        original, expectedRevision: newRevision, updatedAt: fixtureTime + 30_000)
    }
  }

  @Test func completionInvalidatesDelayedDraftWritesAndCompletion() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var pending = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    pending.name = "saved"
    let draft = pending
    let revision = try await storage.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.completeItemEdit(
        draft, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    }
    _ = try await storage.completeItemEdit(
      draft, expectedRevision: revision, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.writeItemEditDraft(
        draft, expectedRevision: revision, updatedAt: fixtureTime + 1)
    }
    #expect(try await storage.itemEditDraft(capture.itemID) == nil)
    #expect(try await storage.itemEditDraftRevision(capture.itemID) == revision + 1)
  }

  @Test func unreadableDraftIsListedAndMustBeDiscardedExplicitly() async throws {
    let storage = try openStorage()
    let good = try cap()
    let bad = try cap(fixtureTime + 1)
    _ = try await take(storage, good)
    _ = try await take(storage, bad)
    let first = RecordEditDraftPayload(start: try await storage.itemEditContext(good.itemID))
    let second = RecordEditDraftPayload(start: try await storage.itemEditContext(bad.itemID))
    _ = try await storage.writeItemEditDraft(first, expectedRevision: 0, updatedAt: fixtureTime)
    let revision = try await storage.writeItemEditDraft(
      second, expectedRevision: 0, updatedAt: fixtureTime + 1)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE edit_drafts SET payload = x'00' WHERE account_id = ? AND item_id = ?",
        arguments: [owner, bad.itemID.recordKey])
    }
    let intact = try #require(try await storage.itemEditDraft(good.itemID))
    #expect(
      try await storage.itemEditDrafts() == [
        .unreadable(itemID: bad.itemID.recordKey, revision: revision), .read(intact),
      ])
    await #expect(throws: RecordEditError.unreadableDraft) {
      try await storage.writeItemEditDraft(
        second, expectedRevision: revision, updatedAt: fixtureTime + 2)
    }
    try await storage.discardItemEditDraft(
      itemKey: bad.itemID.recordKey, expectedRevision: revision)
    #expect(try await storage.itemEditDrafts() == [.read(intact)])
  }

  @Test func finishReleasesSyncExclusionEvenWhenUsageFails() async throws {
    let (storage, window) = try openWindows()
    let capture = try cap()
    _ = try await take(storage, capture)
    let epoch = UUID().recordKey
    let save = try await saveBody(storage, capture)
    let entry = RecordSyncPerformanceTests.entry(
      1, save.op, "save", try APICodec.encoder().encode(save))
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, entries: [entry], more: false),
      through: 1)
    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    try await storage.saveUnderPhotoFeeling(.love, in: round, atMs: fixtureTime, offsetMinutes: 0)
    #expect(
      try await window.syncOutbound(atMs: fixtureTime, excluding: [])
        .isEmpty)
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER reject_round_usage BEFORE INSERT ON usage_events
          BEGIN SELECT RAISE(ROLLBACK, 'fixture'); END
          """)
    }
    let consent = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    await window.finishUnderPhotoFeeling(itemID: capture.itemID, usage: consent)
    let batches = try await storage.syncOutbound(
      atMs: fixtureTime, excluding: [])
    #expect(batches.flatMap(\.operations).map { $0.kind.rawValue } == ["edit"])
    #expect(try await usageNames(storage).isEmpty)
    let next = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    await storage.finishUnderPhotoFeeling(round)
    await storage.finishUnderPhotoFeeling(next)
  }

  @Test func finishReleasesExclusionWithClosedDatabase() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let capture = try cap()
    _ = try await take(storage, capture)
    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    try await storage.saveUnderPhotoFeeling(.like, in: round, atMs: fixtureTime, offsetMinutes: 0)
    let before = await storage.excludedItemEditOps()
    #expect(before.count == 1)
    try database.queue.close()
    let consent = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    await storage.finishUnderPhotoFeeling(round, usage: consent)
    let after = await storage.excludedItemEditOps()
    #expect(after.isEmpty)
  }

  @Test func pruneKeepsTheShopSelectedInAnEditDraft() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let shown = try await take(storage, capture)
    let shop = try rid().recordKey
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO shops VALUES (?,?,?,?,?,NULL,1,2,5,?,'device',0)",
        arguments: [owner, shop, "fixture", fixtureTime, shown.mealID.recordKey, fixtureTime])
    }
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.placeSelection = .init(
      mealID: shown.mealID, place: .shop(try #require(UUID(uuidString: shop))),
      parentDecisionID: nil)
    let revision = try await storage.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime)
    try await storage.writeReceiving { try $0.pruneUnusedPlaces() }
    #expect(try await shopLatitude(storage, shop: shop) == 1)
    try await storage.discardItemEditDraft(capture.itemID, expectedRevision: revision)
    try await storage.writeReceiving { try $0.pruneUnusedPlaces() }
    #expect(try await shopLatitude(storage, shop: shop) == nil)
  }

  private func shopLatitude(_ storage: RecordStorage, shop: String) async throws -> Double? {
    try await storage.read { db, owner in
      try Double.fetchOne(
        db, sql: "SELECT lat FROM shops WHERE account_id = ? AND shop_id = ?",
        arguments: [owner, shop])
    }
  }

  @Test func nulUsesTheRecordEditError() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var pending = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    pending.name = "a\0b"
    let draft = pending
    await #expect(throws: RecordEditError.invalidText) {
      try await storage.completeItemEdit(
        draft, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    }
    #expect(try await queuedEditOps(storage).isEmpty)
  }

  @Test func underPhotoReplacementRollsBackAndExclusionSpansWindows() async throws {
    let (storage, window) = try openWindows()
    let capture = try cap()
    _ = try await take(storage, capture)
    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    await #expect(throws: RecordEditError.feelingInProgress) {
      try await window.beginUnderPhotoFeeling(itemID: capture.itemID)
    }
    try await storage.saveUnderPhotoFeeling(.like, in: round, atMs: fixtureTime, offsetMinutes: 0)
    let first = try #require(try await queuedEditOps(window).first)
    #expect(await window.excludedItemEditOps() == [first])
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER reject_edit BEFORE INSERT ON item_edits
          BEGIN SELECT RAISE(ABORT, 'fixture'); END
          """)
    }
    await #expect(throws: DatabaseError.self) {
      try await storage.saveUnderPhotoFeeling(
        .love, in: round, atMs: fixtureTime + 1, offsetMinutes: 0)
    }
    #expect(try await queuedEditOps(window) == [first])
    #expect(await window.excludedItemEditOps() == [first])
    try await storage.write { db, owner in
      try db.execute(sql: "DROP TRIGGER reject_edit")
      try db.execute(
        sql: "UPDATE outbox SET attempts = 1 WHERE account_id = ? AND op = ?",
        arguments: [owner, first])
    }
    await #expect(throws: RecordEditError.feelingAlreadySent) {
      try await storage.saveUnderPhotoFeeling(
        .love, in: round, atMs: fixtureTime + 2, offsetMinutes: 0)
    }
    #expect(try await queuedEditOps(window) == [first])
    await storage.finishUnderPhotoFeeling(round)
    #expect(await window.excludedItemEditOps().isEmpty)
    #expect(try await window.itemEditContext(capture.itemID).fields.feeling.value == .like)
  }

  @Test func receivedRemovalRedactsBothQueuesAndPreservesTheDraft() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.name = "dish"
    _ = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    try await writeDraft(storage, draft, updatedAt: fixtureTime)
    let op = try #require(try await queuedEditOps(storage).first)
    let bytes = try #require(
      try await storage.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [owner, op])
      })
    let epoch = UUID().recordKey
    let removalOp = try rid().recordKey
    let now = recordDate(fixtureTime + 100)
    let body = RemoveRecordBody(
      owner: ticket.accountId, op: removalOp, changedAt: now, itemId: capture.itemID.recordKey,
      removedAt: now, photoId: capture.photoID.recordKey)
    let removal = RecordSyncPerformanceTests.entry(
      2, removalOp, "remove", try APICodec.encoder().encode(body))
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    // The unknown incoming edit uses its own op, so the pending local edit survives until removal.
    let unknownOp = try rid().recordKey
    let remoteBytes = Data(
      String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: op, with: unknownOp).utf8)
    let unknown = RecordSyncPerformanceTests.entry(1, unknownOp, "edit", remoteBytes)
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, entries: [unknown], more: false),
      through: 1)
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO retained_changes VALUES (?, ?, 'edit', ?, ?, 'unknown_kind')",
        arguments: [owner, unknownOp, remoteBytes, unknown.digest])
    }
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, entries: [removal], more: false),
      through: 2)
    let inbox = try #require(
      try await storage.read { db, owner in
        try Row.fetchOne(
          db, sql: "SELECT * FROM inbox WHERE account_id = ? AND seq = 1",
          arguments: [owner]
        ).map { row in
          (
            raw: row["raw"] as Data?, applied: row["applied"] as Bool,
            reason: row["reason"] as String?, digest: row["digest"] as String?,
            item: row["suppressed_item_id"] as String?
          )
        }
      })
    #expect(inbox.raw == nil)
    #expect(inbox.applied)
    #expect(inbox.reason == nil)
    #expect(inbox.digest == unknown.digest)
    #expect(inbox.item == capture.itemID.recordKey)
    #expect(
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM retained_changes WHERE account_id = ?", arguments: [owner])
      } == 0)
    #expect(try await queuedEditOps(storage).isEmpty)
    #expect(try await storage.itemEditDraft(capture.itemID)?.payload == draft)
  }

  @Test func usageRecordsOnlyFinalValuesWithConsentAndDoesNotBlockSaving() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let consent = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    try await storage.saveUnderPhotoFeeling(.like, in: round, atMs: fixtureTime, offsetMinutes: 0)
    try await storage.saveUnderPhotoFeeling(
      .love, in: round, atMs: fixtureTime + 1, offsetMinutes: 0)
    #expect(try await usageNames(storage).isEmpty)
    await storage.finishUnderPhotoFeeling(round, usage: consent)
    #expect(try await usageNames(storage) == ["feelingSet"])
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.name = "dish"
    draft.setFeeling(nil, answeredAt: fixtureTime + 2)
    _ = try await completeDraft(
      storage, draft, unnamedLabel: label, atMs: fixtureTime + 2, offsetMinutes: 0, usage: consent)
    #expect(try await usageNames(storage) == ["feelingSet", "feelingCleared", "nameSet"])

    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER reject_usage BEFORE INSERT ON usage_events
          BEGIN SELECT RAISE(ROLLBACK, 'fixture'); END
          """)
    }
    var again = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    again.setFeeling(.okay, answeredAt: fixtureTime + 3)
    #expect(
      try await completeDraft(
        storage, again, unnamedLabel: label, atMs: fixtureTime + 3, offsetMinutes: 0, usage: consent
      )
        == .saved)
    #expect(try await storage.itemEditContext(capture.itemID).fields.feeling.value == .okay)
    #expect(try await usageNames(storage).count == 3)
  }

  private func usageNames(_ storage: RecordStorage) async throws -> [String] {
    try await storage.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT name FROM usage_events WHERE account_id = ? AND detail IS NULL AND answer IS NULL
          ORDER BY rowid
          """, arguments: [owner])
    }
  }

  private func writeDraft(
    _ storage: RecordStorage, _ payload: RecordEditDraftPayload, updatedAt: Int64
  ) async throws {
    let revision = try await storage.itemEditDraftRevision(payload.start.itemID)
    _ = try await storage.writeItemEditDraft(
      payload, expectedRevision: revision, updatedAt: updatedAt)
  }

  private func completeDraft(
    _ storage: RecordStorage, _ payload: RecordEditDraftPayload, unnamedLabel: String, atMs: Int64,
    offsetMinutes: Int, usage: RecordEditUsageConsent? = nil
  ) async throws -> RecordEditCompletion {
    let revision = try await storage.itemEditDraftRevision(payload.start.itemID)
    return try await storage.completeItemEdit(
      payload, expectedRevision: revision, unnamedLabel: unnamedLabel, atMs: atMs,
      offsetMinutes: offsetMinutes, usage: usage)
  }

  private func openWindows() throws -> (RecordStorage, RecordStorage) {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 478)
    return (
      database.recordStorage(ticket: ticket, build: build),
      database.recordStorage(ticket: ticket, build: build)
    )
  }

  private func queuedEditOps(_ storage: RecordStorage) async throws -> [String] {
    try await storage.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT op FROM outbox WHERE account_id = ? AND kind = 'edit' ORDER BY op",
        arguments: [owner])
    }
  }
}
