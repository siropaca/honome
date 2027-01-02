import CryptoKit
import Foundation
import GRDB
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite("Account database")
struct AccountDatabaseTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func persistentWritersUseFullSyncInWAL() throws {
    let workspace = ReviewWorkspace()
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let created = try #require(
      files.create(build: 478, at: now, restoring: nil) as? SQLiteAccountDatabase)
    try verifyWriter(created)
    try created.queue.close()
    guard case .ready(let opened) = try files.openExisting() else {
      Issue.record("Database did not reopen")
      return
    }
    let reopened = try #require(opened as? SQLiteAccountDatabase)
    try verifyWriter(reopened)
    try reopened.queue.close()
  }

  private func verifyWriter(_ database: SQLiteAccountDatabase) throws {
    try database.queue.writeWithoutTransaction { db in
      let journalMode = try String.fetchOne(db, sql: "PRAGMA journal_mode")
      let synchronous = try Int.fetchOne(db, sql: "PRAGMA synchronous")
      let fullFSync = try Int.fetchOne(db, sql: "PRAGMA fullfsync")
      #expect(journalMode == "wal")
      #expect(synchronous == 2)
      #expect(fullFSync == 1)
    }
  }

  @Test func migrationLock() throws {
    struct Entry: Decodable {
      let name: String
      let sha256: String
    }
    // Read the lock next to its SQL, without needing to know SwiftPM's resource bundle name.
    var root = URL(filePath: #filePath).deletingLastPathComponent()
    while root.lastPathComponent != "HONOMEKit", root.path != "/" {
      root = root.deletingLastPathComponent()
    }
    let lock = root.appending(path: "Sources/HONOMEStore/Migrations/migrations.lock.json")
    let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: lock))
    #expect(entries.map(\.name) == SQLiteAccountDatabase.migrations)
    for entry in entries {
      let sql = try SQLiteAccountDatabase.sql(named: entry.name)
      let hash = SHA256.hash(data: Data(sql.utf8)).map { String(format: "%02x", $0) }.joined()
      #expect(hash == entry.sha256)
    }
  }

  @Test func expirationKeepsTheFirstTimeAndSignInAndOutClearItForTheOwner() throws {
    let db = try SQLiteAccountDatabase.inMemory(build: 963, at: now)
    let remembered = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "", signedInAt: now)
    try db.saveSignIn(remembered)
    let earlier = now.addingTimeInterval(-3)
    let later = now.addingTimeInterval(10)
    func expiredAt() throws -> Int64? {
      try db.queue.read {
        try Int64.fetchOne(
          $0, sql: "SELECT expired_at FROM sync_state WHERE account_id = ?",
          arguments: [ticket.accountId])
      }
    }
    try db.expire(expected: ticket, at: now)
    try db.expire(expected: ticket, at: later)
    #expect(try expiredAt() == recordMilliseconds(now))
    #expect(try db.snapshot().account == remembered)
    try db.expire(expected: ticket, at: earlier)
    #expect(try expiredAt() == recordMilliseconds(earlier))
    let next = RememberedAccount(
      ticket: .init(accountId: ticket.accountId, sessionId: "replacement", generation: 2),
      subject: "fixture", email: "", signedInAt: later)
    try db.saveSignIn(next)
    #expect(try expiredAt() == nil)
    #expect(throws: RecordStoreError.wrongSession) {
      try db.expire(expected: ticket, at: later)
    }
    try db.expire(expected: next.ticket, at: later)
    try db.saveSignOut(generation: 3, at: later.addingTimeInterval(1))
    #expect(try expiredAt() == nil)
    #expect(try db.snapshot().account == nil)
  }

  @Test(arguments: SQLiteAccountDatabase.migrations)
  func migrateEveryPrefix(target: String) throws {
    let queue = try DatabaseQueue()
    let database = SQLiteAccountDatabase(queue: queue)
    let account = RememberedAccount(
      ticket: .init(accountId: "account-a", sessionId: "session-a", generation: 1),
      subject: "subject-a", email: "a@example.com", signedInAt: now)
    try SQLiteAccountDatabase.migrate(database.queue, through: target)
    try queue.write { db in
      try db.execute(sql: "INSERT INTO install VALUES (1, 'install', ?, 478)", arguments: [now])
      try db.execute(sql: "INSERT INTO auth_state VALUES (1, 1)")
      try db.execute(sql: "INSERT INTO app_status VALUES (1, 478, 'ok', NULL, ?)", arguments: [now])
      try db.execute(
        sql: "INSERT INTO signed_in_account VALUES (1, ?, ?, 'google', ?, ?, ?)",
        arguments: [
          account.ticket.accountId, account.ticket.sessionId, account.subject,
          account.email, account.signedInAt,
        ])
      try db.execute(
        sql: "INSERT INTO sign_in_periods (account_id, started_at) VALUES (?, ?)",
        arguments: [account.ticket.accountId, account.signedInAt])
    }
    try SQLiteAccountDatabase.migrate(database.queue)
    #expect(try database.snapshot().account == account)
    #expect(try database.snapshot().status?.build == 478)
    #expect(
      try queue.read { db in
        try String.fetchOne(db, sql: "SELECT install_id FROM install") == "install"
          && db.tableExists("items") && db.tableExists("inbox") && db.tableExists("roll_jobs")
      })
    try database.saveSignOut(generation: 2, at: now.addingTimeInterval(1))
    #expect(try database.snapshot().account == nil)
    #expect(try database.signInPeriods().first?.endedAt == now.addingTimeInterval(1))
  }

  @Test(arguments: ["v3", "v4", "v5"])
  func upgradeRestoresDeclinedAnswers(from version: String) throws {
    let queue = try SQLiteAccountDatabase.connect()
    try SQLiteAccountDatabase.migrate(queue, through: version)
    try queue.write { db in
      try db.execute(
        sql: """
          INSERT INTO items VALUES ('fixture', 'item', 'save', 100, 0, NULL, 'capture', NULL,
            101, 'camera', 'ios', '1', 1, 'install');
          """)
      let markers = ["true", "true", "true", "1", "false", "null", "true", "", ""]
      for (index, marker) in markers.enumerated() {
        let op = "edit-\(index)"
        let owner = index == 6 ? "other" : "fixture"
        let raw = Data(
          """
          {"kind":"edit","owner":"\(owner)","op":"\(op)","itemId":"item","feeling":{"value":null,"declined":\(marker)}}
          """.utf8)
        try db.execute(
          sql: "INSERT INTO item_edits VALUES ('fixture', ?, 'feeling', 'item', NULL, ?, ?)",
          arguments: [op, index, index])
        switch index {
        case 1:
          try db.execute(
            sql:
              "INSERT INTO retained_changes VALUES ('fixture', ?, 'edit', ?, NULL, 'dependency')",
            arguments: [op, raw])
        case 2:
          try db.execute(
            sql: """
              INSERT INTO outbox (account_id, op, kind, body, enqueued_at, attempts, next_at, build)
              VALUES ('fixture', ?, 'edit', ?, 1, 0, 1, 1)
              """, arguments: [op, raw])
        case 7: break
        default:
          try db.execute(
            sql: """
              INSERT INTO inbox (account_id, seq, op, kind, raw, applied)
              VALUES ('fixture', ?, ?, 'edit', ?, 1)
              """, arguments: [index + 1, op, raw])
        }
      }
    }
    try SQLiteAccountDatabase.migrate(queue)
    try queue.write { db in
      let answers = try Optional<String>.fetchAll(
        db, sql: "SELECT value FROM item_edits ORDER BY op")
      #expect(answers == ["declined", "declined", "declined", nil, nil, nil, nil, nil, nil])
      #expect(try db.tableExists("meal_questions"))
      try db.execute(sql: "DELETE FROM items WHERE account_id = 'fixture'")
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_edits") == 0)
    }
  }

  @Test func v6RollsBackAfterTheNewTablesAreCreatedAndCanRetry() throws {
    let queue = try SQLiteAccountDatabase.connect()
    try SQLiteAccountDatabase.migrate(queue, through: "v5")
    try queue.write { db in
      try db.execute(
        sql: """
          INSERT INTO items VALUES ('fixture', 'item', 'save', 100, 0, NULL, 'capture', NULL,
            101, 'camera', 'ios', '1', 1, 'install');
          INSERT INTO item_edits VALUES ('fixture', 'valid', 'feeling', 'item', 'like', 100, 100);
          PRAGMA ignore_check_constraints = ON;
          INSERT INTO item_edits VALUES ('fixture', 'invalid', 'feeling', 'item', 'invalid', 101, 101);
          PRAGMA ignore_check_constraints = OFF;
          """)
    }
    #expect(throws: StoreError.migrationFailed) { try SQLiteAccountDatabase.migrate(queue) }
    try queue.write { db in
      #expect(try !db.tableExists("meal_questions"))
      #expect(try !db.tableExists("item_edits_v5"))
      #expect(try db.indexes(on: "item_edits").contains { $0.name == "item_edits_current" })
      let original = try String.fetchAll(
        db, sql: "SELECT value FROM item_edits ORDER BY changed_at")
      #expect(original == ["like", "invalid"])
      try db.execute(sql: "DELETE FROM item_edits WHERE op = 'invalid'")
    }
    try SQLiteAccountDatabase.migrate(queue)
    try queue.read { db in
      let hasQuestions = try db.tableExists("meal_questions")
      let retained = try String.fetchOne(db, sql: "SELECT value FROM item_edits")
      #expect(hasQuestions)
      #expect(retained == "like")
    }
  }

  @Test(arguments: ["v1", "v2"])
  func upgradeToItemEdits(from version: String) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = SQLiteAccountFiles(folder: folder)
    let queue = try SQLiteAccountDatabase.connect(path: files.file.path)
    try SQLiteAccountDatabase.migrate(queue, through: version)
    try queue.write { db in
      try db.execute(
        sql: "INSERT INTO install VALUES (1, 'fixture-install', ?, 1)", arguments: [now])
      try db.execute(sql: "INSERT INTO auth_state VALUES (1, 0)")
    }
    if version == "v2" {
      try queue.write { db in
        try db.execute(
          sql: """
            INSERT INTO usage_events VALUES ('fixture', 'first', 'placeChange', 100, 'shop', NULL, 1, 12);
            INSERT INTO usage_events VALUES ('fixture', 'second', 'permission', 110, 'location', 'reduced', 1, 15);
            INSERT INTO items VALUES ('fixture', 'item', 'save', 100, 0, NULL, 'capture', NULL,
              101, 'camera', 'ios', '1', 1, 'install');
            INSERT INTO meals VALUES ('fixture', 'meal');
            INSERT INTO memberships
              (account_id, item_id, op, meal_id, save_id, action, basis,
                rule, day_key, shown_decision_id, choice, decided_at)
            VALUES ('fixture', 'item', 'save', 'meal', 'save',
              'new', 'automatic', 1, NULL, NULL, 'automatic', 101);
            """)
      }
    }
    try queue.close()
    guard case .ready(let opened) = try files.openExisting() else {
      Issue.record("Expected the existing database to open after migration")
      return
    }
    let database = try #require(opened as? SQLiteAccountDatabase)
    try database.queue.write { db in
      let hasEdits = try db.tableExists("item_edits")
      let hasDrafts = try db.tableExists("edit_drafts")
      let indexes = try db.indexes(on: "usage_events")
      #expect(hasEdits && hasDrafts)
      #expect(indexes.contains { $0.name == "usage_events_by_age" })
      let memberships = try String.fetchAll(db, sql: "SELECT meal_id FROM memberships")
      #expect(memberships == (version == "v2" ? ["meal"] : []))
      let original = try String.fetchAll(
        db, sql: "SELECT name FROM usage_events ORDER BY queued_at")
      #expect(original == (version == "v2" ? ["placeChange", "permission"] : []))
      for name in ["nameSet", "feelingSet", "feelingCleared"] {
        try db.execute(
          sql: "INSERT INTO usage_events VALUES ('fixture', ?, ?, 120, NULL, NULL, 1, 20)",
          arguments: [name, name])
      }
    }
  }

  @Test(arguments: [
    "unknown_kind", "digest", "invalid_body", "operation_mismatch", "invalid_relation",
  ])
  func upgradeRedactsEditsForRemovedItems(reason: String) throws {
    let queue = try SQLiteAccountDatabase.connect()
    try SQLiteAccountDatabase.migrate(queue, through: "v2")
    try queue.write { db in
      try db.execute(
        sql: "INSERT INTO removed_items VALUES ('fixture', 'removed', 'remove', 1, 1, NULL)")
      for (index, item) in ["removed", "live"].enumerated() {
        let op = "op-\(index)"
        let body = try JSONEncoder().encode(["owner": "fixture", "op": op, "itemId": item])
        try db.execute(
          sql: """
            INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
            VALUES ('fixture', ?, ?, 'edit', ?, 'digest', ?, 0)
            """, arguments: [index + 1, op, body, reason])
        try db.execute(
          sql: """
            INSERT INTO retained_changes VALUES ('fixture', ?, 'edit', ?, 'digest', ?)
            """, arguments: [op, body, reason])
      }
    }
    try SQLiteAccountDatabase.migrate(queue)
    try queue.read { db in
      let rows = try Row.fetchAll(db, sql: "SELECT * FROM inbox ORDER BY seq")
      let removed = try #require(rows.first)
      let live = try #require(rows.last)
      #expect((removed["raw"] as Data?) == nil)
      #expect((removed["digest"] as String?) == "digest")
      #expect((removed["reason"] as String?) == nil)
      #expect((removed["applied"] as Bool))
      #expect((removed["suppressed_item_id"] as String?) == "removed")
      #expect((live["raw"] as Data?) != nil)
      #expect(try String.fetchAll(db, sql: "SELECT op FROM retained_changes") == ["op-1"])
    }
  }

  @Test func failedItemEditMigrationRollsBackEveryChange() throws {
    let queue = try SQLiteAccountDatabase.connect()
    try SQLiteAccountDatabase.migrate(queue, through: "v2")
    try queue.write { db in
      try db.execute(sql: "PRAGMA ignore_check_constraints = ON")
      try db.execute(
        sql: "INSERT INTO usage_events VALUES ('fixture', 'bad', 'invalid', 0, NULL, NULL, 1, 0)")
      try db.execute(sql: "PRAGMA ignore_check_constraints = OFF")
    }
    #expect(throws: StoreError.migrationFailed) { try SQLiteAccountDatabase.migrate(queue) }
    try queue.read { db in
      let hasEdits = try db.tableExists("item_edits")
      let hasDrafts = try db.tableExists("edit_drafts")
      let indexes = try db.indexes(on: "usage_events")
      #expect(!hasEdits && !hasDrafts)
      #expect(indexes.contains { $0.name == "usage_events_by_age" })
      #expect(try String.fetchOne(db, sql: "SELECT name FROM usage_events") == "invalid")
      #expect(
        try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
          == ["v1", "v2"])
    }
  }

  @Test(arguments: [
    ResultCode.SQLITE_CANTOPEN, .SQLITE_IOERR, .SQLITE_AUTH, .SQLITE_PERM, .SQLITE_FULL,
    .SQLITE_IOERR_READ,
  ])
  func transientDatabaseErrorsAreRetried(code: ResultCode) {
    #expect(StoreError.shouldRetryOpening(DatabaseError(resultCode: code)))
  }

  @Test func newerSchemaIsPreserved() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = SQLiteAccountFiles(folder: folder)
    let db = try #require(
      try files.create(build: 478, at: now, restoring: nil) as? SQLiteAccountDatabase)
    try db.queue.write { try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('v999')") }
    try db.queue.close()
    let before = try Data(contentsOf: files.file)
    let filenames = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    do {
      _ = try files.openExisting()
      Issue.record("Expected the newer database to be left in place")
    } catch StoreError.unsupportedSchema {}
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == filenames)
    #expect(try Data(contentsOf: files.file) == before)
  }

  /// A migration conflict must leave the old database available for a corrected build.
  @Test func conflictingMigrationPreservesFile() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let files = SQLiteAccountFiles(folder: folder)
    let queue = try DatabaseQueue(path: files.file.path)
    try queue.write { try $0.execute(sql: "CREATE TABLE install (id INTEGER)") }
    try queue.close()
    let before = try Data(contentsOf: files.file)
    #expect(throws: StoreError.migrationFailed) { try files.openExisting() }
    #expect(try Data(contentsOf: files.file) == before)
    #expect(StoreError.shouldRetryOpening(StoreError.migrationFailed))
  }

  @Test func quarantineAndReopen() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let files = SQLiteAccountFiles(folder: folder)
    let corrupt = Data("damaged SQLite database".utf8)
    try corrupt.write(to: files.file)
    guard case .unreadable = try files.openExisting() else {
      Issue.record("Expected unreadable database")
      return
    }
    try files.quarantine(at: now)
    guard case .unreadable = try files.openExisting() else {
      Issue.record("Expected to resume an interrupted recovery")
      return
    }
    _ = try files.create(build: 478, at: now, restoring: nil)
    guard case .ready(let database) = try files.openExisting() else {
      Issue.record("Expected readable database")
      return
    }
    #expect(try database.snapshot().generation == 0)
    let saved = try #require(
      FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil
      ).first {
        $0.lastPathComponent.hasPrefix("honome.unreadable-") && $0.pathExtension == "sqlite"
      })
    #expect(try Data(contentsOf: saved) == corrupt)
  }
}
