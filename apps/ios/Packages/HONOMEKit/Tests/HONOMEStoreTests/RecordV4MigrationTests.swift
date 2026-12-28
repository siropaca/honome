import Foundation
import GRDB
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
        sql: """
          INSERT INTO usage_events VALUES (?, 'retained', 'save', 10, NULL, NULL, 1, 10);
          PRAGMA ignore_check_constraints = ON;
          INSERT INTO usage_events VALUES (?, 'bad', 'invalid', 10, NULL, NULL, 1, 10);
          PRAGMA ignore_check_constraints = OFF;
          """, arguments: [ticket.accountId, ticket.accountId])
    }
    let beforeFailure = try contents(v3)
    try v3.close()
    #expect(throws: StoreError.migrationFailed) { _ = try files.openExisting() }
    let afterFailure = try SQLiteAccountDatabase.connect(path: files.file.path)
    let recovered = try contents(afterFailure)
    #expect(recovered == beforeFailure)
    #expect(try originals.map { try Data(contentsOf: $0) } == bytes)
    try await afterFailure.write {
      try $0.execute(sql: "DELETE FROM usage_events WHERE event_id = 'bad'")
    }
    var expected = try contents(afterFailure)
    if from == "v3" { expected["grdb_migrations"]?.append([.int64(4), .string("v4")]) }
    expected["grdb_migrations"]?.append([.int64(5), .string("v5")])
    expected["meal_memos"] = []
    expected["meal_memo_drafts"] = []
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
          return (name, rows.map { row in row.map { $0.1.storage } })
        })
    }
  }
}
