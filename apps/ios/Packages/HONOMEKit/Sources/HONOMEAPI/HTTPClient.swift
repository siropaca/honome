import Foundation

public enum APICodec {
  public static func decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let value = try decoder.singleValueContainer()
      let text = try value.decode(String.self)
      for fractional in [true, false] {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: fractional).parse(
          text)
        {
          return date
        }
      }
      throw DecodingError.dataCorruptedError(
        in: value, debugDescription: "Expected an ISO 8601 date")
    }
    return decoder
  }

  /// Encodes UTC dates at millisecond precision without truncating floating-point error.
  public static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var value = encoder.singleValueContainer()
      guard let milliseconds = Int64(exactly: (date.timeIntervalSince1970 * 1000).rounded()) else {
        throw EncodingError.invalidValue(
          date, .init(codingPath: encoder.codingPath, debugDescription: "Expected a finite date"))
      }
      let remainder = milliseconds % 1000
      let seconds = milliseconds / 1000 - (remainder < 0 ? 1 : 0)
      let fraction = remainder < 0 ? remainder + 1000 : remainder
      let whole = Date(timeIntervalSince1970: Double(seconds)).formatted(.iso8601)
      let suffix = String(format: "%03d", Int(fraction))
      try value.encode("\(whole.dropLast()).\(suffix)Z")
    }
    return encoder
  }
}

public enum Distribution: String, Sendable { case direct, store }

public struct HTTPFailure: Error, Sendable {
  public let status: Int
  public let problem: APIProblem?
  public let update: ClientTooOldProblem?
  public let otherAccount: OtherAccountProblem?
  public let syncReset: SyncResetProblem?
  public let recordOperation: RecordOperationProblem?
  public let retryAfter: String?
  public let requestId: UUID?

  public init(
    status: Int, problem: APIProblem? = nil, update: ClientTooOldProblem? = nil,
    otherAccount: OtherAccountProblem? = nil, syncReset: SyncResetProblem? = nil,
    recordOperation: RecordOperationProblem? = nil, retryAfter: String? = nil,
    requestId: UUID? = nil
  ) {
    self.status = status
    self.problem = problem
    self.update = update
    self.otherAccount = otherAccount
    self.syncReset = syncReset
    self.recordOperation = recordOperation
    self.retryAfter = retryAfter
    self.requestId = requestId
  }
}

public protocol AccountAPI: Sendable {
  func status() async throws -> AppStatusResponse
  func startAttempt(_ request: AttemptRequest) async throws -> AuthAttemptsResponse
  func signIn(_ request: AuthGoogleRequest) async throws -> AuthGoogleResponse
  func refresh(_ request: AuthRefreshRequest) async throws -> AuthRefreshResponse
  func revoke(_ request: AuthRevokeRequest) async throws
  func me(accessToken: String) async throws -> MeResponse
  func sendDiagnostics(
    _ request: DiagnosticsReportsRequest, accessToken: String
  ) async throws -> DiagnosticsReportsResponse
}

/// A request never carries credentials to a redirect target or into a shared URL cache.
public final class NoHTTPRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  public func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

public struct HTTPClient: AccountAPI {
  private let base: URL
  private let build: Int
  private let channel: Distribution
  let session: URLSession
  private let requestId: @Sendable () -> UUID

  public init?(
    base: URL, build: Int, channel: Distribution,
    configuration: URLSessionConfiguration = .ephemeral,
    requestId: @escaping @Sendable () -> UUID = { UUID() }
  ) {
    self.init(
      base: base, build: build, channel: channel, configuration: configuration,
      requestId: requestId, permitsTestLoopback: false)
  }

  #if DEBUG
    /// Connects package integration tests to their isolated Node process.
    package init?(
      testLoopback base: URL, build: Int, configuration: URLSessionConfiguration = .ephemeral
    ) {
      self.init(
        base: base, build: build, channel: .direct, configuration: configuration,
        requestId: { UUID() }, permitsTestLoopback: true)
    }
  #endif

  #if targetEnvironment(simulator)
    /// Connects an isolated development-app test to its owned loopback fixture.
    public init?(simulatorFixture base: URL, build: Int) {
      guard base.scheme == "http", base.host == "127.0.0.1", let port = base.port,
        port >= 1024, ![8081, 8082, 4176, 8787, 8790].contains(port)
      else { return nil }
      self.init(
        base: base, build: build, channel: .direct, configuration: .ephemeral,
        requestId: { UUID() }, permitsTestLoopback: true)
    }
  #endif

  /// Sets up a transport confined to a single validated origin.
  private init?(
    base: URL, build: Int, channel: Distribution, configuration: URLSessionConfiguration,
    requestId: @escaping @Sendable () -> UUID, permitsTestLoopback: Bool
  ) {
    let loopback = permitsTestLoopback && base.scheme == "http" && base.host == "127.0.0.1"
    guard base.scheme == "https" || loopback, base.host != nil, base.user == nil,
      base.password == nil,
      base.query == nil, base.fragment == nil, build > 0
    else { return nil }
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    self.base = base
    self.build = build
    self.channel = channel
    self.session = URLSession(
      configuration: configuration, delegate: NoHTTPRedirects(), delegateQueue: nil)
    self.requestId = requestId
  }

  public func health() async throws -> HealthResponse { try await json(.health) }
  public func status() async throws -> AppStatusResponse { try await json(.appStatus) }

  public func startAttempt(_ request: AttemptRequest) async throws -> AuthAttemptsResponse {
    try await json(.authAttempts, body: request)
  }

