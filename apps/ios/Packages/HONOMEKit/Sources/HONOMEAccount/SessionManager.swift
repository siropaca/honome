import CryptoKit
import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

public enum AccountPhase: Equatable, Sendable {
  case launching
  case welcome(WelcomeNotice?)
  case tabs(SignInNotice?)
  case expired(SignInOutcome?, chosenEmail: String?)
  case update(Distribution, url: String?)
}

public enum WelcomeNotice: Equatable, Sendable {
  case signedOut
  case signIn(SignInOutcome)
}

public struct SignInNotice: Equatable, Identifiable, Sendable {
  public let id: UUID
  public let email: String
  public let created: Bool
}

public struct AccountNotice: Equatable, Identifiable, Sendable {
  public enum Kind: Equatable, Sendable {
    case signedOut, signOutFailed
    case signIn(SignInOutcome)
  }

  public let id: UUID
  public let kind: Kind
}

public struct SignInProgress: Equatable, Identifiable, Sendable {
  public let id: UUID
  public let stage: SignInStage
}

public enum AccountLaunchStorageIssue: Equatable, Sendable {
  case insufficientSpace
}

public struct AccountState: Equatable, Sendable {
  public let phase: AccountPhase
  public let account: RememberedAccount?
  public let generation: Int
  public let underlyingPhase: AccountPhase
  public let notice: AccountNotice?
  public let signInProgress: SignInProgress?
  public var signingIn: Bool { signInProgress != nil }
  public let databaseRecovery: String?
  public let launchStorageIssue: AccountLaunchStorageIssue?
  public let usageConsent: UsageConsent
  public internal(set) var appStoreUpdateURL: String? = nil
}

public enum AccountOperationError: Error { case unavailable, stale, invalidResponse }

