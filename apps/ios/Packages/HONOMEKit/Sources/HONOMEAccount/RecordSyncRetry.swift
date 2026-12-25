import Foundation
import HONOMEAPI

/// Computes synchronization retry deadlines from the failure and the attempt already persisted.
enum RecordSyncRetry {
  struct Wait: Equatable {
    let seconds: Double
    let serverDirected: Bool
  }

  /// These HTTP statuses use a different backoff from transient network failures.
  static func isRejection(_ error: (any Error)?) -> Bool {
    guard let status = (error as? HTTPFailure)?.status else { return false }
    return [400, 403, 404, 409, 413, 422].contains(status)
  }

  /// Uses the server's deadline, the rejection schedule, or the jittered transient schedule.
  static func schedule(
    attempt: Int, error: (any Error)?, now: Date, jitter: Double
  ) -> Wait {
    let response = error as? HTTPFailure
    if response?.status == 429, let after = response?.retryAfter,
      let delay = retryAfter(after, now: now)
    {
      return .init(seconds: max(1, delay), serverDirected: true)
    }
    if isRejection(error) {
      let seconds = [60.0, 300, 900]
      return .init(seconds: seconds[min(max(1, attempt), seconds.count) - 1], serverDirected: false)
    }
    let seconds = [2.0, 5, 15, 30, 60, 300]
    let selected = seconds[min(max(1, attempt), seconds.count) - 1]
    return .init(seconds: selected * (1 + min(0.2, max(-0.2, jitter))), serverDirected: false)
  }

  /// Parses both permitted Retry-After forms without using the user's locale or time zone.
  private static func retryAfter(_ value: String, now: Date) -> Double? {
    let text = value.trimmingCharacters(in: .whitespaces)
    if !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
      let seconds = Double(text), seconds.isFinite
    {
      return min(seconds, 9_007_199_254_740)
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    return formatter.date(from: text)?.timeIntervalSince(now)
  }
}