  public func signIn(_ request: AuthGoogleRequest) async throws -> AuthGoogleResponse {
    try await json(.authGoogle, body: request)
  }

  public func refresh(_ request: AuthRefreshRequest) async throws -> AuthRefreshResponse {
    try await json(.authRefresh, body: request)
  }

  public func revoke(_ request: AuthRevokeRequest) async throws {
    _ = try await send(.authRevoke, body: request)
  }

  public func me(accessToken: String) async throws -> MeResponse {
    try await json(.me, token: accessToken)
  }

  public func sendDiagnostics(
    _ request: DiagnosticsReportsRequest, accessToken: String
  ) async throws -> DiagnosticsReportsResponse {
    try await json(.diagnosticsReports, body: request, token: accessToken)
  }

  /// Sends an allowlisted usage batch on the session's origin.
  public func sendUsage(
    _ request: UsageEventsRequest, accessToken: String
  ) async throws -> UsageEventsResponse {
    try await json(.usageEvents, body: request, token: accessToken)
  }

  /// Decodes the JSON success body for an established route.
  func json<Output: Decodable>(
    _ route: APIRoute, body: (any Encodable & Sendable)? = nil, token: String? = nil,
    timeout: TimeInterval? = nil
  ) async throws -> Output {
    let data = try await send(route, body: body, token: token, timeout: timeout)
    do { return try APICodec.decoder().decode(Output.self, from: data) } catch {
      throw URLError(.cannotDecodeContentData)
    }
  }

  private func send(
    _ route: APIRoute, body: (any Encodable & Sendable)?, token: String? = nil,
    timeout: TimeInterval? = nil
  ) async throws -> Data {
    let request = try makeRequest(route, body: body, token: token, timeout: timeout)
    let (data, response) = try await boundedRequest(route, timeout: timeout) {
      try await session.data(for: request)
    }
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    guard http.statusCode == route.request.status else { throw failure(http, data: data) }
    if route == .recordsChanges, data.count > RecordLimits.pageBytes {
      throw URLError(.dataLengthExceedsMaximum)
    }
    return data
  }

  /// Constructs an ephemeral request on the configured origin with the common API headers.
  func makeRequest(
    _ route: APIRoute, body: (any Encodable & Sendable)? = nil, token: String? = nil,
    timeout: TimeInterval? = nil
  ) throws -> URLRequest {
    let endpoint = route.request
    var request = URLRequest(
      url: base.appending(path: endpoint.path), cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: timeout ?? endpoint.timeout)
    if route == .photosRead {
      request.timeoutInterval = min(timeout ?? 30, session.configuration.timeoutIntervalForRequest)
    }
    request.httpMethod = endpoint.method
    if route == .usageEvents { request.networkServiceType = .background }
    request.setValue("ios", forHTTPHeaderField: APIHeader.platform)
    request.setValue(String(build), forHTTPHeaderField: APIHeader.build)
    request.setValue(channel.rawValue, forHTTPHeaderField: APIHeader.channel)
    request.setValue(requestId().uuidString.lowercased(), forHTTPHeaderField: APIHeader.requestId)
    request.setValue("application/json, \(APIMediaType.problem)", forHTTPHeaderField: "Accept")
    if let token {
      request.setValue("Bearer \(token)", forHTTPHeaderField: APIHeader.authorization)
    }
    if let body {
      request.httpBody = try APICodec.encoder().encode(body)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return request
  }

  /// Bounds total request time even if bytes continue to arrive.
  func boundedRequest<Value: Sendable>(
    _ route: APIRoute, timeout: TimeInterval? = nil,
    operation: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    let limit = timeout ?? route.request.timeout
    return try await withThrowingTaskGroup(of: Value.self) { tasks in
      tasks.addTask(operation: operation)
      tasks.addTask {
        try await Task.sleep(for: .seconds(limit))
        throw URLError(.timedOut)
      }
      defer { tasks.cancelAll() }
      guard let first = try await tasks.next() else { throw CancellationError() }
      return first
    }
  }

  /// Decodes an error only when its media type, status and problem identity agree.
  func failure(_ response: HTTPURLResponse, data: Data) -> HTTPFailure {
    let decoder = APICodec.decoder()
    let status = response.statusCode
    let media = response.value(forHTTPHeaderField: "Content-Type")?.split(separator: ";").first
    var problem: APIProblem?
    if media?.trimmingCharacters(in: .whitespaces).lowercased() == APIMediaType.problem,
      let decoded = try? decoder.decode(APIProblem.self, from: data),
      decoded.status == status, decoded.type == "urn:honome:error:\(decoded.code.rawValue)"
    {
      problem = decoded
    }
    return HTTPFailure(
      status: status, problem: problem,
      update: status == 403 && problem?.code == .clientTooOld
        ? try? decoder.decode(ClientTooOldProblem.self, from: data) : nil,
      otherAccount: status == 409 && problem?.code == .otherAccount
        ? try? decoder.decode(OtherAccountProblem.self, from: data) : nil,
      syncReset: status == 409 && problem?.code == .syncReset
        ? try? decoder.decode(SyncResetProblem.self, from: data) : nil,
      recordOperation: problem != nil && (status == 409 || status == 422)
        ? try? decoder.decode(RecordOperationProblem.self, from: data) : nil,
      retryAfter: response.value(forHTTPHeaderField: APIHeader.retryAfter),
      requestId: response.value(forHTTPHeaderField: APIHeader.requestId).flatMap(
        UUID.init(uuidString:)))
  }
}
