import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMEStore
import Synchronization
import Testing

@Suite("Session generations", .timeLimit(.minutes(1)))
struct SessionConcurrencyTests {
  @Test(arguments: [false, true])
  func lateMeAfterSwitch(success: Bool) async throws {
    let gate = ReplyGate<MeResponse>()
    var api = StubAPI()
    api.onMe = { token in
      if token == "access-example" { return try await gate.request() }
      return .init(
        account: .init(id: testAccountB, email: "selected@example.com"),
        session: .init(id: testSessionB), features: .init(premium: true),
        consents: .init(privacy: .init(allowed: false, confirmedOrdinal: 2)))
    }
    api.onSignIn = { _ in signInResponse(account: testAccountB, session: testSessionB) }
    let (app, secure) = try await liveManager(api: api)
    let pending = Task { await app.checkAccount() }
    await gate.waitForRequest()
    try await app.signOut()
    await app.signIn(connected: true)
    #expect(await app.state.usageConsent == .unknown)
    await app.checkAccount()
    let before = await app.state
    #expect(before.usageConsent == .denied)
    let keys = secure.session()
    let revoke = secure.revocations()
    await gate.reply(
      success
        ? .success(
          .init(
            account: .init(id: testAccountA, email: "late@example.com"),
            session: .init(id: testSessionA),
            features: .init(premium: true),
            consents: .init(privacy: .init(allowed: true, confirmedOrdinal: 2))))
        : .failure(apiFailure(401, code: .accessTokenInvalid)))
    await pending.value
    #expect(before.account?.ticket.accountId == testAccountB.uuidString.lowercased())
    #expect(await app.state == before)
    #expect(secure.session() == keys)
    #expect(secure.revocations() == revoke)
  }

  /// Missing consent and transient failures leave capture unverified without changing sign-in.
  @Test func meConsentDependsOnTheVerifiedSessionAndPrivacyDecision() async throws {
    let next = Mutex<Result<MeResponse, any Error>>(
      .success(
        .init(
          account: .init(id: testAccountA, email: "a@example.com"),
          session: .init(id: testSessionA), features: .init(premium: true))))
    var api = StubAPI()
    api.onMe = { _ in try next.withLock { try $0.get() } }
    let (manager, _) = try await liveManager(api: api)
    await manager.checkAccount()
    #expect(await manager.state.usageConsent == .unknown)

    /// Returns a chosen privacy decision and a session ID to check against the ticket.
    func reply(_ allowed: Bool, ordinal: Int?, session: UUID = testSessionA) -> MeResponse {
      .init(
        account: .init(id: testAccountA, email: "a@example.com"),
        session: .init(id: session), features: .init(premium: true),
        consents: .init(privacy: .init(allowed: allowed, confirmedOrdinal: ordinal)))
    }
    next.withLock { $0 = .success(reply(true, ordinal: 2, session: testSessionB)) }
    await manager.checkAccount()
    #expect(await manager.state.usageConsent == .unknown)

    next.withLock { $0 = .success(reply(true, ordinal: 2)) }
    await manager.checkAccount()
    #expect(await manager.state.usageConsent == .confirmed(privacyOrdinal: 2))

    next.withLock { $0 = .failure(apiFailure(503, code: .unavailable)) }
    await manager.checkAccount()
    #expect(await manager.state.usageConsent == .unknown)
    #expect(await manager.state.phase == .tabs(nil))

    next.withLock { $0 = .success(reply(false, ordinal: nil)) }
    await manager.checkAccount()
    #expect(await manager.state.usageConsent == .denied)
  }

  /// A failed check is retried on reconnection; duplicate path reports do not issue requests.
  @Test(arguments: [false, true])
  func reconnectChecksPrivacyConsent(previousFailure: Bool) async throws {
    let calls = Mutex(0)
    var api = StubAPI()
    api.onMe = { _ in
      let index = calls.withLock {
        $0 += 1
        return $0
      }
      if previousFailure && index == 1 { throw apiFailure(503, code: .unavailable) }
      return .init(
        account: .init(id: testAccountA, email: "a@example.com"),
        session: .init(id: testSessionA), features: .init(premium: true),
        consents: .init(privacy: .init(allowed: true, confirmedOrdinal: 2)))
    }
    let (manager, _) = try await liveManager(api: api)
    let initialCalls = previousFailure ? 1 : 0
    if previousFailure { await manager.checkAccount() }
    await manager.updateConnectivity(false)
    #expect(await manager.state.usageConsent == .unknown)
    #expect(calls.withLock { $0 } == initialCalls)

    await manager.updateConnectivity(true)
    for _ in 0..<10 { await manager.updateConnectivity(true) }
    for _ in 0..<100 {
      if await manager.state.usageConsent == .confirmed(privacyOrdinal: 2) { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await manager.state.usageConsent == .confirmed(privacyOrdinal: 2))
    await manager.updateConnectivity(true)
    #expect(calls.withLock { $0 } == initialCalls + 1)
  }

  @Test(arguments: [false, true])
  func lateRefreshAfterSwitch(success: Bool) async throws {
    let gate = ReplyGate<AuthRefreshResponse>()
    var api = StubAPI()
    api.onRefresh = { _ in try await gate.request() }
    api.onMe = { _ in throw apiFailure(401, code: .accessTokenInvalid) }
    api.onSignIn = { _ in signInResponse(account: testAccountB, session: testSessionB) }
    let (app, secure) = try await liveManager(api: api)
    let pending = Task { await app.checkAccount() }
    await gate.waitForRequest()
    try await app.signOut()
    await app.signIn(connected: true)
    let before = await app.state
    let keys = secure.session()
    let response = AuthRefreshResponse(
      id: testSessionA, accessToken: "late-access",
      accessTokenExpiresAt: testNow.addingTimeInterval(600), refreshToken: "late-refresh")
    await gate.reply(
      success ? .success(response) : .failure(apiFailure(401, code: .sessionRevoked)))
    await pending.value
    #expect(before.account?.ticket.accountId == testAccountB.uuidString.lowercased())
    #expect(await app.state == before)
    #expect(secure.session() == keys)
    #expect(
      secure.revocations()[testSessionA.uuidString.lowercased()]
        == (success ? "late-refresh" : "refresh-example"))
  }

