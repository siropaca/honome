import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMEDomain
import HONOMEStore
import Synchronization

let testNow = Date(timeIntervalSince1970: 1_800_000_000)
let testBuild = 478
let testAccountA = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))
let testAccountB = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 2))
let testSessionA = UUID(uuid: (0, 0, 0, 0, 0, 0, 112, 0, 128, 0, 0, 0, 0, 0, 0, 1))
let testSessionB = UUID(uuid: (0, 0, 0, 0, 0, 0, 112, 0, 128, 0, 0, 0, 0, 0, 0, 2))

struct FixedClock: AccountClock { func now() -> Date { testNow } }
struct FixedRandom: AccountRandom {
  func bytes(count: Int) -> [UInt8] { Array(repeating: 42, count: count) }
}

func savedSession(
  account: UUID = testAccountA, session: UUID = testSessionA, generation: Int = 1
) -> StoredSession {
  StoredSession(
    account: .init(
      ticket: .init(
        accountId: account.uuidString.lowercased(),
        sessionId: session.uuidString.lowercased(), generation: generation),
      subject: "subject-example", email: "a@example.com", signedInAt: testNow),
    accessToken: "access-example", accessTokenExpiresAt: testNow.addingTimeInterval(3600),
    refreshToken: "refresh-example")
}

func signInResponse(account: UUID = testAccountA, session: UUID = testSessionA)
  -> AuthGoogleResponse
{
  AuthGoogleResponse(
    account: .init(id: account, email: "selected@example.com", createdNow: true),
    session: .init(
      id: session, accessToken: "welcome-access",
      accessTokenExpiresAt: testNow.addingTimeInterval(3600),
      refreshToken: "welcome-refresh"))
}

func apiFailure(_ status: Int, code: APIProblemCode) -> HTTPFailure {
  let exampleTitle = "Example problem"
  return HTTPFailure(
    status: status,
    problem: .init(
      type: "urn:honome:error:\(code.rawValue)", title: exampleTitle, status: status,
      code: code))
}

struct StubGoogle: GoogleSignIn {
  let action: @Sendable (String, GoogleSelection) async throws -> GoogleIdentity

  init(
    action: @escaping @Sendable (String, GoogleSelection) async throws -> GoogleIdentity = { _, _ in
      .init(
        idToken: "id-token-example", subject: "subject-example", email: "selected@example.com",
        expiresAt: testNow.addingTimeInterval(240))
    }
  ) { self.action = action }

  func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity {
    try await action(nonce, selection)
  }
}

struct StubAPI: AccountAPI {
  var onStatus: @Sendable () async throws -> AppStatusResponse = {
    .init(client: .ok, minBuild: 1, updateUrl: nil)
  }
  var onAttempt: @Sendable (AttemptRequest) async throws -> AuthAttemptsResponse = { _ in
    .init(nonce: "example-nonce", expiresAt: testNow.addingTimeInterval(900))
  }
  var onSignIn: @Sendable (AuthGoogleRequest) async throws -> AuthGoogleResponse = { _ in
    signInResponse()
  }
  var onRefresh: @Sendable (AuthRefreshRequest) async throws -> AuthRefreshResponse = { _ in
    .init(
      id: testSessionA, accessToken: "refreshed-access",
      accessTokenExpiresAt: testNow.addingTimeInterval(600), refreshToken: "refreshed-refresh")
  }
  var onRevoke: @Sendable (AuthRevokeRequest) async throws -> Void = { _ in }
  var onMe: @Sendable (String) async throws -> MeResponse = { _ in
    .init(
      account: .init(id: testAccountA, email: "changed@example.com"),
      session: .init(id: testSessionA), features: .init(premium: true))
  }
  var onDiagnostics:
    @Sendable (DiagnosticsReportsRequest, String) async throws -> DiagnosticsReportsResponse = {
      request, _ in .init(accepted: request.reports.map(\.reportId), duplicate: [], rejected: [])
    }
  func status() async throws -> AppStatusResponse { try await onStatus() }
  func startAttempt(_ request: AttemptRequest) async throws -> AuthAttemptsResponse {
    try await onAttempt(request)
  }
  func signIn(_ request: AuthGoogleRequest) async throws -> AuthGoogleResponse {
    try await onSignIn(request)
  }
  func refresh(_ request: AuthRefreshRequest) async throws -> AuthRefreshResponse {
    try await onRefresh(request)
  }
  func revoke(_ request: AuthRevokeRequest) async throws { try await onRevoke(request) }
  func me(accessToken: String) async throws -> MeResponse { try await onMe(accessToken) }
  func sendDiagnostics(
    _ request: DiagnosticsReportsRequest, accessToken: String
  ) async throws -> DiagnosticsReportsResponse { try await onDiagnostics(request, accessToken) }
}

