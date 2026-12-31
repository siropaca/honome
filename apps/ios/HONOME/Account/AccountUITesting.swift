#if targetEnvironment(simulator)
  import Foundation
  import HONOMEAPI
  import HONOMEAccount
  import HONOMEDomain
  import HONOMEStore
  import Synchronization

  nonisolated enum UITestAccount: String, Sendable {
    case signedOut, signedIn, expired

    static var active: Bool {
      Bundle.main.object(forInfoDictionaryKey: "HONOMEUITesting") as? String == "YES"
    }

    static var freshWindow: Bool {
      active && ProcessInfo.processInfo.arguments.contains("-uiTestFreshWindow")
    }

    /// Holds the sign-in notice while a UI test observes its exact text.
    static var keepsSignInStrip: Bool {
      active && ProcessInfo.processInfo.arguments.contains("-uiTestKeepSignInStrip")
    }

    static var initial: Self {
      let args = ProcessInfo.processInfo.arguments
      guard let index = args.firstIndex(of: "-uiTestState"), args.indices.contains(index + 1) else {
        return .signedOut
      }
      guard let state = Self(rawValue: args[index + 1]) else {
        preconditionFailure("Invalid UI test state")
      }
      return state
    }

    static let accountId = "9bc7a99e-8bdc-49ad-a4d6-777eb2a904a4"
    static let sessionId = "017f22e2-79b0-7cc3-98c4-dc0c0c07398f"
    static let email = "honome-ui@example.com"

    func seed(
      files: InMemoryAccountFiles, secure: InMemorySecureStore, build: Int
    ) throws {
      guard self != .signedOut else { return }
      let now = Date()
      let database = try files.create(build: build, at: now, restoring: nil)
      let account = RememberedAccount(
        ticket: .init(accountId: Self.accountId, sessionId: Self.sessionId, generation: 1),
        subject: "ui-test", email: Self.email, signedInAt: now)
      try database.saveSignIn(account)
      if self == .signedIn {
        secure.saveSession(
          .init(
            account: account, accessToken: "test-access",
            accessTokenExpiresAt: now.addingTimeInterval(3600),
            refreshToken: "test-refresh"))
      }
    }

    static func client(build: Int, channel: Distribution) -> HTTPClient {
      let config = URLSessionConfiguration.ephemeral
      config.protocolClasses = [UITestHTTPProtocol.self]
      guard let base = URL(string: "https://api.invalid"),
        let client = HTTPClient(base: base, build: build, channel: channel, configuration: config)
      else { preconditionFailure("Invalid UI test HTTP configuration") }
      return client
    }
  }

  private nonisolated enum UITestReplies {
    static let offset = Mutex<[String: Int]>([:])

    static func next(_ key: String) -> String {
      let args = ProcessInfo.processInfo.arguments
      guard let flag = args.firstIndex(of: key), args.indices.contains(flag + 1) else {
        return "ok"
      }
      let values = args[flag + 1].split(separator: ",")
      return offset.withLock { offsets in
        let index = offsets[key, default: 0]
        offsets[key] = index + 1
        return values.indices.contains(index) ? String(values[index]) : "ok"
      }
    }
  }

  nonisolated struct UITestGoogle: GoogleSignIn {
    private static let waiting = Mutex(false)
    static var isWaiting: Bool { waiting.withLock { $0 } }

    func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity {
      let result = UITestReplies.next("-uiTestGoogleResults")
      switch result {
      case "cancelled": throw GoogleSignInError.cancelled
      case "failed": throw GoogleSignInError.failed
      case "waiting":
        Self.waiting.withLock { $0 = true }
        defer { Self.waiting.withLock { $0 = false } }
        try await Task.sleep(for: .seconds(30))
      default: break
      }
      return GoogleIdentity(
        idToken: "ui-test-token", subject: result == "other" ? "ui-test-other" : "ui-test",
        email: result == "other" ? "other@example.com" : UITestAccount.email,
        expiresAt: Date().addingTimeInterval(3600))
    }
  }

  /// Intercepts every request. An address or route outside the fixture is a test failure,
  /// recorded before rejecting the request without opening a connection.
  nonisolated final class UITestHTTPProtocol: URLProtocol, @unchecked Sendable {
    private static let audit = Mutex((blocked: 0, served: 0))
    static var blocked: Int { audit.withLock { $0.blocked } }
    static var served: Int { audit.withLock { $0.served } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
      guard let url = request.url, url.scheme == "https", url.host == "api.invalid" else {
        Self.audit.withLock { $0.blocked += 1 }
        client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        return
      }
      let method = request.httpMethod ?? ""
      let key =
        switch (method, url.path) {
        case ("POST", "/v1/auth/attempts"): "-uiTestAttemptResults"
        case ("POST", "/v1/auth/google"): "-uiTestServerResults"
        case ("GET", "/v1/app/status"): "-uiTestStatusResults"
        default: ""
        }
      let result = key.isEmpty ? "ok" : UITestReplies.next(key)
      let transportError: URLError.Code? =
        switch result {
        case "offline": .notConnectedToInternet
        case "lostConnection": .networkConnectionLost
        case "serverDown": .timedOut
        default: nil
        }
      if let transportError {
        Self.audit.withLock { $0.served += 1 }
        client?.urlProtocol(self, didFailWithError: URLError(transportError))
        return
      }
      guard let fixture = Self.reply(path: url.path, method: method, result: result) else {
        Self.audit.withLock { $0.blocked += 1 }
        client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        return
      }
      Self.audit.withLock { $0.served += 1 }
      guard
        let reply = HTTPURLResponse(
          url: url, statusCode: fixture.status, httpVersion: nil,
          headerFields: [
            "Content-Type": fixture.status >= 400 ? "application/problem+json" : "application/json"
          ])
      else {
        client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
        return
      }
      client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
      if let data = fixture.data { client?.urlProtocol(self, didLoad: data) }
      client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func reply(path: String, method: String, result: String) -> (
      status: Int, data: Data?
    )? {
      let account = ["id": UITestAccount.accountId, "email": UITestAccount.email]
      let expiry = Date().addingTimeInterval(3600).formatted(.iso8601)
      let session = [
        "id": UITestAccount.sessionId, "accessToken": "test-access",
        "refreshToken": "test-refresh", "accessTokenExpiresAt": expiry,
      ]
      let payload: [String: Any]
      switch (method, path) {
      case ("GET", "/v1/app/status"):
        let tooOld =
          result == "old" || ProcessInfo.processInfo.arguments.contains("-uiTestOldBuild")
        payload = [
          "client": tooOld ? "too_old" : "ok", "minBuild": tooOld ? 2 : 1, "updateUrl": NSNull(),
        ]
      case ("GET", "/v1/me"):
        payload = [
          "account": account, "session": ["id": UITestAccount.sessionId],
          "features": ["premium": true],
        ]
      case ("POST", "/v1/auth/attempts"):
        if result == "accountNotFound" {
          let problem: [String: Any] = [
            "type": "urn:honome:error:account_not_found", "title": "Account not found",
            "status": 404, "code": "account_not_found",
          ]
          return (404, try? JSONSerialization.data(withJSONObject: problem))
        }
        payload = ["nonce": "test-nonce", "expiresAt": expiry]
      case ("POST", "/v1/auth/google"):
        payload = [
          "account": [
            "id": UITestAccount.accountId, "email": UITestAccount.email,
            "createdNow": result != "existing",
          ], "session": session,
        ]
      case ("POST", "/v1/auth/refresh"): payload = session
      case ("POST", "/v1/auth/revoke"): return (204, nil)
      default: return nil
      }
      return (200, try? JSONSerialization.data(withJSONObject: payload))
    }
  }
#endif
