import Foundation
import GRDB
import HONOMEDomain

public struct RememberedAccount: Codable, Equatable, Sendable {
  public let ticket: SessionTicket
  public let subject: String
  public let email: String
  public let signedInAt: Date

  public init(ticket: SessionTicket, subject: String, email: String, signedInAt: Date) {
    self.ticket = ticket
    self.subject = subject
    self.email = email
    self.signedInAt = signedInAt
  }
}

public struct AccountSnapshot: Sendable {
  public let account: RememberedAccount?
  public let generation: Int
  public let status: BuildStatus?

  public init(account: RememberedAccount?, generation: Int, status: BuildStatus?) {
    self.account = account
    self.generation = generation
    self.status = status
  }
}

public protocol AccountDatabase: Sendable {
  func snapshot() throws -> AccountSnapshot
  func saveSignIn(_ account: RememberedAccount) throws
  func saveSignOut(generation: Int, at: Date) throws
  func expire(at: Date) throws
  func updateEmail(_ email: String) throws
  func saveStatus(_ status: BuildStatus, at: Date) throws
  func signInPeriods() throws -> [SignInPeriod]
  func diagnosticHistoryStart() throws -> Date
}

public enum DatabaseAccess: Sendable {
  case missing
  case unreadable(String)
  case ready(any AccountDatabase)
}

public protocol AccountDatabaseFiles: Sendable {
  func openExisting() throws -> DatabaseAccess
  func create(build: Int, at: Date, restoring: RememberedAccount?) throws -> any AccountDatabase
  func quarantine(at: Date) throws
}

public enum StoreError: Error {
  case protectedData, unsupportedSchema, invalidGeneration, migrationFailed

  /// Storage can become available again while leaving the existing files intact.
  public static func shouldRetryOpening(_ error: any Error) -> Bool {
    if case StoreError.protectedData = error { return true }
    if let error = error as? DatabaseError {
      switch error.resultCode {
      case .SQLITE_CANTOPEN, .SQLITE_IOERR, .SQLITE_AUTH, .SQLITE_PERM, .SQLITE_FULL,
        .SQLITE_READONLY, .SQLITE_BUSY, .SQLITE_LOCKED:
        return true
      default: return false
      }
    }
    let error = error as NSError
    switch (error.domain, error.code) {
    case (NSCocoaErrorDomain, CocoaError.fileReadNoPermission.rawValue),
      (NSCocoaErrorDomain, CocoaError.fileWriteNoPermission.rawValue),
      (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue),
      (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)),
      (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EROFS)):
      return true
    default: return false
    }
  }
}

public struct SQLiteAccountDatabase: AccountDatabase {
  let queue: DatabaseQueue
  var recovered = false

  static let migrations = ["v1"]

  static func sql(named name: String) throws -> String {
    guard
      let url = Bundle.module.url(
        forResource: name, withExtension: "sql", subdirectory: "Migrations")
    else { throw StoreError.unsupportedSchema }
    return try String(contentsOf: url, encoding: .utf8)
  }

  static func migrate(_ queue: DatabaseQueue, through target: String? = nil) throws {
    var migrator = DatabaseMigrator()
    for name in migrations {
      let sql = try sql(named: name)
      migrator.registerMigration(name) { db in try db.execute(sql: sql) }
    }
    try queue.read { db in
      guard try !migrator.hasBeenSuperseded(db) else { throw StoreError.unsupportedSchema }
    }
    do {
      if let target {
        try migrator.migrate(queue, upTo: target)
      } else {
        try migrator.migrate(queue)
      }
    } catch let error as DatabaseError {
      switch error.resultCode {
      case .SQLITE_ERROR, .SQLITE_CONSTRAINT, .SQLITE_MISMATCH:
        throw StoreError.migrationFailed
      default: throw error
      }
    }
  }

  public static func inMemory(
    build: Int = 1, at: Date = .now, restoring: RememberedAccount? = nil
  ) throws -> Self {
    try make(queue: DatabaseQueue(), build: build, at: at, restoring: restoring)
  }