actor ReplyGate<Value: Sendable> {
  private var awaiting: CheckedContinuation<Value, any Error>?
  private var observing: [CheckedContinuation<Void, Never>] = []

  func request() async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
      awaiting = continuation
      for observer in observing { observer.resume() }
      observing = []
    }
  }

  func waitForRequest() async {
    if awaiting != nil { return }
    await withCheckedContinuation { observing.append($0) }
  }

  func reply(_ result: Result<Value, any Error>) {
    awaiting?.resume(with: result)
    awaiting = nil
  }
}

struct FixedFiles: AccountDatabaseFiles {
  let database: any AccountDatabase

  func openExisting() -> DatabaseAccess { .ready(database) }
  func create(build: Int, at: Date, restoring: RememberedAccount?) throws -> any AccountDatabase {
    throw AccountOperationError.unavailable
  }
  func quarantine(at: Date) throws { throw AccountOperationError.unavailable }
}

final class FaultSecureStore: SecureStore {
  let backing = InMemorySecureStore()
  let saveFails = Mutex(false)
  let queueFails = Mutex(false)
  let protected = Mutex(false)
  let invalid = Mutex(false)
  let sessionReads = Mutex(0)

  func session() throws -> StoredSession? {
    sessionReads.withLock { $0 += 1 }
    if invalid.withLock({ $0 }) { throw SecureStoreError.invalidItem }
    if protected.withLock({ $0 }) { throw SecureStoreError.protectedData }
    return backing.session()
  }
  func saveSession(_ session: StoredSession) throws {
    if saveFails.withLock({ $0 }) { throw SecureStoreError.systemStatus(-1) }
    backing.saveSession(session)
  }
  func deleteSession() {
    invalid.withLock { $0 = false }
    backing.deleteSession()
  }
  func revocations() -> [String: String] { backing.revocations() }
  func queueRevocation(sessionId: String, refreshToken: String) throws {
    if queueFails.withLock({ $0 }) { throw SecureStoreError.systemStatus(-1) }
    backing.queueRevocation(sessionId: sessionId, refreshToken: refreshToken)
  }
  func deleteRevocation(sessionId: String) { backing.deleteRevocation(sessionId: sessionId) }
  func clearAll() throws {
    if protected.withLock({ $0 }) { throw SecureStoreError.protectedData }
    invalid.withLock { $0 = false }
    backing.clearAll()
  }
}

final class FaultDatabase: AccountDatabase {
  let underlying: SQLiteAccountDatabase
  let signInAttempts = Mutex(0)
  let failures: Int

  init(failures: Int) throws {
    self.failures = failures
    underlying = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
  }

  func snapshot() throws -> AccountSnapshot { try underlying.snapshot() }
  func saveSignIn(_ account: RememberedAccount) throws {
    let attempt = signInAttempts.withLock { count in
      count += 1
      return count
    }
    if attempt <= failures { throw StoreError.invalidGeneration }
    try underlying.saveSignIn(account)
  }
  func saveSignOut(generation: Int, at: Date) throws {
    try underlying.saveSignOut(generation: generation, at: at)
  }
  func expire(expected: SessionTicket, at: Date) throws {
    try underlying.expire(expected: expected, at: at)
  }
  func updateEmail(_ email: String) throws { try underlying.updateEmail(email) }
  func saveStatus(_ status: BuildStatus, at: Date) throws {
    try underlying.saveStatus(status, at: at)
  }
  func signInPeriods() throws -> [SignInPeriod] { try underlying.signInPeriods() }
  func diagnosticHistoryStart() throws -> Date { try underlying.diagnosticHistoryStart() }
}

func manager(
  files: any AccountDatabaseFiles, secure: any SecureStore, api: any AccountAPI = StubAPI(),
  google: any GoogleSignIn = StubGoogle()
) -> SessionManager {
  SessionManager(
    files: files, secure: secure, api: api, google: google, build: testBuild,
    channel: .direct, clock: FixedClock(), random: FixedRandom())
}

func liveManager(api: any AccountAPI) async throws -> (SessionManager, InMemorySecureStore) {
  let key = savedSession()
  let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
  try db.saveSignIn(key.account)
  let secure = InMemorySecureStore()
  secure.saveSession(key)
  let subject = manager(files: FixedFiles(database: db), secure: secure, api: api)
  try await subject.launch()
  return (subject, secure)
}
