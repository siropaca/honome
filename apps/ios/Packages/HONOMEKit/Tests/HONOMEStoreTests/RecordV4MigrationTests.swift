import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

struct RecordV4MigrationTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(arguments: ["v3", "v4"])
  func usageMigrationRollsBackAndReopensWithAllRecords(from: String) async throws {
    let directory = workspace.directory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = SQLiteAccountFiles(folder: directory)
    let legacy = try SQLiteAccountDatabase.connect(path: files.file.path)
    let remembered = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "", signedInAt: .now)
    _ = try SQLiteAccountDatabase.make(
      queue: legacy, build: 1, at: .now, restoring: remembered, through: from)
    let originals = try await seedLegacyRecords(legacy, files: files, remembered: remembered)
    let bytes = try originals.map { try Data(contentsOf: $0) }
    try await legacy.write { db in
      try db.execute(
        sql: "INSERT INTO usage_events VALUES (?, 'retained', 'save', 10, NULL, NULL, 1, 10)",
        arguments: [ticket.accountId])
      if from == "v3" {
        try db.execute(
          sql: """
            PRAGMA ignore_check_constraints = ON;
            INSERT INTO usage_events VALUES (?, 'bad', 'invalid', 10, NULL, NULL, 1, 10);
            PRAGMA ignore_check_constraints = OFF;
            """, arguments: [ticket.accountId])
      } else {
        // The name collision fails the last v5 statement, after all copies and schema writes.
        try db.execute(sql: "CREATE INDEX inbox_meal_memos ON inbox(account_id)")
      }
    }
    let beforeFailure = try contents(legacy)
    try legacy.close()
    #expect(throws: StoreError.migrationFailed) { _ = try files.openExisting() }
    let afterFailure = try SQLiteAccountDatabase.connect(path: files.file.path)
    let recovered = try contents(afterFailure)
    #expect(recovered == beforeFailure)
    #expect(try originals.map { try Data(contentsOf: $0) } == bytes)
    try await afterFailure.write {
      if from == "v3" {
        try $0.execute(sql: "DELETE FROM usage_events WHERE event_id = 'bad'")
      } else {
        try $0.execute(sql: "DROP INDEX inbox_meal_memos")
      }
    }
    var expected = try contents(afterFailure)
    if from == "v3" { expected["grdb_migrations"]?.append([.int64(4), .string("v4")]) }
    expected["grdb_migrations"]?.append([.int64(5), .string("v5")])
    expected["grdb_migrations"]?.append([.int64(6), .string("v6")])
    expected["grdb_migrations"]?.append([.int64(7), .string("v7")])
    expected["grdb_migrations"]?.append([.int64(8), .string("v8")])
    expected["meal_memos"] = []
    expected["meal_memo_drafts"] = []
    expected["meal_questions"] = []
    expected["arrangements"] = []
    expected["arranged_items"] = []
    expected["grdb_migrations"]?.append([.int64(9), .string("v9")])
    expected["write_drafts"] = []
    includeV10Tables(in: &expected)
    try afterFailure.close()

    for _ in 0..<2 {
      guard case .ready(let database) = try files.openExisting(),
        let opened = database as? SQLiteAccountDatabase
      else {
        Issue.record("Migrated database did not reopen")
        return
      }
      #expect(try contents(opened.queue) == expected)
      #expect(try originals.map { try Data(contentsOf: $0) } == bytes)
      try opened.queue.close()
    }
  }

  private func seedLegacyRecords(
    _ legacy: DatabaseQueue, files: SQLiteAccountFiles, remembered: RememberedAccount
  ) async throws -> [URL] {
    // Build valid rows and originals with the current save path. The database under test
    // keeps its historical schema, including the absence of v7 sync timing columns.
    let source = files.folder.appending(path: "fixture.sqlite")
    let queue = try SQLiteAccountDatabase.connect(path: source.path)
    _ = try SQLiteAccountDatabase.make(queue: queue, build: 478, at: .now, restoring: remembered)
    let account = SQLiteAccountDatabase(queue: queue, recordsFolder: files.recordsDirectory)
    let storage = account.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let saved = try cap()
    _ = try await take(storage, saved)
    let pending = try cap(fixtureTime + 2_000)
    _ = try await storage.protect(jpeg(), capture: pending)
    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(saved.itemID))
    edit.memo = "fixture edit"  // check-literals: allow test input
    _ = try await storage.writeItemEditDraft(edit, expectedRevision: 0, updatedAt: fixtureTime)
    let originals = try await [storage.originalURL(for: saved), storage.originalURL(for: pending)]
    await storage.stopPreviewWork()
    try queue.close()

    try await legacy.write { db in
      try db.execute(sql: "ATTACH DATABASE ? AS fixture", arguments: [source.path])
      let tables = [
        "items", "photos", "item_photos", "meals", "memberships", "item_locations", "drafts",
        "local_photos", "roll_jobs", "outbox", "outbox_items", "sync_state", "edit_drafts",
      ]
      for table in tables {
        // table_info omits generated columns so SQLite computes them in the destination.
        let columns = try String.fetchAll(
          db, sql: "SELECT name FROM pragma_table_info(?, 'main')", arguments: [table]
        )
        .joined(separator: ", ")
        try db.execute(
          sql: "INSERT INTO main.\(table) (\(columns)) SELECT \(columns) FROM fixture.\(table)")
      }
    }
    return originals
  }

  @Test func build963UpgradePreservesRecordsAndContinuesSync() async throws {
    let directory = workspace.directory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = SQLiteAccountFiles(folder: directory)
    let queue = try SQLiteAccountDatabase.connect(path: files.file.path)
    _ = try SQLiteAccountDatabase.make(
      queue: queue, build: 963, at: recordDate(fixtureTime),
      restoring: .init(ticket: ticket, subject: "fixture", email: "", signedInAt: .now))
    let legacy = SQLiteAccountDatabase(queue: queue, recordsFolder: files.recordsDirectory)
    let storage = legacy.recordStorage(ticket: ticket, build: .init(version: "1", number: 963))
    let confirmed = try cap(fixtureTime - 1_000)
    _ = try await take(storage, confirmed)
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let initial = try #require(
      try await storage.syncOutbound(atMs: fixtureTime, excluding: []).first?.operations.first)
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        entries: [
          .init(seq: 1, op: initial.op, kind: "save", body: initial.body, digest: initial.digest)
        ],
        more: false), through: 1, atMs: fixtureTime)
    try await storage.finishSyncRead(through: 1, atMs: fixtureTime)
    // Build 963 already received and verified this original in its single save commit.
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE local_photos SET confirmed_epoch = ?, needs_upload = 0
          WHERE account_id = ? AND photo_id = ?;
          DELETE FROM outbox WHERE account_id = ? AND op = ?
          """, arguments: [epoch, owner, confirmed.photoID.recordKey, owner, initial.op])
    }

    let saved = try cap()
    let shown = try await take(storage, saved)
    let draft = try cap(fixtureTime + 1_000)
    _ = try await storage.protect(jpeg(), capture: draft)
    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(saved.itemID))
    edit.name = "fixture name"
    let revision = try await storage.writeItemEditDraft(
      edit, expectedRevision: 0, updatedAt: fixtureTime)
    _ = try await storage.completeItemEdit(
      edit, expectedRevision: revision, unnamedLabel: "", atMs: fixtureTime, offsetMinutes: 540)
    edit.memo = "fixture draft"
    let nextRevision = try await storage.itemEditDraftRevision(saved.itemID)
    _ = try await storage.writeItemEditDraft(
      edit, expectedRevision: nextRevision, updatedAt: fixtureTime + 1)
    let context = try #require(try await storage.openMealMemo(shown.mealID).context)
    var memo = RecordMealMemoDraftPayload(start: context)
    memo.text = "fixture meal draft"  // check-literals: allow test input
    _ = try await storage.writeMealMemoDraft(memo, expectedRevision: 0, updatedAt: fixtureTime)
    _ = try await storage.adjustSyncRetry(atMs: fixtureTime, release: false)
    let originals = try await [
      storage.originalURL(for: saved), storage.originalURL(for: draft),
      storage.originalURL(for: confirmed),
    ]
    let bytes = try originals.map { try Data(contentsOf: $0) }
    await storage.stopPreviewWork()
    // Strip the schema additions made after build 963 from this disposable fixture.
    try await queue.write { db in
      try removeV10Schema(db)
      try db.execute(
        sql: """
          ALTER TABLE sync_state DROP COLUMN wait_since;
          ALTER TABLE sync_state DROP COLUMN expired_at;
          ALTER TABLE local_photos DROP COLUMN first_upload;
          ALTER TABLE drafts DROP COLUMN notified_at;
          DROP VIEW record_meal_items;
          DROP VIEW record_memberships;
          DROP TABLE write_drafts;
          DROP TABLE arranged_items;
          DROP TABLE arrangements;
          ALTER TABLE item_edits DROP COLUMN pair_op;
          DELETE FROM grdb_migrations WHERE identifier IN ('v7', 'v8', 'v9')
          """)
    }
    var expected = try contents(queue)
    expected["grdb_migrations"]?.append([.int64(7), .string("v7")])
    expected["grdb_migrations"]?.append([.int64(8), .string("v8")])
    expected["arrangements"] = []
    expected["arranged_items"] = []
    expected["grdb_migrations"]?.append([.int64(9), .string("v9")])
    expected["write_drafts"] = []
    includeV10Tables(in: &expected)
    try queue.close()

    guard case .ready(let database) = try files.openExisting(),
      let opened = database as? SQLiteAccountDatabase
    else {
      Issue.record("The build 963 database did not reopen")
      return
    }
    #expect(try contents(opened.queue) == expected)
    #expect(try originals.map { try Data(contentsOf: $0) } == bytes)
    try await opened.queue.read { db in
      for (table, columns) in Self.newColumns {
        for column in columns {
          #expect(try db.columns(in: table).contains { $0.name == column })
          let nonNull = try Int.fetchOne(db, sql: "SELECT count(\(column)) FROM \(table)")
          #expect(nonNull == 0)
        }
      }
    }
    let current = opened.recordStorage(ticket: ticket, build: .init(version: "1", number: 978))
    let at = fixtureTime + 3_000
    let pending = try #require(try await current.syncOutbound(atMs: at, excluding: []).first)
    let request = try await current.beginSyncCommit(pending, epoch: epoch, atMs: at)
    let wire = try #require(request.operations.first)
    let pendingSave = try APICodec.decoder().decode(
      SaveRecordBody.self, from: Data(wire.body.utf8))
    #expect(request.recordFirst == true)
    #expect(pendingSave.item.itemId == saved.itemID.recordKey)
    let reply = RecordsCommitResponse(
      owner: ticket.accountId, epoch: epoch, high: 2,
      results: [
        .init(
          op: wire.op, result: .committed,
          entry: .init(seq: 2, op: wire.op, kind: "save", body: wire.body, digest: wire.digest),
          photoId: nil)
      ])
    try await current.acceptSyncCommit(reply, request: request, atMs: at)
    let repair = try #require(try await current.syncOutbound(atMs: at, excluding: []).first)
    #expect(repair.prepare?.photoId == saved.photoID.recordKey)
    let verification = try await current.beginSyncCommit(repair, epoch: epoch, atMs: at)
    #expect(verification.recordFirst == nil)
    try await current.acceptSyncCommit(reply, request: verification, atMs: at + 1)
    let verified = try await current.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT photo_id FROM local_photos
          WHERE account_id = ? AND confirmed_epoch = ? AND needs_upload = 0
          """, arguments: [owner, epoch])
    }
    #expect(Set(verified) == [saved.photoID.recordKey, confirmed.photoID.recordKey])
    #expect(try originals.map { try Data(contentsOf: $0) } == bytes)
    try opened.queue.close()
  }

  private static let newColumns: [String: Set<String>] = [
    "sync_state": ["wait_since", "expired_at"],
    "local_photos": ["first_upload"],
    "drafts": ["notified_at"],
    "item_edits": ["pair_op"],
  ]

  private func includeV10Tables(in expected: inout [String: [[DatabaseValue.Storage]]]) {
    expected["grdb_migrations"]?.append([.int64(10), .string("v10")])
    for table in ["pick_drafts", "unreadable_drafts", "photo_sources", "photo_locations"] {
      expected[table] = []
    }
  }

  private func contents(_ reader: any DatabaseReader) throws -> [String: [[DatabaseValue.Storage]]]
  {
    try reader.read { db in
      let tables = try String.fetchAll(
        db,
        sql: """
          SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
          """)
      return try Dictionary(
        uniqueKeysWithValues: tables.map { name in
          let table = name.replacingOccurrences(of: "\"", with: "\"\"")
          let rows = try Row.fetchAll(db, sql: "SELECT rowid, * FROM \"\(table)\" ORDER BY rowid")
          let added = (Self.newColumns[name] ?? []).union(["save_group", "counts_as_latest"])
          return (
            name, rows.map { row in row.filter { !added.contains($0.0) }.map { $0.1.storage } }
          )
        })
    }
  }
}