public actor SessionManager {
  let api: (any AccountAPI)?
  let recordRemote: (any RecordWriteAPI)?
  var recordStorageCache: (ticket: SessionTicket, version: String, storage: RecordStorage)?
  private(set) var recordPreviewsUnsupported = false
  let clock: any AccountClock
  private let files: any AccountDatabaseFiles
  private let secure: any SecureStore
  private let google: (any GoogleSignIn)?
  private let random: any AccountRandom
  let build: Int
  private let channel: Distribution
  var database: (any AccountDatabase)?
  private var session: StoredSession?
  private var account: RememberedAccount?
  private var generation = 0
  private var phase = AccountPhase.launching
  private var launchStorageIssue: AccountLaunchStorageIssue?
  private var status: BuildStatus?
  private var recovery: String?
  private var operation: SignInProgress?
  private var notice: AccountNotice?
  private var retry: SignInRetry?
  private var recoveryRequired = false
  private var revoking = false
  private var reachable: Bool?
  private var checkingStatus = false
  private var checkingMe: SessionTicket?
  private var checkedUsageConsent: (ticket: SessionTicket, value: UsageConsent)?
  private var usageOpening: SessionTicket?
  var sendingDiagnostics = false
  private var revocationRetryAt: Date?
  var diagnosticsRetryAt: Date?
  private var refreshTask: (ticket: SessionTicket, task: Task<StoredSession, any Error>)?
  private var observers: [UUID: AsyncStream<AccountState>.Continuation] = [:]

  func markRecordPreviewsUnsupported() {
    recordPreviewsUnsupported = true
  }

  private enum SignInRetry: Sendable {
    case sameAttempt(PendingAttempt)
    case selectedAccount(subject: String, agreedAt: Date)
    case accountPicker
  }

  private struct PendingAttempt: Sendable {
    let request: AuthGoogleRequest
    let identity: GoogleIdentity
    let expiresAt: Date
    let agreedAt: Date
  }

  public init(
    files: any AccountDatabaseFiles, secure: any SecureStore, api: (any AccountAPI)?,
    google: (any GoogleSignIn)?, build: Int, channel: Distribution,
    clock: any AccountClock = SystemAccountClock(),
    random: any AccountRandom = SystemAccountRandom(),
    recordRemote: (any RecordWriteAPI)? = nil
  ) {
    self.files = files
    self.secure = secure
    self.api = api
    self.recordRemote = recordRemote ?? api as? any RecordWriteAPI
    self.google = google
    self.build = build
    self.channel = channel
    self.clock = clock
    self.random = random
  }

  public var state: AccountState {
    let displayed =
      status?.build == build && status?.verdict == .tooOld
      ? .update(channel, url: status?.updateUrl) : phase
    return .init(
      phase: displayed, account: account, generation: generation,
      underlyingPhase: phase, notice: notice, signInProgress: operation, databaseRecovery: recovery,
      launchStorageIssue: launchStorageIssue,
      usageConsent: checkedUsageConsent?.ticket == sessionTicket
        ? checkedUsageConsent?.value ?? .unknown : .unknown,
      appStoreUpdateURL: channel == .store ? status?.updateUrl : nil)
  }

  public func updates() -> AsyncStream<AccountState> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: AccountState.self, bufferingPolicy: .bufferingNewest(1))
    observers[id] = continuation
    continuation.yield(state)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.removeObserver(id) }
    }
    return stream
  }

  private func removeObserver(_ id: UUID) { observers[id] = nil }
  private func publish() { for observer in observers.values { observer.yield(state) } }

  /// Rechecks consent on an offline-to-online transition without delaying the reachability caller.
  public func updateConnectivity(_ reachable: Bool) {
    let restored = self.reachable == false && reachable
    self.reachable = reachable
    guard restored, let ticket = sessionTicket else { return }
    Task { [weak self] in await self?.checkAccount(expected: ticket) }
  }

  /// Resolves local state first. Protected data can be retried without opening or mutating it.
  public func launch(protectedDataAvailable: Bool = true) throws {
    guard database == nil, protectedDataAvailable else { return }
    do {
      try openLocal()
    } catch SecureStoreError.protectedData {
      return
    } catch let error where StoreError.isOutOfSpace(error) {
      if launchStorageIssue != .insufficientSpace {
        launchStorageIssue = .insufficientSpace
        publish()
      }
      return
    } catch {
      guard StoreError.shouldRetryOpening(error) else { throw error }
      return
    }
    launchStorageIssue = nil
    publish()
  }

  private func openLocal() throws {
    let access = try files.openExisting()
    let key: StoredSession?
    let db: any AccountDatabase
    switch access {
    case .missing:
      try secure.clearAll()
      key = nil
      db = try files.create(build: build, at: clock.now(), restoring: nil)
    case .ready(let existing):
      key = try readSessionForLaunch()
      db = existing
    case .unreadable(let reason):
      key = try readSessionForLaunch()
      let now = clock.now()
      try files.quarantine(at: now)
      db = try files.create(build: build, at: now, restoring: key?.account)
      recovery = reason
    }

    let saved = try db.snapshot()
    // Decide the underlying phase separately so it is usable when the update overlay lifts.
    let decision = launchDecision(
      protectedDataAvailable: true, build: build,
      database: .ready(account: saved.account?.ticket, status: nil), session: key?.account.ticket)
    var launchPhase = decision.phase
    let now = clock.now()
    if launchPhase == .tabs, let ticket = saved.account?.ticket,
      let local = db as? SQLiteAccountDatabase,
      try local.refreshSyncTiming(expected: ticket, at: now).expiredAt != nil
    {
      // The previous process may have stopped after recording expiry and before removing the key.
      launchPhase = .expired
    }
    if decision.keychain == .queueRevocation || launchPhase != decision.phase, let key {
      try retire(key)
    }
    if launchPhase == .expired, let ticket = saved.account?.ticket {
      try db.expire(expected: ticket, at: now)
    }

    session = launchPhase == .tabs ? key : nil
    account = saved.account
    status = saved.status
    generation = saved.generation
    switch launchPhase {
    case .tabs: phase = .tabs(nil)
    case .expired: phase = .expired(nil, chosenEmail: nil)
    default: phase = .welcome(nil)
    }
    database = db
  }

  private func readSessionForLaunch() throws -> StoredSession? {
    do {
      return try secure.session()
    } catch SecureStoreError.invalidItem {
      try secure.deleteSession()
      return nil
    }
  }

  public func dismissNotice(id: UUID) {
    if notice?.id == id {
      notice = nil
    } else if case .tabs(let strip) = phase, strip?.id == id {
      phase = .tabs(nil)
    } else {
      return
    }
    publish()
  }

  public func signIn(
    connected: Bool?, selection requestedSelection: GoogleSelection? = nil, retrying: Bool = false,
    prepareReauthentication: (@Sendable (SessionTicket) async -> Bool)? = nil
  ) async {
    guard !Task.isCancelled, operation == nil, let database, session == nil,
      status?.verdict != .tooOld || status?.build != build
    else { return }
    guard
      signInOutcome(stage: .beforeAttempt, event: .preflight(connected: reachable ?? connected))
        == .continue
    else {
      show(.offline)
      return
    }
    guard let api, let google else {
      show(.failed)
      return
    }
    let id = UUID()
    let originalGeneration = generation
    let remembered = account
    let previousPhase = phase
    let previousRetry = retry
    let restoreOnCancel: Bool
    switch (requestedSelection, previousPhase) {
    case (.accountPicker?, .welcome(.signIn(.lostConnection))),
      (.accountPicker?, .welcome(.signIn(.serverDown))),
      (.accountPicker?, .expired(.lostConnection, _)),
      (.accountPicker?, .expired(.serverDown, _)),
      (.loginHint(_)?, .expired(.otherAccount, _)),
      (nil, .expired(.otherAccount, _)):
      restoreOnCancel = true
    default:
      restoreOnCancel = false
    }
    retry = nil
    operation = .init(id: id, stage: .attempt)
    publish()
    defer {
      if operation?.id == id {
        if Task.isCancelled, generation == originalGeneration { retry = previousRetry }
        operation = nil
        publish()
      }
    }
    var stage = SignInStage.attempt
    var completed: PendingAttempt?
    do {
      if recoveryRequired, let key = try secure.session() { try retire(key) }
      recoveryRequired = false
      let now = clock.now()
      var selection =
        requestedSelection ?? remembered.map { .loginHint($0.subject) } ?? .accountPicker
      var agreedAt = now
      if retrying, requestedSelection == nil {
        switch previousRetry {
        case .sameAttempt(let pending):
          agreedAt = pending.agreedAt
          let outcome = signInOutcome(
            stage: .honome,
            event: .retry(
              idTokenRemainingMs: pending.identity.expiresAt.timeIntervalSince(now) * 1000,
              attemptRemainingMs: pending.expiresAt.timeIntervalSince(now) * 1000,
              hasChosenAccount: true))
          if outcome == .retryWithSameAttempt {
            completed = pending
          } else {
            selection = .loginHint(pending.identity.subject)
            retry = .selectedAccount(subject: pending.identity.subject, agreedAt: agreedAt)
          }
        case .selectedAccount(let subject, let originalAgreement):
          agreedAt = originalAgreement
          selection = .loginHint(subject)
          retry = previousRetry
        case .accountPicker:
          selection = .accountPicker
          retry = previousRetry
        case nil:
          break
        }
      }
      if completed == nil {
        let attemptId = try uuidV7(
          timestampMs: Int64(now.timeIntervalSince1970 * 1000), randomBytes: random.bytes(count: 10)
        )
        let secret = Data(try random.bytes(count: 32))
        guard secret.count == 32 else { throw AccountOperationError.unavailable }
        let hash = Data(SHA256.hash(data: secret)).base64URL
        let request: AttemptRequest
        if let remembered {
          guard let expected = UUID(uuidString: remembered.ticket.accountId) else {
            throw AccountOperationError.invalidResponse
          }
          request = .reauth(
            .init(attemptId: attemptId, secretHash: hash, expectedAccountId: expected))
        } else {
          request = .welcome(
            .init(
              attemptId: attemptId, secretHash: hash,
              consent: .init(bundle: WelcomeConsent.bundle, agreedAt: agreedAt)))
        }
        let attempt = try await api.startAttempt(request)
        guard isCurrent(id, originalGeneration), !Task.isCancelled else { return }
        stage = .google
        operation = .init(id: id, stage: stage)
        publish()
        let identity = try await google.identity(nonce: attempt.nonce, selection: selection)
        guard isCurrent(id, originalGeneration), !Task.isCancelled else { return }
        retry = nil
        if let remembered, identity.subject != remembered.subject {
          show(.otherAccount, email: identity.email)
          return
        }
        completed = PendingAttempt(
          request: .init(
            attemptId: attemptId, attemptSecret: secret.base64URL, idToken: identity.idToken),
          identity: identity, expiresAt: attempt.expiresAt, agreedAt: agreedAt)
      }
      guard let completed else { throw AccountOperationError.unavailable }
      stage = .honome
      operation = .init(id: id, stage: stage)
      publish()
      let answer = try await api.signIn(completed.request)
      let ticket = SessionTicket(
        accountId: answer.account.id.uuidString.lowercased(),
        sessionId: answer.session.id.uuidString.lowercased(), generation: originalGeneration + 1)
      guard isCurrent(id, originalGeneration), !Task.isCancelled else {
        try secure.queueRevocation(
          sessionId: ticket.sessionId, refreshToken: answer.session.refreshToken)
        return
      }
      guard remembered == nil || ticket.accountId == remembered?.ticket.accountId else {
        try secure.queueRevocation(
          sessionId: ticket.sessionId, refreshToken: answer.session.refreshToken)
        throw AccountOperationError.invalidResponse
      }
      if let remembered, let prepareReauthentication {
        let ready = await prepareReauthentication(remembered.ticket)
        guard ready, isCurrent(id, originalGeneration), account?.ticket == remembered.ticket,
          !Task.isCancelled
        else {
          try secure.queueRevocation(
            sessionId: ticket.sessionId, refreshToken: answer.session.refreshToken)
          throw AccountOperationError.stale
        }
      }
      let newAccount = RememberedAccount(
        ticket: ticket, subject: completed.identity.subject, email: answer.account.email,
        signedInAt: clock.now())
      let newSession = StoredSession(
        account: newAccount, accessToken: answer.session.accessToken,
        accessTokenExpiresAt: answer.session.accessTokenExpiresAt,
        refreshToken: answer.session.refreshToken)
      try commitSignIn(newSession, database: database)
      session = newSession
      account = newAccount
      generation = ticket.generation
      recordStorageCache = nil
      phase = .tabs(.init(id: UUID(), email: newAccount.email, created: answer.account.createdNow))
      retry = nil
      notice = nil
    } catch {
      guard isCurrent(id, originalGeneration), !Task.isCancelled else { return }
      let outcome = Self.outcome(error, stage: stage, connected: reachable ?? connected)
      if outcome == .cancelled, restoreOnCancel {
        phase = previousPhase
        retry = previousRetry
        return
      }
      if outcome == .lostConnection || outcome == .serverDown {
        if stage == .honome, let completed { retry = .sameAttempt(completed) }
        if let google = error as? GoogleSignInError {
          switch google {
          case .exchangeNetwork, .exchangeHTTP: retry = .accountPicker
          case .cancelled, .failed: break
          }
        }
      }
      if outcome == .update, (error as? HTTPFailure)?.update != nil {
        do { try applyUpdate(error) } catch { show(.failed) }
      } else {
        show(
          outcome == .update ? .failed : outcome,
          email: (error as? HTTPFailure)?.otherAccount?.chosenEmail)
      }
    }
  }

  private func isCurrent(_ id: UUID, _ startingGeneration: Int) -> Bool {
    operation?.id == id && startingGeneration == generation
  }

  public func cancelReauthentication(expected ticket: SessionTicket) {
    guard account?.ticket == ticket, case .expired = phase, operation != nil else { return }
    operation = nil
    publish()
  }

  private func commitSignIn(_ key: StoredSession, database: any AccountDatabase) throws {
    do {
      try secure.saveSession(key)
    } catch {
      try secure.queueRevocation(
        sessionId: key.account.ticket.sessionId, refreshToken: key.refreshToken)
      throw error
    }
    do {
      do { try database.saveSignIn(key.account) } catch { try database.saveSignIn(key.account) }
    } catch {
      recoveryRequired = true
      try retire(key)
      recoveryRequired = false
      throw error
    }
  }

  public func signOut(showNotice: Bool = true) throws {
    try signOut(showNotice: showNotice, confirming: nil)
  }

  func signOut(
    showNotice: Bool = true, confirming confirmation: (SessionTicket, RecordSignOutSummary)?
  ) throws {
    let key: StoredSession?
    do {
      guard let database else { throw AccountOperationError.unavailable }
      // Read before committing so protected data does not interrupt a committed logout.
      key = try secure.session()
      let at = clock.now()
      if let (ticket, summary) = confirmation {
        guard let database = database as? SQLiteAccountDatabase else {
          throw AccountOperationError.unavailable
        }
        try database.saveSignOut(expected: ticket, confirming: summary, at: at)
      } else {
        try database.saveSignOut(generation: generation + 1, at: at)
      }
    } catch let changed as RecordSignOutConfirmationError {
      throw changed
    } catch {
      if showNotice, account != nil {
        notice = .init(id: UUID(), kind: .signOutFailed)
        publish()
      }
      throw error
    }
    generation += 1
    recordStorageCache = nil
    session = nil
    account = nil
    retry = nil
    operation = nil
    refreshTask = nil
    phase = .welcome(showNotice ? .signedOut : nil)
    notice = showNotice ? .init(id: UUID(), kind: .signedOut) : nil
    publish()
    if let key {
      recoveryRequired = true
      // The database commit is final. A revocation flush will retry the remaining work.
      do {
        try retire(key)
        recoveryRequired = false
      } catch { return }
    }
  }

  private func retire(_ key: StoredSession) throws {
    try secure.queueRevocation(
      sessionId: key.account.ticket.sessionId, refreshToken: key.refreshToken)
    try secure.deleteSession()
  }

  private func show(_ outcome: SignInOutcome, email: String? = nil) {
    if account != nil {
      let prior: String?
      if case .expired(_, let selected) = phase { prior = selected } else { prior = nil }
      phase = .expired(outcome, chosenEmail: email ?? prior)
    } else {
      phase = .welcome(.signIn(outcome))
    }
    notice = outcome == .otherAccount ? nil : .init(id: UUID(), kind: .signIn(outcome))
    if operation == nil { publish() }
  }

  private func applyUpdate(_ error: any Error) throws {
    guard let update = (error as? HTTPFailure)?.update else { return }
    try saveStatus(.init(build: build, verdict: .tooOld, updateUrl: update.updateUrl))
  }

  private func saveStatus(_ newStatus: BuildStatus) throws {
    status = newStatus
    publish()
    try database?.saveStatus(newStatus, at: clock.now())
  }

  public func checkStatus() async {
    guard let api, database != nil, !checkingStatus else { return }
    checkingStatus = true
    defer { checkingStatus = false }
    do {
      let reply = try await api.status()
      guard let verdict = BuildVerdict(rawValue: reply.client.rawValue) else { return }
      try saveStatus(.init(build: build, verdict: verdict, updateUrl: reply.updateUrl))
    } catch { return }
  }

  /// Checks the existing account endpoint without gating sign-in or record work on the reply.
  public func checkAccount(expected: SessionTicket? = nil) async {
    guard let api, let ticket = sessionTicket, expected == nil || expected == ticket,
      checkingMe != ticket
    else { return }
    checkingMe = ticket
    defer { if checkingMe == ticket { checkingMe = nil } }

    let reply = try? await authorized(ticket: ticket) { try await api.me(accessToken: $0) }
    guard var key = session, key.account.ticket == ticket else { return }
    guard let reply,
      reply.account.id.uuidString.lowercased() == ticket.accountId,
      reply.session.id.uuidString.lowercased() == ticket.sessionId
    else {
      updateUsageConsent(.unknown, ticket: ticket)
      return
    }
    updateUsageConsent(UsageConsent(privacy: reply.consents?.privacy), ticket: ticket)
    guard account?.email != reply.account.email else { return }
    do {
      let changed = RememberedAccount(
        ticket: ticket, subject: key.account.subject, email: reply.account.email,
        signedInAt: key.account.signedInAt)
      if key.account.email != changed.email {
        key.account = changed
        try secure.saveSession(key)
        session = key
      }
      try database?.updateEmail(reply.account.email)
      account = changed
      publish()
    } catch { return }
  }

  /// Publishes consent separately from email changes and only for the session that fetched it.
  private func updateUsageConsent(_ value: UsageConsent, ticket: SessionTicket) {
    guard state.usageConsent != value else { return }
    checkedUsageConsent = (ticket, value)
    publish()
  }

  /// Stops collection as soon as the current session no longer has verified permission.
  func usageIsActive(_ ticket: SessionTicket) -> Bool {
    syncSessionIsActive(ticket) && state.usageConsent.permitsCollection
  }

  /// Counts one opening when the account first has verified permission in this session.
  func claimUsageOpening(_ ticket: SessionTicket) -> Bool {
    guard usageIsActive(ticket), usageOpening != ticket else { return false }
    usageOpening = ticket
    return true
  }

  public func flushRevocations(connected: Bool? = nil) async {
    guard database != nil, !revoking else { return }
    revoking = true
    defer { revoking = false }
    do {
      if recoveryRequired, let key = try secure.session() { try retire(key) }
      recoveryRequired = false
      guard let api, (reachable ?? connected) != false,
        revocationRetryAt.map({ $0 <= clock.now() }) ?? true
      else { return }
      let queued = try secure.revocations()
      guard !queued.isEmpty else { return }
      try await api.revoke(.init(refreshTokens: Array(queued.values).sorted()))
      let current = try secure.revocations()
      for (id, token) in queued where current[id] == token {
        try secure.deleteRevocation(sessionId: id)
      }
    } catch {
      revocationRetryAt = retryDate(error)
      // Revocations have no ticket and may be sent while signed out.
      try? applyUpdate(error)
    }
  }

  func retryDate(_ error: any Error) -> Date? {
    guard let failure = error as? HTTPFailure, failure.status == 429,
      let retryAfter = failure.retryAfter
    else { return nil }
    if let seconds = Int(retryAfter), seconds >= 0 {
      return clock.now().addingTimeInterval(Double(seconds))
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
    return formatter.date(from: retryAfter)
  }

  public var sessionTicket: SessionTicket? { session?.account.ticket }

  /// Uses the current access key for best-effort usage without refreshing or changing account state.
  func sendUsage(_ request: UsageEventsRequest, ticket: SessionTicket) async throws
    -> UsageEventsResponse
  {
    try Task.checkCancellation()
    guard syncSessionIsActive(ticket),
      let client = api as? HTTPClient ?? recordRemote as? HTTPClient, let session,
      request.owner == ticket.accountId, session.accessTokenExpiresAt > clock.now()
    else { throw AccountOperationError.stale }
    return try await client.sendUsage(request, accessToken: session.accessToken)
  }

  /// Applies a reply only to the session that sent it, including after a single access retry.
  public func authorized<Value: Sendable>(
    ticket: SessionTicket, request: @Sendable (String) async throws -> Value
  ) async throws -> Value {
    guard var key = session, key.account.ticket == ticket else { throw AccountOperationError.stale }
    if key.accessTokenExpiresAt.timeIntervalSince(clock.now()) <= 300 {
      key = try await refreshed(ticket: ticket, rejected: key.accessToken)
    }
    do {
      return try await send(request, with: key)
    } catch let error as HTTPFailure
      where error.status == 401 && error.problem?.code == .accessTokenInvalid
    {
      let newKey = try await refreshed(ticket: ticket, rejected: key.accessToken)
      return try await send(request, with: newKey)
    }
  }

  private func send<Value: Sendable>(
    _ request: @Sendable (String) async throws -> Value, with key: StoredSession
  ) async throws -> Value {
    let ticket = key.account.ticket
    guard ticket == sessionTicket else { throw AccountOperationError.stale }
    do {
      let value = try await request(key.accessToken)
      guard ticket == sessionTicket else { throw AccountOperationError.stale }
      return value
    } catch {
      guard ticket == sessionTicket else { throw AccountOperationError.stale }
      if let failure = error as? HTTPFailure, failure.status == 401,
        failure.problem?.code == .sessionRevoked || failure.problem?.code == .sessionExpired
      {
        try Task.checkCancellation()
        try expireSession(ticket)
      } else {
        try applyUpdate(error)
      }
      throw error
    }
  }

  private func refreshed(ticket: SessionTicket, rejected: String) async throws -> StoredSession {
    guard let api, let current = session, ticket == current.account.ticket else {
      throw AccountOperationError.stale
    }
    if current.accessToken != rejected { return current }
    if let refreshTask, refreshTask.ticket == ticket { return try await refreshTask.task.value }
    let task = Task {
      try await finishRefresh(api: api, current: current)
    }
    refreshTask = (ticket, task)
    return try await task.value
  }

  private func finishRefresh(api: any AccountAPI, current: StoredSession) async throws
    -> StoredSession
  {
    let ticket = current.account.ticket
    defer { if refreshTask?.ticket == ticket { refreshTask = nil } }
    do {
      let reply = try await api.refresh(.init(refreshToken: current.refreshToken))
      let sessionId = reply.id.uuidString.lowercased()
      guard var key = session, ticket == key.account.ticket else {
        try secure.queueRevocation(sessionId: sessionId, refreshToken: reply.refreshToken)
        throw AccountOperationError.stale
      }
      guard sessionId == ticket.sessionId else {
        try secure.queueRevocation(sessionId: sessionId, refreshToken: reply.refreshToken)
        throw AccountOperationError.invalidResponse
      }
      key.refreshToken = reply.refreshToken
      key.accessToken = reply.accessToken
      key.accessTokenExpiresAt = reply.accessTokenExpiresAt
      try secure.saveSession(key)
      session = key
      return key
    } catch {
      guard ticket == sessionTicket else { throw AccountOperationError.stale }
      let outcome = Self.outcome(error, stage: .refresh, connected: reachable)
      if outcome == .expired {
        try expireSession(ticket)
      } else {
        try applyUpdate(error)
      }
      throw error
    }
  }

  private func expireSession(_ ticket: SessionTicket) throws {
    session = nil
    phase = .expired(nil, chosenEmail: nil)
    notice = nil
    defer { publish() }
    do {
      try database?.expire(expected: ticket, at: clock.now())
    } catch {
      try? secure.deleteSession()
      throw error
    }
    try secure.deleteSession()
  }

  private static func outcome(
    _ error: any Error, stage: SignInStage, connected: Bool?
  ) -> SignInOutcome {
    if let http = error as? HTTPFailure {
      return signInOutcome(
        stage: stage, event: .http(status: http.status, code: http.problem?.code.rawValue))
    }
    if let google = error as? GoogleSignInError {
      switch google {
      case .cancelled: return signInOutcome(stage: stage, event: .google(.cancelledLogin))
      case .failed: return .failed
      case .exchangeNetwork(let code):
        return networkOutcome(code, stage: .googleExchange, connected: connected)
      case .exchangeHTTP(let status):
        return signInOutcome(stage: .googleExchange, event: .http(status: status, code: nil))
      }
    }
    if let network = error as? URLError {
      return networkOutcome(network.code, stage: stage, connected: connected)
    }
    return .failed
  }

  private static func networkOutcome(
    _ code: URLError.Code, stage: SignInStage, connected: Bool?
  ) -> SignInOutcome {
    let name =
      switch code {
      case .notConnectedToInternet: "notConnectedToInternet"
      case .networkConnectionLost: "networkConnectionLost"
      case .dataNotAllowed: "dataNotAllowed"
      case .internationalRoamingOff: "internationalRoamingOff"
      case .timedOut: "timedOut"
      case .cannotConnectToHost: "cannotConnectToHost"
      case .cannotFindHost: "cannotFindHost"
      case .secureConnectionFailed: "secureConnectionFailed"
      case .badServerResponse: "badServerResponse"
      default: "unknown"
      }
    return signInOutcome(stage: stage, event: .network(connected: connected, error: name))
  }
}
