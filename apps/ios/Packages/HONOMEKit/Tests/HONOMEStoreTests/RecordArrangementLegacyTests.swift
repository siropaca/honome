import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

struct RecordArrangementLegacyTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(.enabled(if: syncDecoderVersion == 3))
  func decoderIn1015HoldsArrangeAndAppliesTheNextEdit() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 1015))
    let capture = try cap()
    let originalMeal = try await take(storage, capture).mealID
    let epoch = UUID().recordKey
    let arrangeOp = try rid().recordKey
    let editOp = try rid().recordKey
    let pair = try PairArrangeRecordBody(
      owner: ticket.accountId, op: arrangeOp, changedAt: recordDate(fixtureTime + 1),
      from: originalMeal.recordKey, itemId: capture.itemID.recordKey,
      items: [capture.itemID.recordKey, rid(fixtureTime + 1).recordKey], nameOp: nil, feelingOp: nil
    )
    let raw = try APICodec.encoder().encode(ArrangeRecordBody.pair(pair))
    let arrange = RecordSyncPerformanceTests.entry(1, arrangeOp, "arrange", raw)
    let editedName = "fixture"  // check-literals: allow test input
    let edit = EditRecordBody(
      owner: ticket.accountId, op: editOp, changedAt: recordDate(fixtureTime + 2),
      itemId: capture.itemID.recordKey, pairOp: arrangeOp, installId: install.recordKey,
      build: 1016, offsetMin: 540, name: .init(value: editedName))
    let editEntry = try RecordSyncPerformanceTests.entry(
      2, editOp, "edit", APICodec.encoder().encode(edit))
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 2, entries: [arrange, editEntry], more: false),
      through: 2)
    try await storage.read { db, owner in
      let hold = try #require(
        try Row.fetchOne(
          db,
          sql:
            "SELECT raw, digest, applied, reason, item_id FROM inbox WHERE account_id = ? AND op = ?",
          arguments: [owner, arrangeOp]))
      #expect(hold["raw"] as Data == raw)
      #expect(hold["digest"] as String == arrange.digest)
      #expect(hold["applied"] as Bool == false)
      #expect(hold["reason"] as String == "unknown_kind")
      // The v2 inbox column extracts the ID from the held JSON.
      #expect(hold["item_id"] as String == capture.itemID.recordKey)
    }
    #expect(try await storage.syncPosition().cursor == 2)
    #expect(try await storage.syncStatus().unreadableItemCount == 1)
    #expect(try await storage.itemEditContext(capture.itemID).fields.name.value == edit.name?.value)
    _ = try await storage.removeItem(capture.itemID, request: req(fixtureTime + 3))
    #expect(try await storage.syncStatus().unreadableItemCount == 0)
    let retained = try await storage.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT raw FROM inbox WHERE account_id = ? AND op = ?",
        arguments: [owner, arrangeOp])
    }
    #expect(retained == raw)
  }
}
