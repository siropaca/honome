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
    let v3 = try SQLiteAccountDatabase.connect(path: files.file.path)
    _ = try SQLiteAccountDatabase.make(
      queue: v3, build: 1, at: .now,
      restoring: .init(ticket: ticket, subject: "fixture", email: "", signedInAt: .now),
      through: from)
    let account = SQLiteAccountDatabase(queue: v3, recordsFolder: files.recordsDirectory)
    let storage = account.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let saved = try cap()
    _ = try await storage.protect(jpeg(), capture: saved)
    let request = req(saved.atMs, preview: .init(capture: saved, newMealID: try rid()))
    let shown = try #require(try await storage.recordSnapshot(request).preview)
    _ = try await storage.access { try $0.save(capture: saved, shown: shown, atMs: saved.atMs) }
    let pending = try cap(fixtureTime + 2_000)
    _ = try await storage.protect(jpeg(), capture: pending)
    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(saved.itemID))
    edit.memo = "fixture edit"
    _ = try await storage.writeItemEditDraft(edit, expectedRevision: 0, updatedAt: fixtureTime)
    let originals = try await [storage.originalURL(for: saved), storage.originalURL(for: pending)]
    let bytes = try originals.map { try Data(contentsOf: $0) }
    try await v3.write { db in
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
    let beforeFailure = try contents(v3)
    try v3.close()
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
    expected["meal_memos"] = []
    expected["meal_memo_drafts"] = []
    expected["meal_questions"] = []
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

  @Test func build963UpgradeKeepsEveryRowAndBothOriginals() async throws {
    let directory = workspace.directory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = SQLiteAccountFiles(folder: directory)
    let queue = try SQLiteAccountDatabase.connect(path: files.file.path)
    _ = try SQLiteAccountDatabase.make(
      queue: queue, build: 963, at: recordDate(fixtureTime),
      restoring: .init(ticket: ticket, subject: "fixture", email: "", signedInAt: .now),
      through: "v6")
    let legacy = SQLiteAccountDatabase(queue: queue, recordsFolder: files.recordsDirectory)
    let storage = legacy.recordStorage(ticket: ticket, build: .init(version: "1", number: 963))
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
    let originals = try await [storage.originalURL(for: saved), storage.originalURL(for: draft)]
    let bytes = try originals.map { try Data(contentsOf: $0) }
    var expected = try contents(queue)
    expected["grdb_migrations"]?.append([.int64(7), .string("v7")])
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
      for (table, columns) in Self.v7Columns {
        for column in columns {
          #expect(try db.columns(in: table).contains { $0.name == column })
          let nonNull = try Int.fetchOne(db, sql: "SELECT count(\(column)) FROM \(table)")
          #expect(nonNull == 0)
        }
      }
    }
    try opened.queue.close()
  }

  private static let v7Columns: [String: Set<String>] = [
    "sync_state": ["wait_since", "expired_at"],
    "local_photos": ["first_upload"],
    "drafts": ["notified_at"],
  ]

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
          let added = Self.v7Columns[name] ?? []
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