  static func make(
    queue: DatabaseQueue, build: Int, at: Date, restoring: RememberedAccount?
  ) throws -> Self {
    try migrate(queue)
    let database = Self(queue: queue, recovered: restoring != nil)
    try queue.write { db in
      try db.execute(
        sql: "INSERT INTO install VALUES (1, ?, ?, ?)",
        arguments: [UUID().uuidString.lowercased(), at, build])
      try db.execute(
        sql: "INSERT INTO auth_state VALUES (1, ?)", arguments: [restoring?.ticket.generation ?? 0])
      if let restoring {
        // Lost history cannot establish the owner of pre-recovery reports.
        try writeAccount(restoring, in: db)
        try db.execute(
          sql: "INSERT INTO sign_in_periods (account_id, started_at) VALUES (?, ?)",
          arguments: [restoring.ticket.accountId, at])
      }
    }
    return database
  }

  public func snapshot() throws -> AccountSnapshot {
    try queue.read { db in
      guard let generation = try Int.fetchOne(db, sql: "SELECT generation FROM auth_state"),
        try Int.fetchOne(db, sql: "SELECT id FROM install") == 1
      else { throw StoreError.invalidGeneration }
      let account = try Row.fetchOne(db, sql: "SELECT * FROM signed_in_account").map { row in
        RememberedAccount(
          ticket: .init(
            accountId: row["account_id"], sessionId: row["session_id"], generation: generation),
          subject: row["subject"], email: row["email"], signedInAt: row["signed_in_at"])
      }
      let status = try Row.fetchOne(db, sql: "SELECT * FROM app_status").map { row in
        guard let verdict = BuildVerdict(rawValue: row["verdict"]) else {
          throw StoreError.unsupportedSchema
        }
        return BuildStatus(build: row["build"], verdict: verdict, updateUrl: row["update_url"])
      }
      return AccountSnapshot(account: account, generation: generation, status: status)
    }
  }

  public func saveSignIn(_ account: RememberedAccount) throws {
    try queue.write { db in
      try Self.advance(account.ticket.generation, in: db)
      try Self.closePeriods(at: account.signedInAt, in: db)
      try Self.writeAccount(account, in: db)
      try db.execute(
        sql: "INSERT INTO sign_in_periods (account_id, started_at) VALUES (?, ?)",
        arguments: [account.ticket.accountId, account.signedInAt])
    }
  }

  public func saveSignOut(generation: Int, at: Date) throws {
    try queue.write { db in
      try Self.advance(generation, in: db)
      try db.execute(sql: "DELETE FROM signed_in_account")
      try Self.closePeriods(at: at, in: db)
    }
  }

  public func expire(at: Date) throws {
    try queue.write { db in try Self.closePeriods(at: at, in: db) }
  }

  public func updateEmail(_ email: String) throws {
    try queue.write { db in
      try db.execute(sql: "UPDATE signed_in_account SET email = ?", arguments: [email])
    }
  }

  public func saveStatus(_ status: BuildStatus, at: Date) throws {
    try queue.write { db in
      try db.execute(
        sql: "INSERT OR REPLACE INTO app_status VALUES (1, ?, ?, ?, ?)",
        arguments: [status.build, status.verdict.rawValue, status.updateUrl, at])
    }
  }

  public func signInPeriods() throws -> [SignInPeriod] {
    try queue.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM sign_in_periods ORDER BY id").map { row in
        SignInPeriod(
          accountId: row["account_id"], startedAt: row["started_at"], endedAt: row["ended_at"])
      }
    }
  }

  public func diagnosticHistoryStart() throws -> Date {
    guard recovered else { return .distantPast }
    return try queue.read { db in
      try Date.fetchOne(db, sql: "SELECT created_at FROM install") ?? .distantFuture
    }
  }

  private static func writeAccount(_ account: RememberedAccount, in db: Database) throws {
    try db.execute(
      sql: "INSERT OR REPLACE INTO signed_in_account VALUES (1, ?, ?, 'google', ?, ?, ?)",
      arguments: [
        account.ticket.accountId, account.ticket.sessionId, account.subject, account.email,
        account.signedInAt,
      ])
  }

  private static func closePeriods(at: Date, in db: Database) throws {
    try db.execute(
      sql: "UPDATE sign_in_periods SET ended_at = max(started_at, ?) WHERE ended_at IS NULL",
      arguments: [at])
  }

  private static func advance(_ generation: Int, in db: Database) throws {
    try db.execute(
      sql: "UPDATE auth_state SET generation = ? WHERE generation = ?",
      arguments: [generation, generation - 1])
    guard db.changesCount == 1 else { throw StoreError.invalidGeneration }
  }
}

