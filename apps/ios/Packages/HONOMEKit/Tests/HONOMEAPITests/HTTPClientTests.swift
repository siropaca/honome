import Foundation
import Synchronization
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
    case "/v1/photos/prepare":
      let retention = request.value(forHTTPHeaderField: "Authorization") == "Bearer retention"
      #expect(request.timeoutInterval == (retention ? 255 : 30))
      status = 503
      body = ""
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

  /// Normal save and download recovery requests use the short route deadline.
  @Test func ordinaryPhotoPrepareHasThirtySecondDeadline() throws {
    let api = try makeClient()
    #expect(try api.makeRequest(.photosPrepare).timeoutInterval == 30)
  }

  /// Checks the actual URLRequest for both callers of the same prepare endpoint.
  @Test(arguments: [false, true])
  func prepareRequestUsesCallersDeadline(retention: Bool) async throws {
    let api = try makeClient()
    let input = PhotosPrepareRequest(
      owner: UUID().uuidString, epoch: UUID().uuidString, photoId: "photo", saveId: "save",
      itemId: "item", sha256: String(repeating: "a", count: 64), byteCount: 1, mediaType: .imageJpeg
    )
    do {
      _ = try await api.prepareRecordPhoto(
        input, accessToken: retention ? "retention" : "record",
        purpose: retention ? .retention : .record)
      Issue.record("Expected transport fixture refusal")
    } catch let failure as HTTPFailure {
      #expect(failure.status == 503)
    }
  }

  #if os(macOS) && DEBUG
    /// Proves idle and total deadlines differ using actual sockets and file transfers.
    @Test(arguments: ["stall", "slow"])
    func photoTransferTimeout(_ speed: String) async throws {
      guard ProcessInfo.processInfo.environment["HONOME_RECORD_LOCAL"] == "1" else { return }
      let port = try #require(ProcessInfo.processInfo.environment["HONOME_RECORD_PORT"])
      let root = try #require(URL(string: "http://127.0.0.1:\(port)/transfer/\(speed)"))
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForRequest = 2
      let api = try #require(HTTPClient(testLoopback: root, build: 478, configuration: config))
      let owner = UUID().uuidString.lowercased()
      let epoch = UUID().uuidString.lowercased()
      let photo = "00000000-0000-7000-8000-000000000001"
      let save = "00000000-0000-7000-8000-000000000002"
      let start = ContinuousClock.now
      do {
        let reply = try await api.readRecordPhoto(
          .init(owner: owner, epoch: epoch, photoId: photo), accessToken: "fixture")
        #expect(reply.bytes == Data(repeating: 5, count: 12))
        #expect(reply.saveID == save)
        #expect(speed == "slow")
        #expect(ContinuousClock.now - start > .seconds(2))
      } catch {
        #expect(speed == "stall")
        #expect((error as? URLError)?.code == .timedOut)
        #expect(ContinuousClock.now - start < .seconds(6))
      }
    }

    /// Runs two slow PUTs together against real TCP receive windows.
    @Test func slowUplinkCompletesTwoPhotoUploads() async throws {
      guard ProcessInfo.processInfo.environment["HONOME_RECORD_LOCAL"] == "1" else { return }
      let port = try #require(ProcessInfo.processInfo.environment["HONOME_TRANSFER_PORT"])
      let root = try #require(URL(string: "http://127.0.0.1:\(port)/slow"))
      let full = ProcessInfo.processInfo.environment["HONOME_TRANSFER_FULL"] == "1"
      let config = URLSessionConfiguration.ephemeral
      if !full { config.timeoutIntervalForRequest = 2 }
      let api = try #require(HTTPClient(testLoopback: root, build: 478, configuration: config))
      let start = ContinuousClock.now
      try await withThrowingTaskGroup(of: Void.self) { group in
        for count in [250_000, 500_000] {
          group.addTask {
            let count = full ? count * 10 : count
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try Data(repeating: 5, count: count).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let key = UUID().uuidString.lowercased()
            let progressReports = Mutex(0)
            try await api.putRecordPhoto(
              .init(
                owner: key, epoch: key, photoId: key, saveId: key, itemId: key,
                sha256: String(repeating: "a", count: 64), byteCount: count, mediaType: .imageJpeg),
              file: file, accessToken: "fixture",
              onProgress: { progressReports.withLock { $0 += 1 } })
            #expect(progressReports.withLock { $0 } > 0)
            if full {
              print("Slow PUT \(count) bytes finished after \(ContinuousClock.now - start)")
            }
          }
        }
        try await group.waitForAll()
      }
      #expect(ContinuousClock.now - start >= .seconds(full ? 150 : 14))
    }
  #endif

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