  @Test(arguments: [false, true])
  func lateSignInAfterSwitch(success: Bool) async throws {
    let gate = ReplyGate<AuthGoogleResponse>()
    let sent = Mutex(0)
    var api = StubAPI()
    api.onSignIn = { _ in
      let count = sent.withLock { value in
        value += 1
        return value
      }
      if count == 1 { return try await gate.request() }
      return signInResponse(account: testAccountB, session: testSessionB)
    }
    let secure = InMemorySecureStore()
    let app = manager(files: InMemoryAccountFiles(), secure: secure, api: api)
    try await app.launch()
    let pending = Task { await app.signIn(connected: true) }
    await gate.waitForRequest()
    try await app.signOut()
    await app.signIn(connected: true)
    let before = await app.state
    let keys = secure.session()
    await gate.reply(
      success ? .success(signInResponse()) : .failure(apiFailure(503, code: .unavailable)))
    await pending.value
    #expect(before.account?.ticket.accountId == testAccountB.uuidString.lowercased())
    #expect(await app.state == before)
    #expect(secure.session() == keys)
    #expect(secure.revocations().count == (success ? 1 : 0))
  }

  @Test func concurrent401sShareOneRefresh() async throws {
    let gate = ReplyGate<AuthRefreshResponse>()
    let count = Mutex(0)
    var api = StubAPI()
    api.onRefresh = { _ in
      let index = count.withLock { value in
        value += 1
        return value
      }
      guard index == 1 else { throw AccountOperationError.invalidResponse }
      return try await gate.request()
    }
    let (app, secure) = try await liveManager(api: api)
    let ticket = try #require(await app.sessionTicket)
    let send: @Sendable (String) async throws -> String = { token in
      if token == "access-example" { throw apiFailure(401, code: .accessTokenInvalid) }
      return token
    }
    async let first = app.authorized(ticket: ticket, request: send)
    async let second = app.authorized(ticket: ticket, request: send)
    await gate.waitForRequest()
    await gate.reply(
      .success(
        .init(
          id: testSessionA, accessToken: "new-access",
          accessTokenExpiresAt: testNow.addingTimeInterval(600), refreshToken: "new-refresh")))
    let results = try await [first, second]
    #expect(results == ["new-access", "new-access"])
    #expect(count.withLock { $0 } == 1)
    #expect(secure.session()?.refreshToken == "new-refresh")
  }

  @Test func revokedRefreshKeepsRememberedAccount() async throws {
    var api = StubAPI()
    api.onMe = { _ in throw apiFailure(401, code: .accessTokenInvalid) }
    api.onRefresh = { _ in throw apiFailure(401, code: .sessionRevoked) }
    let (app, secure) = try await liveManager(api: api)
    await app.checkAccount()
    #expect(await app.state.account == savedSession().account)
    #expect(await app.state.phase == .expired(nil, chosenEmail: nil))
    #expect(secure.session() == nil)
  }

