#if INTERNAL
  import Foundation
  import HONOMEAPI
  import HONOMEAccount
  import HONOMEDiagnostics
  import HONOMEDomain
  import HONOMEStore
  import Synchronization

  nonisolated final class DeveloperAccount: Sendable {
    enum Fault: String, CaseIterable, Sendable {
      case lostReply, beforeKeychain, beforeDatabase, unavailable, slow, googleRejected, lostRefresh
    }

    struct Switches: Sendable {
      var fault: Fault?
      var beforeDatabase = false
      var offline = false
    }

    let switches = Mutex(Switches())
    let base: URL?
    let build: Int
    let channel: Distribution
    private let adminToken: String?
    private let rawKeys: any SecureStore
    private let files: any AccountDatabaseFiles
    private let transport: URLSession

    init(
      base: URL?, build: Int, channel: Distribution, adminToken: String?,
      keys: any SecureStore, files: any AccountDatabaseFiles
    ) {
      self.base = base?.scheme == "https" ? base : nil
      self.build = build
      self.channel = channel
      self.adminToken = adminToken
      self.rawKeys = keys
      self.files = files
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForRequest = 15
      transport = URLSession(configuration: config, delegate: NoHTTPRedirects(), delegateQueue: nil)
    }

    var offline: Bool { switches.withLock { $0.offline } }
    func setOffline(_ offline: Bool) { switches.withLock { $0.offline = offline } }
    func nextFault(_ fault: Fault?) { switches.withLock { $0.fault = fault } }

    func take(_ options: Set<Fault>) -> Fault? {
      switches.withLock {
        guard let fault = $0.fault, options.contains(fault) else { return nil }
        $0.fault = nil
        return fault
      }
    }

    func client(fault: String) throws -> HTTPClient {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.httpAdditionalHeaders = ["X-HONOME-Fault": fault]
      guard let base,
        let client = HTTPClient(
          base: base, build: build, channel: channel, configuration: configuration)
      else { throw AccountOperationError.unavailable }
      return client
    }

    struct Snapshot: Sendable {
      let account: String?
      let email: String?
      let session: String?
      let generation: Int?
      let expires: Date?
      let status: String?
      let revocations: Int
      let queued: Int
      let unowned: Int
      let unreadable: [String]
    }

    @concurrent
    func snapshot() async -> Snapshot {
      let key = try? rawKeys.session()
      let database: (any AccountDatabase)?
      if case .ready(let db)? = try? files.openExisting() { database = db } else { database = nil }
      let saved = try? database?.snapshot()
      let periods = (try? database?.signInPeriods()) ?? []
      let earliest = (try? database?.diagnosticHistoryStart()) ?? .distantFuture
      let reports = ((try? AppFiles.diagnostics.reports()) ?? []).filter { $0.kind == "crash" }
      let reader = MetricKitCrashReader()
      let unowned = reports.filter { report in
        guard let bytes = try? Data(contentsOf: report.file),
          let crash = try? reader.crash(from: bytes)
        else { return true }
        let start = crash.occurrence.occurredAt ?? crash.occurrence.startedAt
        return start < earliest
          || diagnosticOwner(periods: periods, occurrence: crash.occurrence) == nil
      }.count
      let remembered = saved?.account ?? key?.account
      let address = remembered?.email
      let masked = address.flatMap { email -> String? in
        guard let at = email.firstIndex(of: "@"), at != email.startIndex else { return nil }
        return email.prefix(1) + "…" + email[at...]
      }
      return .init(
        account: remembered.map { String($0.ticket.accountId.prefix(8)) }, email: masked,
        session: key.map { String($0.account.ticket.sessionId.prefix(8)) },
        generation: saved?.generation, expires: key?.accessTokenExpiresAt,
        status: saved?.status.map { "\($0.build) · \($0.verdict.rawValue)" },
        revocations: (try? rawKeys.revocations().count) ?? 0, queued: reports.count,
        unowned: unowned,
        unreadable: ((try? FileManager.default.contentsOfDirectory(atPath: AppFiles.folder.path))
          ?? [])
          .filter { $0.hasPrefix("honome.unreadable-") && $0.hasSuffix(".sqlite") }.sorted())
    }

    func configure(_ key: String, value: any Sendable, manager: SessionManager) async throws {
      guard let adminToken else { throw AccountOperationError.unavailable }
      let data = try JSONSerialization.data(withJSONObject: ["value": value])
      _ = try await send("/v1/dev/config/" + key, method: "PUT", body: data, token: adminToken)
      await manager.checkStatus()
    }

    func changeAccount(_ action: String, manager: SessionManager) async throws -> Int {
      guard let ticket = await manager.sessionTicket else {
        throw AccountOperationError.unavailable
      }
      let status = try await manager.authorized(ticket: ticket) { token in
        switch action {
        case "revoke":
          return try await self.send(
            "/v1/dev/sessions/current/revoke", method: "POST", token: token)
        case "email":
          let body = try JSONSerialization.data(withJSONObject: ["email": "changed@example.com"])
          return try await self.send(
            "/v1/dev/accounts/current/email", method: "POST", body: body, token: token)
        default:
          return try await self.send(
            "/v1/dev/gated", method: "GET", token: token, allowsForbidden: true)
        }
      }
      await manager.checkAccount()
      return status
    }

    private func send(
      _ path: String, method: String, body: Data? = nil, token: String,
      allowsForbidden: Bool = false
    ) async throws -> Int {
      guard let base else { throw AccountOperationError.unavailable }
      var request = URLRequest(url: base.appending(path: path))
      request.httpMethod = method
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
      request.setValue("ios", forHTTPHeaderField: "X-HONOME-Platform")
      request.setValue(String(build), forHTTPHeaderField: "X-HONOME-Build")
      request.setValue(channel.rawValue, forHTTPHeaderField: "X-HONOME-Channel")
      request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-Id")
      let (_, response) = try await transport.data(for: request)
      guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
      guard
        (200..<300).contains(response.statusCode) || (allowsForbidden && response.statusCode == 403)
      else { throw HTTPFailure(status: response.statusCode) }
      return response.statusCode
    }

    @concurrent
    func simulateRestore() async throws {
      try rawKeys.deleteSession()
      exit(0)
    }

    @concurrent
    func simulateReinstall() async throws {
      // Move the database aside before exit. Current readers retain their open file handles.
      let target = AppFiles.folder.appending(path: "honome.sqlite")
      let moved = AppFiles.folder.appending(path: "reinstall-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
      for suffix in ["-wal", "-shm", "-journal", ""] {
        let item = AppFiles.folder.appending(path: target.lastPathComponent + suffix)
        if FileManager.default.fileExists(atPath: item.path) {
          try FileManager.default.moveItem(
            at: item, to: moved.appending(path: item.lastPathComponent))
        }
      }
      exit(0)
    }
  }

  nonisolated struct DeveloperAPI: AccountAPI {
    let live: any AccountAPI
    let developer: DeveloperAccount
    func status() async throws -> AppStatusResponse { try await live.status() }
    func startAttempt(_ request: AttemptRequest) async throws -> AuthAttemptsResponse {
      switch developer.take([.unavailable, .slow]) {
      case .unavailable: try await developer.client(fault: "unavailable").startAttempt(request)
      case .slow: try await developer.client(fault: "slow=20000").startAttempt(request)
      default: try await live.startAttempt(request)
      }
    }
    func signIn(_ request: AuthGoogleRequest) async throws -> AuthGoogleResponse {
      if developer.take([.googleRejected]) != nil {
        return try await developer.client(fault: "google-rejected").signIn(request)
      }
      let reply = try await live.signIn(request)
      switch developer.take([.lostReply, .beforeKeychain, .beforeDatabase]) {
      case .lostReply: throw URLError(.networkConnectionLost)
      case .beforeKeychain: exit(0)
      case .beforeDatabase: developer.switches.withLock { $0.beforeDatabase = true }
      default: break
      }
      return reply
    }
    func refresh(_ request: AuthRefreshRequest) async throws -> AuthRefreshResponse {
      let reply = try await live.refresh(request)
      if developer.take([.lostRefresh]) != nil { throw URLError(.networkConnectionLost) }
      return reply
    }
    func revoke(_ request: AuthRevokeRequest) async throws { try await live.revoke(request) }
    func me(accessToken: String) async throws -> MeResponse {
      try await live.me(accessToken: accessToken)
    }
    func sendDiagnostics(
      _ request: DiagnosticsReportsRequest, accessToken: String
    ) async throws -> DiagnosticsReportsResponse {
      try await live.sendDiagnostics(request, accessToken: accessToken)
    }
  }

  nonisolated struct DeveloperSecureStore: SecureStore {
    let live: any SecureStore
    let developer: DeveloperAccount
    func session() throws -> StoredSession? { try live.session() }
    func saveSession(_ session: StoredSession) throws {
      try live.saveSession(session)
      if developer.switches.withLock({ $0.beforeDatabase }) { exit(0) }
    }
    func deleteSession() throws { try live.deleteSession() }
    func revocations() throws -> [String: String] { try live.revocations() }
    func queueRevocation(sessionId: String, refreshToken: String) throws {
      try live.queueRevocation(sessionId: sessionId, refreshToken: refreshToken)
    }
    func deleteRevocation(sessionId: String) throws {
      try live.deleteRevocation(sessionId: sessionId)
    }
    func clearAll() throws { try live.clearAll() }
  }
#endif
