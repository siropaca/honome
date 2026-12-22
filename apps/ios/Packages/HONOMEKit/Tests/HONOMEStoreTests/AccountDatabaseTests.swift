import CryptoKit
import Foundation
import GRDB
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite("Account database")
struct AccountDatabaseTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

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
      guard target == "v1" else { throw StoreError.unsupportedSchema }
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
    try database.saveSignOut(generation: 2, at: now.addingTimeInterval(1))
    #expect(try database.snapshot().account == nil)
    #expect(try database.signInPeriods().first?.endedAt == now.addingTimeInterval(1))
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
      ).first { $0.lastPathComponent.hasPrefix("honome.unreadable-") })
    #expect(try Data(contentsOf: saved) == corrupt)
  }
}