  @Test(arguments: [false, true])
  func cancellingRepickRestoresTheNoticeAndOriginalAttempt(reauth: Bool) async throws {
    let attempts = Mutex(0)
    let sent = Mutex<[AuthGoogleRequest]>([])
    let pages = Mutex<[GoogleSelection]>([])
    var api = StubAPI()
    api.onAttempt = { _ in
      attempts.withLock { $0 += 1 }
      return .init(nonce: "example-nonce", expiresAt: testNow.addingTimeInterval(900))
    }
    api.onSignIn = { request in
      let count = sent.withLock {
        $0.append(request)
        return $0.count
      }
      if count == 1 { throw URLError(.networkConnectionLost) }
      return signInResponse()
    }
    let google = StubGoogle { _, selection in
      let count = pages.withLock {
        $0.append(selection)
        return $0.count
      }
      if count == 2 { throw GoogleSignInError.cancelled }
      return .init(
        idToken: "original-token", subject: savedSession().account.subject, email: "a@example.com",
        expiresAt: testNow.addingTimeInterval(300))
    }
    let db = try SQLiteAccountDatabase.inMemory(build: testBuild, at: testNow)
    if reauth { try db.saveSignIn(savedSession().account) }
    let app = manager(
      files: FixedFiles(database: db), secure: InMemorySecureStore(), api: api, google: google)
    try await app.launch()
    await app.signIn(connected: true)
    let prior = await app.state.phase
    #expect(
      prior
        == (reauth
          ? .expired(.lostConnection, chosenEmail: nil) : .welcome(.signIn(.lostConnection))))
    await app.signIn(connected: true, selection: .accountPicker)
    #expect(await app.state.phase == prior)
    await app.signIn(connected: true, retrying: true)
    #expect(attempts.withLock { $0 } == 2)
    let initialSelection: GoogleSelection =
      reauth ? .loginHint(savedSession().account.subject) : .accountPicker
    #expect(pages.withLock { $0 } == [initialSelection, .accountPicker])
    let requests = sent.withLock { $0 }
    #expect(requests.count == 2)
    #expect(requests.first?.attemptId == requests.last?.attemptId)
    #expect(requests.first?.attemptSecret == requests.last?.attemptSecret)
    #expect(requests.map(\.idToken) == ["original-token", "original-token"])
  }

  @Test func refreshingAnAttemptKeepsTheSelectedAccountAcross503() async throws {
    let attempts = Mutex(0)
    let pages = Mutex<[GoogleSelection]>([])
    var api = StubAPI()
    api.onAttempt = { _ in
      let count = attempts.withLock {
        $0 += 1
        return $0
      }
      if count == 2 { throw apiFailure(503, code: .unavailable) }
      return .init(nonce: "example-nonce", expiresAt: testNow.addingTimeInterval(900))
    }
    api.onSignIn = { _ in throw URLError(.networkConnectionLost) }
    let google = StubGoogle { _, selection in
      pages.withLock { $0.append(selection) }
      return .init(
        idToken: "expiring-token", subject: "chosen", email: "a@example.com",
        expiresAt: testNow.addingTimeInterval(60))
    }
    let app = manager(
      files: InMemoryAccountFiles(), secure: InMemorySecureStore(), api: api, google: google)
    try await app.launch()
    await app.signIn(connected: true)
    await app.signIn(connected: true, retrying: true)
    #expect(await app.state.phase == .welcome(.signIn(.serverDown)))
    await app.signIn(connected: true, retrying: true)
    #expect(attempts.withLock { $0 } == 3)
    #expect(pages.withLock { $0 } == [.accountPicker, .loginHint("chosen")])
  }

  @Test func lostRefreshResponseResendsTheOriginalToken() async throws {
    let tokens = Mutex<[String]>([])
    var api = StubAPI()
    api.onMe = { token in
      if token == "access-example" { throw apiFailure(401, code: .accessTokenInvalid) }
      return .init(
        account: .init(id: testAccountA, email: "a@example.com"),
        session: .init(id: testSessionA), features: .init(premium: true))
    }
    api.onRefresh = { request in
      let count = tokens.withLock {
        $0.append(request.refreshToken)
        return $0.count
      }
      if count == 1 { throw URLError(.networkConnectionLost) }
      return .init(
        id: testSessionA, accessToken: "replacement-access",
        accessTokenExpiresAt: testNow.addingTimeInterval(3600), refreshToken: "replacement-refresh")
    }
    let (app, secure) = try await liveManager(api: api)
    await app.checkAccount()
    #expect(await app.state.phase == .tabs(nil))
    #expect(secure.session()?.refreshToken == "refresh-example")
    await app.checkAccount()
    #expect(tokens.withLock { $0 } == ["refresh-example", "refresh-example"])
    #expect(secure.session()?.refreshToken == "replacement-refresh")
  }

  @Test func retryAfterLostResponseKeepsAttemptAndAgreement() async throws {
    let requests = Mutex<[AuthGoogleRequest]>([])
    let attempts = Mutex(0)
    var api = StubAPI()
    api.onAttempt = { request in
      attempts.withLock { $0 += 1 }
      guard case .welcome(let welcome) = request else {
        throw AccountOperationError.invalidResponse
      }
      #expect(welcome.consent.agreedAt == testNow)
      #expect(welcome.consent.bundle == WelcomeConsent.bundle)
      return .init(nonce: "example-nonce", expiresAt: testNow.addingTimeInterval(900))
    }
    api.onSignIn = { request in
      let count = requests.withLock { values in
        values.append(request)
        return values.count
      }
      if count == 1 { throw URLError(.networkConnectionLost) }
      return signInResponse()
    }
    let app = manager(files: InMemoryAccountFiles(), secure: InMemorySecureStore(), api: api)
    try await app.launch()
    await app.signIn(connected: true)
    #expect(await app.state.phase == .welcome(.signIn(.lostConnection)))
    await app.signIn(connected: true, retrying: true)
    let submitted = requests.withLock { $0 }
    #expect(submitted.count == 2)
    #expect(submitted.first == submitted.last)
    #expect(attempts.withLock { $0 } == 1)
    #expect(await app.state.account != nil)
  }
}
