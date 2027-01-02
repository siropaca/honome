import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

struct RecordArrangementLegacyTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  enum EpochChange: CaseIterable, Sendable {
    case none, beforeReplay, afterReplay
  }

  @Test(arguments: EpochChange.allCases)
  func upgradeReappliesHeldArrangementAndProjectedEdit(epochChange: EpochChange) async throws {
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let database = try #require(
      try files.create(
        build: 1015, at: recordDate(fixtureTime),
        restoring: .init(
          ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime)))
        as? SQLiteAccountDatabase)
    let legacy = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 1015))
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let meal = try await take(legacy, first).mealID
    let secondSave = try await take(legacy, second)
    #expect(secondSave.mealID == meal)
    let draftCapture = try cap(fixtureTime + 2_000)
    _ = try await legacy.protect(jpeg(), capture: draftCapture)
    var originalName = RecordEditDraftPayload(
      start: try await legacy.itemEditContext(second.itemID))
    originalName.name = "original name"  // check-literals: allow test input
    _ = try await legacy.completeItemEdit(
      originalName, expectedRevision: 0, unnamedLabel: "", atMs: fixtureTime + 2_001,
      offsetMinutes: 540)
    var draft = RecordEditDraftPayload(start: try await legacy.itemEditContext(first.itemID))
    draft.memo = "draft memo"  // check-literals: allow test input
    _ = try await legacy.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime + 2_002)
    let pending = try await pendingLocalWork(legacy)
    #expect(pending.count == 3)
    let originalNameOp = try #require(pending.first { $0.kind == "edit" }).op

    let epoch = UUID().recordKey
    let pair = try PairArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 3_000),
      from: meal.recordKey, itemId: first.itemID.recordKey,
      items: [first.itemID.recordKey, second.itemID.recordKey], nameOp: originalNameOp,
      feelingOp: nil)
    let raw = try APICodec.encoder().encode(pair)
    let editedName = "paired name"  // check-literals: allow test input
    let edit = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 4_000),
      itemId: first.itemID.recordKey, pairOp: pair.op, installId: install.recordKey,
      build: 1016, offsetMin: 540, name: .init(value: editedName))
    let editEntry = try RecordSyncPerformanceTests.entry(
      2, edit.op, "edit", APICodec.encoder().encode(edit))
    try await legacy.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, needPhotoIds: [], more: false))
    // A 1015 inbox preserved the bytes of an unknown arrange and continued applying edits.
    try await legacy.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
          VALUES (?, 1, ?, 'arrange', ?, ?, 'unknown_kind', 0)
          """, arguments: [owner, pair.op, raw, OriginalPhoto.digest(raw)])
      try db.execute(
        sql: "UPDATE sync_state SET cursor = 1, anchor = ? WHERE account_id = ?",
        arguments: [pair.op, owner])
    }
    try await legacy.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 2, entries: [editEntry], more: false),
      through: 2)
    try await legacy.finishSyncRead(through: 2, atMs: fixtureTime + 5_000)
    let holdReason = try await legacy.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT reason FROM inbox WHERE account_id = ? AND op = ? AND applied = 0",
        arguments: [owner, pair.op])
    }
    #expect(holdReason == "unknown_kind")
    #expect(try await legacy.itemEditContext(first.itemID).fields.name.value == editedName)

    let originals = try await [
      legacy.originalURL(for: first), legacy.originalURL(for: second),
      legacy.originalURL(for: draftCapture),
    ]
    let bytes = try originals.map { try Data(contentsOf: $0) }
    await legacy.stopPreviewWork()
    try await database.queue.write { db in
      try removeV10Schema(db)
      try db.execute(
        sql: """
          DROP VIEW record_meal_items;
          DROP VIEW record_memberships;
          DROP TABLE write_drafts;
          DROP TABLE arranged_items;
          DROP TABLE arrangements;
          ALTER TABLE item_edits DROP COLUMN pair_op;
          UPDATE sync_state SET decoder_version = 3;
          DELETE FROM grdb_migrations WHERE identifier IN ('v8', 'v9');
          """)
    }
    try database.queue.close()

    guard case .ready(let opened) = try files.openExisting(),
      let upgraded = opened as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    let storage = upgraded.recordStorage(ticket: ticket, build: .init(version: "1", number: 1016))
    if epochChange == .beforeReplay {
      try await storage.resetSync(epoch: UUID().recordKey)
    }
    try await storage.retryUpdatedSyncDecoder()
    if epochChange == .afterReplay {
      try await storage.resetSync(epoch: UUID().recordKey)
    }
    if epochChange != .none {
      // This stream lost both confirmations. The original bytes must be available for replay.
      try await storage.finishSyncRead(through: 0, atMs: fixtureTime + 6_000)
      let replay = try await storage.read { db, owner in
        let row = try Row.fetchOne(
          db, sql: "SELECT op, body FROM outbox WHERE account_id = ? AND kind = 'arrange'",
          arguments: [owner])
        return (row?["op"] as String?, row?["body"] as Data?)
      }
      #expect(replay.0 == pair.op)
      #expect(replay.1 == raw)
      let targets = try await storage.read { db, owner in
        try String.fetchAll(
          db, sql: "SELECT item_id FROM outbox_items WHERE account_id = ? AND op = ?",
          arguments: [owner, pair.op])
      }
      #expect(Set(targets) == Set(pair.items))
    } else {
      #expect(try await storage.syncPosition().cursor == 2)
      #expect(try await storage.syncPosition().anchor == edit.op)
    }
    try await storage.retryUpdatedSyncDecoder()
    #expect(try await storage.syncStatus().unreadableItemCount == 0)
    #expect(try await storage.syncStatus().heldCount == 0)
    let projected = try await storage.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT pair_op FROM item_edits WHERE account_id = ? AND op = ?",
        arguments: [owner, edit.op])
    }
    #expect(projected == pair.op)
    let snapshot = try #require(try await storage.mealSnapshot(id: meal))
    #expect(snapshot.items.map(\.id) == [first.itemID])
    #expect(snapshot.items.first?.photos.map(\.photoID) == [first.photoID, second.photoID])
    #expect(snapshot.items.first?.name == editedName)
    #expect(try await pendingLocalWork(storage) == pending)
    #expect(try originals.map { try Data(contentsOf: $0) } == bytes)
    #expect(try await storage.itemEditDraft(first.itemID)?.payload == draft)
    #expect(
      try await storage.resumeRecordSelection(itemID: draftCapture.itemID).capture.context
        == draftCapture)
  }

  private struct LocalWork: Equatable, FetchableRecord, Decodable, Sendable {
    let op: String
    let kind: String
    let body: Data
  }

  private func pendingLocalWork(_ storage: RecordStorage) async throws -> [LocalWork] {
    try await storage.read { db, owner in
      try LocalWork.fetchAll(
        db,
        sql: """
          SELECT op, kind, body FROM outbox WHERE account_id = ?
            AND kind IN ('save', 'edit') AND replay_order IS NULL ORDER BY op
          """, arguments: [owner])
    }
  }
}
