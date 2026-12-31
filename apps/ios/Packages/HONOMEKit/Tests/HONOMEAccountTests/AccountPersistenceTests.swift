import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMEDomain
import HONOMEStore
import Synchronization
import Testing

@Suite("Account persistence")
struct AccountPersistenceTests {
  @Test(arguments: [false, true])
  func expiredLaunchKeepsTheAuthenticatedLocalOwner(hasUnretiredKey: Bool) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let key = savedSession()
    let ticket = key.account.ticket
    let files = SQLiteAccountFiles(folder: folder)
    let db = try files.create(build: 963, at: testNow, restoring: key.account)
    let secure = InMemorySecureStore()
    let earlier = testNow.addingTimeInterval(-60)
    if hasUnretiredKey {
      try db.expire(expected: ticket, at: earlier)
      secure.saveSession(key)
    }
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    #expect(await app.state.phase == .expired(nil, chosenEmail: nil))
    #expect(await app.sessionTicket == nil)
    #expect(secure.session() == nil)
    #expect(await app.recordStorage(version: "1", expected: ticket) == nil)
    let other = savedSession(account: testAccountB, session: testSessionB).account.ticket
    #expect(await app.recordLocalStorage(version: "1", expected: other) == nil)
    let local = try #require(await app.recordLocalStorage(version: "1", expected: ticket))
    _ = try await local.recordInstallID()
    let at = Int64(testNow.timeIntervalSince1970 * 1_000)
    #expect(
      try await local.refreshSyncTiming(atMs: at).expiredAt == (hasUnretiredKey ? at - 60_000 : at))
    try await app.signOut(expected: ticket)
    await #expect(throws: RecordStoreError.wrongSession) { try await local.recordInstallID() }
  }

  @Test func accountNotFoundDuringReauthenticationKeepsTheLocalOwner() async throws {
    var api = StubAPI()
    api.onAttempt = { _ in throw apiFailure(404, code: .accountNotFound) }
    let db = try SQLiteAccountDatabase.inMemory(build: 963, at: testNow)
    let account = savedSession().account
    try db.saveSignIn(account)
    let app = manager(files: FixedFiles(database: db), secure: InMemorySecureStore(), api: api)
    try await app.launch()
    await app.signIn(connected: true)
    #expect(await app.state.phase == .expired(.welcome, chosenEmail: nil))
    #expect(await app.state.account == account)
    #expect(try db.snapshot().account == account)
  }

  @Test(arguments: [false, true])
  func cancelledReauthenticationIgnoresTheLateReply(success: Bool) async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let account = savedSession().account
    try db.saveSignIn(account)
    let secure = InMemorySecureStore()
    let gate = ReplyGate<AuthGoogleResponse>()
    var api = StubAPI()
    api.onSignIn = { _ in try await gate.request() }
    let app = manager(files: FixedFiles(database: db), secure: secure, api: api)
    try await app.launch()
    let pending = Task { await app.signIn(connected: true) }
    await gate.waitForRequest()
    pending.cancel()
    await gate.reply(
      success ? .success(signInResponse()) : .failure(apiFailure(503, code: .unavailable)))
    await pending.value

    #expect(await app.state.signInProgress == nil)
    #expect(await app.state.notice == nil)
    #expect(await app.state.phase == .expired(nil, chosenEmail: nil))
    #expect(await app.sessionTicket == nil)
    #expect(try db.snapshot().account == account)
    #expect(secure.revocations().count == (success ? 1 : 0))
  }

  enum Preparation: CaseIterable { case ready, failed, cancelled }

  @Test(arguments: Preparation.allCases)
  func reauthenticationWaitsForLocalWorkBeforeReplacingTheSession(_ preparation: Preparation)
    async throws
  {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let account = savedSession().account
    try db.saveSignIn(account)
    let secure = InMemorySecureStore()
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    let gate = ReplyGate<Bool>()
    let attempt = Task {
      await app.signIn(
        connected: true,
        prepareReauthentication: { ticket in
          #expect(ticket == account.ticket)
          return (try? await gate.request()) ?? false
        })
    }
    await gate.waitForRequest()
    #expect(secure.session() == nil)
    #expect(try db.snapshot().account == account)
    if preparation == .cancelled {
      await app.cancelReauthentication(expected: account.ticket)
    }
    await gate.reply(.success(preparation != .failed))
    await attempt.value
    if preparation == .ready {
      #expect(await app.sessionTicket?.generation == account.ticket.generation + 1)
    } else {
      #expect(await app.sessionTicket == nil)
      #expect(try db.snapshot().account == account)
      #expect(secure.revocations().count == 1)
    }
  }

  @Test func signOutRejectsAChangedLocalWorkSummary() async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let account = savedSession().account
    try db.saveSignIn(account)
    let app = manager(files: FixedFiles(database: db), secure: InMemorySecureStore())
    try await app.launch()
    let ticket = account.ticket
    let current = RecordSignOutSummary(unsentCount: 0, hasDraft: false)
    let stale = RecordSignOutSummary(unsentCount: 0, hasDraft: true)
    await #expect(throws: RecordSignOutConfirmationError.changed(current)) {
      try await app.signOut(expected: ticket, confirming: stale)
    }
    #expect(try db.snapshot().account == account)
    try await app.signOut(expected: ticket, confirming: current)
    #expect(try db.snapshot().account == nil)
  }

  private final class FullBeforeOpen: AccountDatabaseFiles {
    let backing: FixedFiles
    let full = Mutex(true)

    init(backing: FixedFiles) { self.backing = backing }

    func openExisting() throws -> DatabaseAccess {
      if full.withLock({ $0 }) { throw POSIXError(.ENOSPC) }
      return backing.openExisting()
    }

    func create(build: Int, at: Date, restoring: RememberedAccount?) throws -> any AccountDatabase {
      try backing.create(build: build, at: at, restoring: restoring)
    }

    func quarantine(at: Date) throws { try backing.quarantine(at: at) }
  }

  @Test func fullDatabasePublishesAnOpeningFailureAndCanRetry() async throws {
    let database = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    try database.saveSignIn(savedSession().account)
    let files = FullBeforeOpen(backing: .init(database: database))
    let secure = InMemorySecureStore()
    secure.saveSession(savedSession())
    let app = manager(files: files, secure: secure)
    let before = await app.state
    try await app.launch()
    let blocked = await app.state
    #expect(blocked != before)
    #expect(blocked.launchStorageIssue == .insufficientSpace)
    #expect(secure.session() == savedSession())
    files.full.withLock { $0 = false }
    try await app.launch()
    #expect(await app.state.phase == .tabs(nil))
    #expect(await app.state.launchStorageIssue == nil)
  }
  enum NetworkBoundary: CaseIterable, Sendable {
    case openingAttempt, choosingAccount, sendingIdentity
  }

  @Test(arguments: NetworkBoundary.allCases, [false, true])
  func restartDuringSignIn(boundary: NetworkBoundary, reauth: Bool) async throws {
    let secure = InMemorySecureStore()
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    if reauth { try db.saveSignIn(savedSession().account) }
    let files = FixedFiles(database: db)
    let expected: AccountPhase = reauth ? .expired(nil, chosenEmail: nil) : .welcome(nil)
    let pause = ReplyGate<Void>()
    var api = StubAPI()
    api.onAttempt = { _ in
      if boundary == .openingAttempt { try await pause.request() }
      return .init(nonce: "example-nonce", expiresAt: testNow.addingTimeInterval(900))
    }
    let google = StubGoogle { _, _ in
      if boundary == .choosingAccount { try await pause.request() }
      return .init(
        idToken: "example-token", subject: savedSession().account.subject, email: "a@example.com",
        expiresAt: testNow.addingTimeInterval(300))
    }
    api.onSignIn = { _ in
      if boundary == .sendingIdentity { try await pause.request() }
      return signInResponse(session: testSessionB)
    }
    let app = manager(files: files, secure: secure, api: api, google: google)
    try await app.launch()
    let signIn = Task { await app.signIn(connected: true) }
    await pause.waitForRequest()
    #expect(await app.state.signingIn)
    let restarted = manager(files: files, secure: secure)
    try await restarted.launch()
    #expect(await restarted.state.phase == expected)
    #expect(secure.session() == nil)
    #expect(secure.revocations().isEmpty)
    await pause.reply(.failure(URLError(.networkConnectionLost)))
    await signIn.value
  }

  @Test(arguments: [false, true], [false, true])
  func restartAfterWritingSignInKey(committed: Bool, reauth: Bool) async throws {
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    let secure = InMemorySecureStore()
    if reauth { try db.saveSignIn(savedSession().account) }
    let candidate = reauth ? savedSession(session: testSessionB, generation: 2) : savedSession()
    secure.saveSession(candidate)
    if committed { try db.saveSignIn(candidate.account) }
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    if committed {
      #expect(await app.state.phase == .tabs(nil))
      #expect(secure.session() == candidate)
      #expect(secure.revocations().isEmpty)
    } else {
      #expect(await app.state.phase == (reauth ? .expired(nil, chosenEmail: nil) : .welcome(nil)))
      #expect(secure.session() == nil)
      #expect(secure.revocations() == [candidate.account.ticket.sessionId: candidate.refreshToken])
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

  enum SessionFileState: CaseIterable {
    case missing, signedOut, signedIn
  }

  @Test(arguments: SessionFileState.allCases)
  func unreadableSessionDoesNotBlockLaunch(fileState: SessionFileState) async throws {
    let secure = FaultSecureStore()
    secure.invalid.withLock { $0 = true }
    secure.backing.queueRevocation(sessionId: "queued", refreshToken: "pending-example")
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    if fileState == .signedIn { try db.saveSignIn(savedSession().account) }
    let files: any AccountDatabaseFiles =
      fileState == .missing ? InMemoryAccountFiles() : FixedFiles(database: db)
    let app = manager(files: files, secure: secure)
    try await app.launch()
    #expect(
      await app.state.phase
        == (fileState == .signedIn ? .expired(nil, chosenEmail: nil) : .welcome(nil)))
    #expect(secure.sessionReads.withLock { $0 } == (fileState == .missing ? 0 : 1))
    #expect(!secure.invalid.withLock { $0 })
    #expect(secure.revocations() == (fileState == .missing ? [:] : ["queued": "pending-example"]))
  }

  @Test func inaccessibleDatabaseCanBeOpenedAtNextLaunch() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "honome.sqlite")
    let files = SQLiteAccountFiles(folder: folder)
    do {
      let db = try files.create(build: testBuild, at: testNow, restoring: nil)
      try db.saveSignIn(savedSession().account)
    }
    let original = try Data(contentsOf: file)
    let filenames = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    let app = manager(files: files, secure: InMemorySecureStore())
    try await app.launch()
    #expect(await app.state.phase == .launching)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == filenames)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    #expect(try Data(contentsOf: file) == original)
    try await app.launch()
    #expect(await app.state.phase == .expired(nil, chosenEmail: nil))
    #expect(await app.state.account == savedSession().account)
  }

  @Test func savedSessionIncludesVersionAndReadsLegacyData() throws {
    var json = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(savedSession())) as? [String: Any])
    #expect(json.removeValue(forKey: "version") as? Int == 1)
    let legacy = try JSONSerialization.data(withJSONObject: json)
    #expect(try JSONDecoder().decode(StoredSession.self, from: legacy) == savedSession())
    json["version"] = 2
    let future = try JSONSerialization.data(withJSONObject: json)
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode(StoredSession.self, from: future)
    }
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

  @Test func secureReadFailureBeforeLogoutLeavesTheSessionActive() async throws {
    let key = savedSession()
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    try db.saveSignIn(key.account)
    let secure = FaultSecureStore()
    secure.backing.saveSession(key)
    let app = manager(files: FixedFiles(database: db), secure: secure)
    try await app.launch()
    secure.protected.withLock { $0 = true }
    await #expect(throws: SecureStoreError.self) { try await app.signOut() }
    #expect(await app.state.phase == .tabs(nil))
    #expect(try db.snapshot().account == key.account)
    #expect(secure.backing.session() == key)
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
    try await app.signOut()
    #expect(await app.state.phase == .welcome(.signedOut))
    #expect(try db.snapshot().account == nil)
    secure.queueFails.withLock { $0 = false }
    await app.flushRevocations(connected: false)
    #expect(secure.backing.session() == nil)
    #expect(secure.revocations() == [key.account.ticket.sessionId: key.refreshToken])
    await app.flushRevocations(connected: true)
    #expect(secure.revocations().isEmpty)
  }
}
