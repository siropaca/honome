import Foundation
import HONOMEAPI
import Testing

@testable import HONOMEAccount

@Suite("Record synchronization retry policy")
struct RecordSyncRetryTests {
  /// Uses different schedules for hard rejections and transient network failures.
  @Test(arguments: [400, 403, 404, 409, 413, 422, 429, 500, 503])
  func retriesByStatus(_ status: Int) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let failure = HTTPFailure(status: status, retryAfter: status == 429 ? "97" : nil)
    let delays = (1...7).map {
      RecordSyncRetry.schedule(attempt: $0, error: failure, now: now, jitter: 0).seconds
    }
    switch status {
    case 429:
      #expect(delays == Array(repeating: 97, count: 7))
    case 500, 503:
      #expect(delays == [2, 5, 15, 30, 60, 300, 300])
    default:
      #expect(delays == [60, 300, 900, 900, 900, 900, 900])
    }
  }

  /// Treats Retry-After as a lower bound even when normal retries are released.
  @Test func rateLimitDateIsADeadline() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    let header = formatter.string(from: now.addingTimeInterval(180))
    let rate = RecordSyncRetry.schedule(
      attempt: 1, error: HTTPFailure(status: 429, retryAfter: header), now: now, jitter: -0.2)
    #expect(rate.seconds == 180)
    #expect(rate.serverDirected)
    let low = RecordSyncRetry.schedule(
      attempt: 6, error: URLError(.notConnectedToInternet), now: now, jitter: -0.2)
    let high = RecordSyncRetry.schedule(
      attempt: 6, error: URLError(.timedOut), now: now, jitter: 0.2)
    #expect(low.seconds == 240)
    #expect(high.seconds == 360)
  }
}