extension RecordV4MigrationTests {
  @Test func usageSchemaAcceptsNewLabelsButRejectsFreeTextAndInvalidAnswers() async throws {
    let storage = try openStorage()
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO usage_events VALUES (?, 'future', 'askAnswered', 0, 'askedCard', NULL, 1, 0);
          INSERT INTO usage_events VALUES (?, 'permission', 'permission', 0, 'location', 'reduced', 1, 0)
          """, arguments: [owner, owner])
      for (name, detail, answer) in [
        ("not a label", "askedPhoto", nil as String?),
        ("askOpened", "askedPhoto\0x", nil),
        ("askOpened", String(repeating: "a", count: 33), nil),
        ("permission", "camera", "reduced"),
        ("permission", "location", nil),
        ("askAnswered", "askedPhoto", "allowed"),
        ("permission", "location", "fixture"),
      ] {
        #expect(throws: DatabaseError.self) {
          try db.execute(
            sql: "INSERT INTO usage_events VALUES (?, 'invalid', ?, 0, ?, ?, 1, 0)",
            arguments: [owner, name, detail, answer])
        }
      }
    }
  }

  @Test func usageWriterRejectsUnknownGeneratedValues() async throws {
    let storage = try openStorage()
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let values:
      [(
        UsageEventsRequestEventsItemName, UsageEventsRequestEventsItemDetail?,
        UsageEventsRequestEventsItemAnswer?
      )] = [
        (.unknown("askShown"), nil, nil),
        (.feelingSet, .unknown("askedPhoto"), nil),
        (.permission, .location, .unknown("fixture")),
        (.feelingSet, .reviewPhoto, nil),
      ]
    for (name, detail, answer) in values {
      try await storage.enqueueUsage(
        .init(
          eventId: rid().recordKey, name: name, occurredAt: recordDate(fixtureTime),
          detail: detail, answer: answer, build: 478),
        wall: fixtureTime, uptimeMs: nil, recorder: "fixture", revision: 1)
    }
    let names = try await storage.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT name FROM usage_events WHERE account_id = ?",
        arguments: [owner])
    }
    #expect(names == ["feelingSet"])
  }
}
