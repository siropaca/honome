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
  func expire(expected: SessionTicket, at: Date) throws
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
  case insufficientSpace

  /// Identifies structural SQLite damage without treating I/O failures as corruption.
  static func isCorrupt(_ error: any Error) -> Bool {
    guard let error = error as? DatabaseError else { return false }
    return error.resultCode == .SQLITE_CORRUPT || error.resultCode == .SQLITE_NOTADB
  }

  /// Detects capacity exhaustion on either side of the SQLite and file boundary.
  public static func isOutOfSpace(_ error: any Error) -> Bool {
    if case StoreError.insufficientSpace = error { return true }
    if let error = error as? DatabaseError { return error.resultCode == .SQLITE_FULL }
    let error = error as NSError
    return (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC))
      || (error.domain == NSCocoaErrorDomain
        && error.code == CocoaError.fileWriteOutOfSpace.rawValue)
      || (error.userInfo[NSUnderlyingErrorKey] as? any Error).map(isOutOfSpace) == true
  }

  /// Storage can become available again while leaving the existing files intact.
  public static func shouldRetryOpening(_ error: any Error) -> Bool {
    if isOutOfSpace(error) { return true }
    if case StoreError.protectedData = error { return true }
    if case StoreError.migrationFailed = error { return true }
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
  let queue: any DatabaseWriter
  var recovered = false
  var recordsFolder: URL?
  var walMaintenance: AccountWALMaintenance?
  let recordsLock = NSRecursiveLock()
  let headRequests = RecordHeadRequests()
  let feelingRounds = RecordFeelingRounds()

  static let migrations = ["v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10"]

  /// Opens SQLite with the durability settings shared by account and record writes.
  private static var connectionConfiguration: Configuration {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    // The background checkpoint briefly holds the write lock on its own connection.
    configuration.busyMode = .timeout(5)
    configuration.prepareDatabase { db in
      try db.execute(sql: "PRAGMA synchronous = FULL; PRAGMA fullfsync = ON")
      guard try Int.fetchOne(db, sql: "PRAGMA foreign_keys") == 1,
        try Int.fetchOne(db, sql: "PRAGMA synchronous") == 2,
        try Int.fetchOne(db, sql: "PRAGMA fullfsync") == 1
      else { throw StoreError.migrationFailed }
    }
    return configuration
  }

  static func connect(path: String? = nil) throws -> DatabaseQueue {
    if let path {
      do {
        return try DatabaseQueue(path: path, configuration: connectionConfiguration)
      } catch {
        throw classifyOpeningError(error, path: path)
      }
    }
    return try DatabaseQueue(configuration: connectionConfiguration)
  }

  static func connectPool(path: String) throws -> DatabasePool {
    let pool: DatabasePool
    do {
      pool = try DatabasePool(path: path, configuration: connectionConfiguration)
    } catch {
      throw classifyOpeningError(error, path: path)
    }
    // GRDB configures WAL with NORMAL synchronous mode. Keep the record writer durable.
    try pool.writeWithoutTransaction { db in
      try db.execute(sql: "PRAGMA synchronous = FULL")
      guard try Int.fetchOne(db, sql: "PRAGMA synchronous") == 2 else {
        throw StoreError.migrationFailed
      }
    }
    return pool
  }

  /// SQLite may report a failed sidecar extension as an I/O or open failure.
  static func classifyOpeningError(_ error: any Error, path: String) -> any Error {
    guard let sqlite = error as? DatabaseError,
      [.SQLITE_IOERR, .SQLITE_CANTOPEN].contains(sqlite.resultCode),
      let volume = try? FileManager.default.attributesOfFileSystem(
        forPath: URL(fileURLWithPath: path).deletingLastPathComponent().path),
      let bytes = (volume[.systemFreeSize] as? NSNumber)?.int64Value, bytes < (1 << 20)
    else { return error }
    return StoreError.insufficientSpace
  }

  static func persistent(file: URL, recovered: Bool, recordsFolder: URL) throws -> Self {
    let pool = try connectPool(path: file.path)
    let maintenance = AccountWALMaintenance(file: file)
    maintenance.observe(pool)
    return Self(
      queue: pool, recovered: recovered, recordsFolder: recordsFolder, walMaintenance: maintenance)
  }

  static func sql(named name: String) throws -> String {
    guard
      let url = Bundle.module.url(
        forResource: name, withExtension: "sql", subdirectory: "Migrations")
    else { throw StoreError.unsupportedSchema }
    return try String(contentsOf: url, encoding: .utf8)
  }

  static func migrate(_ queue: any DatabaseWriter, through target: String? = nil) throws {
    var migrator = DatabaseMigrator()
    for name in migrations {
      let sql = try sql(named: name)
      migrator.registerMigration(name) { db in
        if ["v3", "v4", "v5"].contains(name) {
          let before = try Int.fetchOne(db, sql: "SELECT count(*) FROM usage_events")
          try db.execute(sql: sql)
          guard try Int.fetchOne(db, sql: "SELECT count(*) FROM usage_events") == before,
            try db.indexes(on: "usage_events").contains(where: { $0.name == "usage_events_by_age" })
          else {
            throw StoreError.migrationFailed
          }
        } else {
          try db.execute(sql: sql)
        }
      }
    }
    try queue.read { db in
      if try !db.tableExists("grdb_migrations"),
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%')
            """) == true
      {
        throw StoreError.migrationFailed
      }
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
    try make(queue: connect(), build: build, at: at, restoring: restoring)
  }

  static func make(
    queue: DatabaseQueue, build: Int, at: Date, restoring: RememberedAccount?,
    through migration: String? = nil
  ) throws -> Self {
    try migrate(queue, through: migration)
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
      _ = try RecordStore.refreshSyncTiming(
        db, owner: account.ticket.accountId, atMs: recordMilliseconds(account.signedInAt))
      try Self.clearExpiry(account.ticket.accountId, in: db)
      try db.execute(
        sql: "INSERT INTO sign_in_periods (account_id, started_at) VALUES (?, ?)",
        arguments: [account.ticket.accountId, account.signedInAt])
    }
  }

  public func saveSignOut(generation: Int, at: Date) throws {
    try saveSignOut(generation: generation, at: at, confirmation: nil)
  }

  public func saveSignOut(
    expected ticket: SessionTicket, confirming summary: RecordSignOutSummary, at: Date
  ) throws {
    try saveSignOut(generation: ticket.generation + 1, at: at, confirmation: (ticket, summary))
  }

  private func saveSignOut(
    generation: Int, at: Date, confirmation: (SessionTicket, RecordSignOutSummary)?
  ) throws {
    try recordsLock.withLock {
      let owner = try queue.write { db in
        if let (ticket, summary) = confirmation {
          try RecordStore.authenticate(db, ticket: ticket)
          let current = try RecordStore.signOutSummary(db, owner: ticket.accountId)
          guard current == summary else { throw RecordSignOutConfirmationError.changed(current) }
        }
        let owner = try String.fetchOne(db, sql: "SELECT account_id FROM signed_in_account")
        try db.execute(
          sql: """
            DELETE FROM transfers WHERE generation = ?
            AND account_id IN (SELECT account_id FROM signed_in_account)
            """, arguments: [generation - 1])
        try Self.advance(generation, in: db)
        if let owner { try Self.clearExpiry(owner, in: db) }
        try db.execute(sql: "DELETE FROM signed_in_account")
        try Self.closePeriods(at: at, in: db)
        return owner
      }
      if let owner {
        try? DurableRecordFiles.remove(
          URL.cachesDirectory.appending(path: "RecordThumbnails").appending(path: owner))
      }
    }
  }

  public func expire(expected: SessionTicket, at: Date) throws {
    try queue.write { db in
      try RecordStore.authenticate(db, ticket: expected)
      _ = try RecordStore.refreshSyncTiming(
        db, owner: expected.accountId, atMs: recordMilliseconds(at), expiring: true)
      try Self.closePeriods(at: at, in: db)
    }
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

  private static func clearExpiry(_ owner: String, in db: Database) throws {
    try db.execute(
      sql:
        "UPDATE sync_state SET expired_at = NULL WHERE account_id = ? AND expired_at IS NOT NULL",
      arguments: [owner])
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

  private var pendingRecovery: URL { folder.appending(path: "record-recovery.pending") }
  var recordsDirectory: URL {
    folder.appending(path: "record-files", directoryHint: .isDirectory)
  }

  /// Opens and migrates a database, preserving files and keys on transient failures.
  public func openExisting() throws -> DatabaseAccess {
    let pending = try pendingDatabase()
    do {
      try ensureExists(file)
    } catch let error as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    {
      if pending != nil { return .unreadable("interruptedRecovery") }
      // A missing database must still go through the existing signed-out launch path.
      let label = "honome.lost-\(UUID().uuidString.lowercased())"
      let archive = folder.appending(path: label + ".records", directoryHint: .isDirectory)
      try isolateRecords(as: archive)
      try isolateMissingDatabaseSidecars(in: archive)
      return .missing
    }
    if let pending {
      guard manager.fileExists(atPath: pending.path) else {
        return .unreadable("interruptedRecovery")
      }
      try manager.removeItem(at: pendingRecovery)
    }
    do {
      let attributes = try manager.attributesOfItem(atPath: file.path)
      if (attributes[.size] as? NSNumber)?.int64Value == 0 {
        return .unreadable("corruptDatabase")
      }
      try protectFolder()
      try protect(file)
      do {
        // Check and migrate before a pool can change the journal mode of a rejected file.
        let queue = try SQLiteAccountDatabase.connect(path: file.path)
        try SQLiteAccountDatabase.migrate(queue)
        guard try queue.read({ try String.fetchOne($0, sql: "PRAGMA quick_check(1)") }) == "ok"
        else { return .unreadable("corruptDatabase") }
        try queue.close()
      }
      let database = try SQLiteAccountDatabase.persistent(
        file: file, recovered: quarantinedDatabase() != nil, recordsFolder: recordsDirectory)
      _ = try database.snapshot()
      return .ready(database)
    } catch let error where StoreError.isCorrupt(error) {
      return .unreadable("corruptDatabase")
    } catch {
      throw SQLiteAccountDatabase.classifyOpeningError(error, path: file.path)
    }
  }

  /// Creates and publishes a fully migrated database before returning it to account launch.
  public func create(
    build: Int, at: Date, restoring: RememberedAccount?
  ) throws -> any AccountDatabase {
    try protectFolder()
    let pending = try pendingDatabase()
    if pending != nil { try quarantine(at: at) }
    let temporary = folder.appending(path: ".creating-\(UUID().uuidString).sqlite")
    defer { try? manager.removeItem(at: temporary) }
    do {
      let queue = try SQLiteAccountDatabase.connect(path: temporary.path)
      try protect(temporary)
      _ = try SQLiteAccountDatabase.make(queue: queue, build: build, at: at, restoring: restoring)
      try queue.close()
    }
    try manager.moveItem(at: temporary, to: file)
    try DurableRecordFiles.syncDirectory(folder)
    if pending != nil { try manager.removeItem(at: pendingRecovery) }
    return try SQLiteAccountDatabase.persistent(
      file: file, recovered: quarantinedDatabase() != nil, recordsFolder: recordsDirectory)
  }

  /// Removes one account's derivatives when its records are permanently deleted.
  public func removeAccountPreviews(for accountID: UUID) throws {
    let owner = accountID.recordKey
    try DurableRecordFiles.remove(RecordStore.previewDirectory(parent: folder, owner: owner))
    try DurableRecordFiles.remove(
      URL.cachesDirectory.appending(path: "RecordThumbnails").appending(path: owner))
  }

  /// Isolates the photo tree, database and its sidecars before a replacement can open.
  public func quarantine(at: Date) throws {
    let destination: URL
    if let pending = try pendingDatabase() {
      destination = pending
    } else {
      try ensureExists(file)
      let stamp = at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        .replacingOccurrences(of: ":", with: "")
      let name = "honome.unreadable-\(stamp)-\(UUID().uuidString.lowercased()).sqlite"
      try DurableRecordFiles.replace(Data(name.utf8), at: pendingRecovery)
      destination = folder.appending(path: name)
    }
    let archive = destination.appendingPathExtension("records")
    try isolateRecords(as: archive)
    try DurableRecordFiles.directory(archive)
    if !manager.fileExists(atPath: destination.path) {
      try manager.moveItem(at: file, to: destination)
    }
    for suffix in sidecars {
      let sidecar = folder.appending(path: file.lastPathComponent + suffix)
      if manager.fileExists(atPath: sidecar.path) {
        try manager.moveItem(
          at: sidecar, to: folder.appending(path: destination.lastPathComponent + suffix))
      }
    }
    try DurableRecordFiles.syncDirectory(folder)
  }

  /// Reads a pending quarantine target without accepting paths outside the account directory.
  private func pendingDatabase() throws -> URL? {
    let name: String
    do { name = try String(contentsOf: pendingRecovery, encoding: .utf8) } catch let error
      as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    { return nil }
    guard name.hasPrefix("honome.unreadable-"), name.hasSuffix(".sqlite"), !name.contains("/")
    else { throw StoreError.unsupportedSchema }
    return folder.appending(path: name)
  }

  /// Moves all accounts' recording files out of the active path in one rename.
  private func isolateRecords(as destination: URL) throws {
    do { try ensureExists(recordsDirectory) } catch let error as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    { return }
    try manager.moveItem(at: recordsDirectory, to: destination)
    try DurableRecordFiles.syncDirectory(folder)
  }

  /// Keeps old SQLite journals from being associated with a replacement database.
  private func isolateMissingDatabaseSidecars(in archive: URL) throws {
    for suffix in sidecars {
      let source = folder.appending(path: file.lastPathComponent + suffix)
      do { try ensureExists(source) } catch let error as CocoaError
        where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
      { continue }
      try DurableRecordFiles.directory(archive)
      try manager.moveItem(at: source, to: archive.appending(path: source.lastPathComponent))
      try DurableRecordFiles.syncDirectory(archive)
      try DurableRecordFiles.syncDirectory(folder)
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
