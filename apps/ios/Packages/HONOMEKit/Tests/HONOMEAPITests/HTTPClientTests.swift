import Foundation
import Testing

@testable import HONOMEAPI

private final class StubHTTP: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url else { return }
    let status: Int
    let body: String
    switch url.path {
    case "/v1/me":
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example-access")
      #expect(request.value(forHTTPHeaderField: "X-HONOME-Platform") == "ios")
      #expect(request.value(forHTTPHeaderField: "X-HONOME-Build") == "478")
      #expect(request.value(forHTTPHeaderField: "X-HONOME-Channel") == "direct")
      #expect(request.value(forHTTPHeaderField: "X-Request-Id") != nil)
      #expect(request.timeoutInterval == 30)
      status = 403
      body =
        #"{"type":"urn:honome:error:client_too_old","title":"Old build","status":403,"code":"client_too_old","minBuild":479,"updateUrl":null}"#
    case "/v1/auth/revoke":
      #expect(request.httpMethod == "POST")
      #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
      status = 204
      body = ""
    default:
      status = 503
      body = "Unavailable"
    }
    guard
      let response = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: nil,
        headerFields: ["Content-Type": "application/problem+json", "Retry-After": "30"])
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if !body.isEmpty { client?.urlProtocol(self, didLoad: Data(body.utf8)) }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

@Suite("HTTP client")
struct HTTPClientTests {
  @Test func headersAndProblemDetails() async throws {
    let api = try makeClient()
    do {
      _ = try await api.me(accessToken: "example-access")
      Issue.record("Expected a 403")
    } catch let failure as HTTPFailure {
      #expect(failure.problem?.code == .clientTooOld)
      #expect(failure.update?.minBuild == 479)
      #expect(failure.retryAfter == "30")
    }
  }

  @Test func noContentAndNonJSONFailure() async throws {
    let api = try makeClient()
    try await api.revoke(.init(refreshTokens: ["example-refresh"]))
    do {
      _ = try await api.status()
      Issue.record("Expected a 503")
    } catch let failure as HTTPFailure {
      #expect(failure.status == 503)
      #expect(failure.problem == nil)
    }
  }

  private func makeClient() throws -> HTTPClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubHTTP.self]
    let base = try #require(URL(string: "https://api.invalid"))
    return try #require(
      HTTPClient(
        base: base, build: 478,
        channel: .direct, configuration: config))
  }
}
