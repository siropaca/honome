import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMEDomain
import HONOMEStore
import Testing

@Suite("Account persistence")
struct AccountPersistenceTests {
  enum SignInBoundary: CaseIterable {
    case beforeAttempt, afterAttempt, afterGoogle, afterServerReply, afterKeychain, afterDatabase
  }

  @Test(arguments: SignInBoundary.allCases, [false, true])
  func restartDuringSignIn(boundary: SignInBoundary, reauth: Bool) async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let secure = InMemorySecureStore()
    let first = savedSession()
    if reauth {
      try db.saveSignIn(first.account)
      try db.expire(at: testNow)
    }
    let candidate =
      reauth
      ? savedSession(session: testSessionB, generation: 2) : first
    if boundary == .afterKeychain || boundary == .afterDatabase { secure.saveSession(candidate) }
    if boundary == .afterDatabase { try db.saveSignIn(candidate.account) }
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    let phase = await app.state.phase
    if boundary == .afterDatabase {
      #expect(phase == .tabs(nil))
      #expect(secure.session() == candidate)
    } else {
      #expect(phase == (reauth ? .expired(nil, chosenEmail: nil) : .welcome(nil)))
      #expect(secure.session() == nil)
      #expect(secure.revocations().count == (boundary == .afterKeychain ? 1 : 0))
    }
  }

  enum SignOutBoundary: Int, CaseIterable {
    case beforeDatabase, afterDatabase, afterQueue, afterDelete, afterRevoke
  }

  @Test(arguments: SignOutBoundary.allCases)
  func restartDuringSignOut(boundary: SignOutBoundary) async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let secure = InMemorySecureStore()
    let previous = savedSession()
    try db.saveSignIn(previous.account)
    secure.saveSession(previous)
    if boundary.rawValue >= SignOutBoundary.afterDatabase.rawValue {
      try db.saveSignOut(generation: 2, at: testNow)
    }
    let id = previous.account.ticket.sessionId
    if boundary.rawValue >= SignOutBoundary.afterQueue.rawValue {
      secure.queueRevocation(sessionId: id, refreshToken: previous.refreshToken)
    }
    if boundary.rawValue >= SignOutBoundary.afterDelete.rawValue { secure.deleteSession() }
    if boundary == .afterRevoke { secure.deleteRevocation(sessionId: id) }
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    #expect(await app.state.phase == (boundary == .beforeDatabase ? .tabs(nil) : .welcome(nil)))
    #expect(
      secure.revocations().count == ([.beforeDatabase, .afterRevoke].contains(boundary) ? 0 : 1))
    #expect((secure.session() != nil) == (boundary == .beforeDatabase))
  }

  @Test func missingVersusProtected() async throws {
    let files = InMemoryAccountFiles()
    let secure = FaultSecureStore()
    secure.backing.saveSession(savedSession())
    secure.backing.queueRevocation(sessionId: "example-old", refreshToken: "example-pending")
    secure.protected.withLock { $0 = true }
    let app = manager(files: files, secure: secure)
    try await app.launch()
    #expect(await app.state.phase == .launching)
    #expect(secure.backing.session() != nil)
    #expect(secure.revocations().count == 1)
    if case .missing = files.openExisting() {} else { Issue.record("Opened before unlock") }
    secure.protected.withLock { $0 = false }
    try await app.launch()
    #expect(await app.state.phase == .welcome(nil))
    #expect(secure.backing.session() == nil)
    #expect(secure.revocations().isEmpty)
  }

  @Test(arguments: [false, true])
  func unreadableDatabaseRestoresOnlyIdentifiedSession(hasKey: Bool) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("not a database".utf8).write(to: folder.appending(path: "honome.sqlite"))
    let files = SQLiteAccountFiles(folder: folder)
    let secure = InMemorySecureStore()
    if hasKey { secure.saveSession(savedSession()) }
    let app = manager(files: files, secure: secure)
    try await app.launch()
    #expect(await app.state.phase == (hasKey ? .tabs(nil) : .welcome(nil)))
    #expect(await app.state.databaseRecovery != nil)
    #expect(secure.revocations().isEmpty)
  }

  @Test func rememberBuildBlockAndResumeUnderlyingPhase() async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let secure = InMemorySecureStore()
    let key = savedSession()
    try db.saveSignIn(key.account)
    secure.saveSession(key)
    try db.saveStatus(.init(build: testBuild, verdict: .tooOld), at: testNow)
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    #expect(await app.state.phase == .update(.direct, url: nil))
    await app.checkStatus()
    #expect(await app.state.phase == .tabs(nil))
    #expect(try db.snapshot().status?.verdict == .ok)
  }

  @Test(arguments: [1, 2])
  func retryDatabaseCommitOnce(failures: Int) async throws {
    let db = try FaultDatabase(failures: failures)
    let secure = InMemorySecureStore()
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    await app.signIn(connected: true)
    #expect(db.signInAttempts.withLock { $0 } == 2)
    if failures == 1 {
      #expect(await app.state.account != nil)
      #expect(secure.session() != nil)
    } else {
      #expect(await app.state.phase == .welcome(.signIn(.failed)))
      #expect(secure.session() == nil)
      #expect(secure.revocations().count == 1)
    }
  }

  @Test func keychainWriteFailurePrecedesDatabaseCommit() async throws {
    let db = try FaultDatabase(failures: 0)
    let secure = FaultSecureStore()
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    secure.saveFails.withLock { $0 = true }
    await app.signIn(connected: true)
    #expect(db.signInAttempts.withLock { $0 } == 0)
    #expect(await app.state.phase == .welcome(.signIn(.failed)))
    #expect(secure.revocations().count == 1)
  }

  @Test func revocationQueueFailureDoesNotUndoLogout() async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let key = savedSession()
    try db.saveSignIn(key.account)
    let secure = FaultSecureStore()
    secure.backing.saveSession(key)
    let files = FixedFiles(database: db)
    let app = manager(files: files, secure: secure)
    try await app.launch()
    secure.queueFails.withLock { $0 = true }
    await #expect(throws: SecureStoreError.self) { try await app.signOut() }
    #expect(await app.state.phase == .welcome(.signedOut))
    #expect(try db.snapshot().account == nil)
    secure.queueFails.withLock { $0 = false }
    let restarted = manager(files: files, secure: secure)
    try await restarted.launch()
    #expect(await restarted.state.phase == .welcome(nil))
    #expect(secure.backing.session() == nil)
    #expect(secure.revocations().count == 1)
    await restarted.flushRevocations()
    #expect(secure.revocations().isEmpty)
  }
}
