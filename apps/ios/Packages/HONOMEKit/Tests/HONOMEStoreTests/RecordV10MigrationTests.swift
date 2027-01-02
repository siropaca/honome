import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

func removeV10Schema(_ db: Database) throws {
  try db.execute(
    sql: """
      DROP TABLE pick_drafts;
      DROP TABLE unreadable_drafts;
      DROP TABLE photo_sources;
      DROP TABLE photo_locations;
      DROP INDEX photos_by_sha256;
      DROP INDEX roll_jobs_by_local_id;
      DROP INDEX outbox_by_save_group;
      DROP INDEX local_photos_by_save_group;
      ALTER TABLE memberships DROP COLUMN counts_as_latest;
      ALTER TABLE outbox DROP COLUMN save_group;
      ALTER TABLE local_photos DROP COLUMN save_group;
      DELETE FROM grdb_migrations WHERE identifier = 'v10';
      """)
}

struct RecordV10MigrationTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private let build = RecordBuild(version: "1", number: 1177)

  @Test func migrationPreservesRecordsAndRetriesBeforeReceivingACompetingSave() async throws {
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let remembered = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime))
    let database = try #require(
      files.create(build: build.number, at: recordDate(fixtureTime), restoring: remembered)
        as? SQLiteAccountDatabase)
    let storage = database.recordStorage(ticket: ticket, build: build)
    let capture = try cap()
    let original = try await take(storage, capture)
    let later = try cap(fixtureTime + 1)
    let newest = try await take(storage, later, .init(mode: .new))
    let epoch = UUID().recordKey
    let head = RecordsHeadResponse(
      owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false)
    try await storage.acceptSyncHead(head)
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime + 2)
    let meal = try #require(
      try await storage.writeMealContext(
        atMs: fixtureTime + 2, offsetMinutes: 540, mealID: original.mealID)
    ).snapshot
    let written = RecordWriteDraftPayload(
      openedAt: fixtureTime + 2, offsetMinutes: 540,
      entry: .add(to: meal), items: [.init(name: "Fixture")],
      mealChoice: .current)
    let revision = try await storage.updateWriteDraft(
      written, expectedRevision: 0, updatedAt: fixtureTime + 2)
    let added = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: fixtureTime + 3)
    let nextRevision = try await storage.openWriteDraft().revision
    _ = try await storage.updateWriteDraft(
      written, expectedRevision: nextRevision, updatedAt: fixtureTime + 4)
    let unsaved = try cap(fixtureTime + 5)
    _ = try await storage.protect(jpeg(), capture: unsaved)
    let originals = try await [
      storage.originalURL(for: capture), storage.originalURL(for: unsaved),
    ]
    let originalBytes = try originals.map { try Data(contentsOf: $0) }
    await storage.stopPreviewWork()
    let before = try savedRows(database.queue)
    #expect(before["outbox", default: []].count >= 3)
    #expect(before["write_drafts", default: []].count == 1)
    try await database.queue.write { db in
      try removeV10Schema(db)
      // Fail the last statement after the writes and the backfill have already run.
      try db.execute(sql: "CREATE INDEX local_photos_by_save_group ON local_photos (account_id)")
    }
    try database.queue.close()

    #expect(throws: StoreError.migrationFailed) { try files.openExisting() }
    let legacy = try SQLiteAccountDatabase.connect(path: files.file.path)
    #expect(try savedRows(legacy) == before)
    try await legacy.write { db in
      let migrations = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
      #expect(Set(migrations) == Set(SQLiteAccountDatabase.migrations.dropLast()))
      let columns = try db.columns(in: "memberships")
      #expect(!columns.contains { $0.name == "counts_as_latest" })
      #expect(try !db.tableExists("pick_drafts"))
      #expect(try !db.tableExists("photo_sources"))
      try db.execute(sql: "DROP INDEX local_photos_by_save_group")
    }
    try legacy.close()

    guard case .ready(let opened) = try files.openExisting(),
      let current = opened as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    #expect(try savedRows(current.queue) == before)
    #expect(try originals.map { try Data(contentsOf: $0) } == originalBytes)
    let upgraded = current.recordStorage(ticket: ticket, build: build)
    let status = try await upgraded.recordSnapshot(req(unsaved.atMs))
    #expect(status.meal?.id == newest.mealID)
    #expect(
      try await upgraded.resumeRecordSelection(itemID: unsaved.itemID).capture.context == unsaved)
    try await upgraded.read { (db, _) throws -> Void in
      let memberships = try Row.fetchAll(
        db, sql: "SELECT item_id, counts_as_latest FROM memberships")
      let flags = Dictionary(
        uniqueKeysWithValues: memberships.map {
          ($0["item_id"] as String, $0["counts_as_latest"] as Bool)
        })
      #expect(
        flags == [
          capture.itemID.recordKey: true, later.itemID.recordKey: true,
          added.itemID.recordKey: false,
        ])
      #expect(try Int.fetchOne(db, sql: "SELECT count(save_group) FROM outbox") == 0)
      #expect(try Int.fetchOne(db, sql: "SELECT count(save_group) FROM local_photos") == 0)
      #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
    }

    let peer = try openStorage()
    _ = try await take(peer, capture, .init(mode: .new))
    try await peer.acceptSyncHead(head)
    try await upgraded.acceptSyncHead(head)
    let winning = try #require(
      try await peer.syncOutbound(atMs: fixtureTime, excluding: []).first?.operations.first)
    try await upgraded.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        entries: [
          .init(seq: 1, op: winning.op, kind: "save", body: winning.body, digest: winning.digest)
        ], more: false), through: 1, atMs: unsaved.atMs)
    #expect(try await upgraded.syncPosition().cursor == 1)
    try await upgraded.read { (db, _) throws -> Void in
      let row = try #require(
        try Row.fetchOne(
          db, sql: "SELECT save_id, counts_as_latest FROM memberships WHERE item_id = ?",
          arguments: [capture.itemID.recordKey]))
      #expect((row["save_id"] as String) == winning.op)
      #expect((row["counts_as_latest"] as Bool))
    }
  }

  @Test func unnamedPhotoDraftCountsAndOrdersWithoutDecodingItsPayload() async throws {
    let storage = try openStorage()
    let payload = Data(#"{"photos":[{"id":"fixture"}]}"#.utf8)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO pick_drafts (account_id, revision, updated_at, payload) VALUES (?, 1, ?, NULL);
          INSERT INTO pick_drafts (account_id, revision, updated_at, payload) VALUES ('other', 1, ?, ?);
          INSERT INTO unreadable_drafts (account_id, revision, updated_at, payload) VALUES (?, 1, ?, ?);
          """,
        arguments: [owner, fixtureTime, fixtureTime + 100, payload, owner, fixtureTime, payload])
    }
    #expect(try await storage.recordDraftRecoveryOrder().isEmpty)
    #expect(try await !storage.recordSignOutSummary().hasDraft)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE pick_drafts SET payload = ? WHERE account_id = ?", arguments: [payload, owner])
    }
    #expect(try await storage.recordSignOutSummary() == .init(unsentCount: 0, hasDraft: true))
    #expect(try await storage.syncStatus().hasDraft)
    #expect(try await storage.recordDraftRecoveryOrder() == [.pick(revision: 1)])
    let written = RecordWriteDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 540, entry: .plus(currentMeal: nil),
      items: [.init(name: "Fixture")], mealChoice: .new)
    let revision = try await storage.updateWriteDraft(
      written, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await storage.openWriteDraft().draft?.updatedAt == fixtureTime + 1)
    #expect(
      try await storage.recordDraftRecoveryOrder() == [
        .write(revision: revision), .pick(revision: 1),
      ])
  }

  @Test func isolatedPhotoDraftRemainsEligibleForRecovery() async throws {
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let remembered = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime))
    let database = try #require(
      files.create(build: build.number, at: recordDate(fixtureTime), restoring: remembered)
        as? SQLiteAccountDatabase)
    try await database.queue.write { db in
      try db.execute(
        sql:
          "INSERT INTO pick_drafts (account_id, revision, updated_at, payload) VALUES (?, 1, ?, x'00')",
        arguments: [ticket.accountId, fixtureTime])
    }
    try database.queue.close()
    try files.quarantine(at: recordDate(fixtureTime))
    let current = try #require(
      files.create(build: build.number, at: recordDate(fixtureTime), restoring: remembered)
        as? SQLiteAccountDatabase)
    let storage = current.recordStorage(ticket: ticket, build: build)
    let batch = try #require(try await storage.recoveryBatches().first)
    try await storage.acceptSyncHead(
      .init(
        owner: ticket.accountId, epoch: UUID().recordKey, high: 0, needPhotoIds: [], more: false))
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
    _ = try await storage.reconcile(batch)
    #expect(try await storage.recoveryBatches() == [batch])
    #expect(try await storage.recordDraftRecoveryOrder().isEmpty)
  }

  private func savedRows(_ reader: any DatabaseReader) throws -> [String: [Row]] {
    let tables = [
      "items", "photos", "item_photos", "meals", "memberships", "item_edits", "item_locations",
      "drafts", "edit_drafts", "meal_memo_drafts", "write_drafts", "local_photos", "roll_jobs",
      "outbox", "outbox_items", "sync_state",
    ]
    return try reader.read { db in
      try Dictionary(
        uniqueKeysWithValues: tables.map { table in
          let columns = try String.fetchAll(
            db, sql: "SELECT name FROM pragma_table_xinfo(?) ORDER BY cid", arguments: [table]
          )
          .filter { $0 != "counts_as_latest" && $0 != "save_group" }
          .joined(separator: ", ")
          return (
            table,
            try Row.fetchAll(db, sql: "SELECT rowid, \(columns) FROM \(table) ORDER BY rowid")
          )
        })
    }
  }
}