/// Uses a protected directory so SQLite's journals inherit the same protection as the database.
public struct SQLiteAccountFiles: AccountDatabaseFiles {
  public let folder: URL

  public init(folder: URL) { self.folder = folder }

  var file: URL { folder.appending(path: "honome.sqlite") }
  private var manager: FileManager { .default }
  private let sidecars = ["-journal", "-wal", "-shm"]

  public func openExisting() throws -> DatabaseAccess {
    do {
      try ensureExists(file)
    } catch CocoaError.fileReadNoSuchFile {
      if try quarantinedDatabase() != nil { return .unreadable("interruptedRecovery") }
      return .missing
    } catch CocoaError.fileNoSuchFile {
      if try quarantinedDatabase() != nil { return .unreadable("interruptedRecovery") }
      return .missing
    }
    do {
      try protectFolder()
      try protect(file)
      let queue = try DatabaseQueue(path: file.path)
      try SQLiteAccountDatabase.migrate(queue)
      let database = SQLiteAccountDatabase(
        queue: queue, recovered: try quarantinedDatabase() != nil)
      _ = try database.snapshot()
      return .ready(database)
    } catch StoreError.migrationFailed {
      return .unreadable("migrationFailed")
    } catch let error as DatabaseError
      where error.resultCode == .SQLITE_CORRUPT || error.resultCode == .SQLITE_NOTADB
    {
      return .unreadable("corruptDatabase")
    }
  }

  public func create(
    build: Int, at: Date, restoring: RememberedAccount?
  ) throws -> any AccountDatabase {
    try protectFolder()
    let temporary = folder.appending(path: ".creating-\(UUID().uuidString).sqlite")
    defer { try? manager.removeItem(at: temporary) }
    do {
      let queue = try DatabaseQueue(path: temporary.path)
      try protect(temporary)
      _ = try SQLiteAccountDatabase.make(queue: queue, build: build, at: at, restoring: restoring)
      try queue.close()
    }
    try manager.moveItem(at: temporary, to: file)
    return SQLiteAccountDatabase(
      queue: try DatabaseQueue(path: file.path), recovered: try quarantinedDatabase() != nil)
  }

  public func quarantine(at: Date) throws {
    let destination: URL
    if manager.fileExists(atPath: file.path) {
      let stamp = at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
      destination = folder.appending(path: "honome.unreadable-\(stamp)-\(UUID().uuidString).sqlite")
      try manager.moveItem(at: file, to: destination)
    } else if let saved = try quarantinedDatabase() {
      destination = saved
    } else {
      throw CocoaError(.fileNoSuchFile)
    }
    // Keep the sidecars with their database, including when resuming an interrupted move.
    for suffix in sidecars {
      let sidecar = folder.appending(path: file.lastPathComponent + suffix)
      if manager.fileExists(atPath: sidecar.path) {
        try manager.moveItem(
          at: sidecar, to: folder.appending(path: destination.lastPathComponent + suffix))
      }
    }
  }

  private func quarantinedDatabase() throws -> URL? {
    do {
      let newest = try manager.contentsOfDirectory(atPath: folder.path).filter {
        $0.hasPrefix("honome.unreadable-") && $0.hasSuffix(".sqlite")
      }.max()
      return newest.map { folder.appending(path: $0) }
    } catch CocoaError.fileReadNoSuchFile { return nil } catch CocoaError.fileNoSuchFile {
      return nil
    }
  }

  private func ensureExists(_ file: URL) throws {
    do {
      _ = try manager.attributesOfItem(atPath: file.path)
    } catch CocoaError.fileReadNoPermission {
      throw StoreError.protectedData
    }
  }

  private func protectFolder() throws {
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    try protect(folder)
  }

  private func protect(_ url: URL) throws {
    #if os(iOS)
      try manager.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: url.path)
    #endif
  }
}
