import Foundation

/// The day rules (docs/design/direction.md "日付", docs/ux/recording.md): a day starts at 5:00, so
/// what is eaten between 0:00 and 5:00 belongs to the day before. The source of truth is
/// packages/domain/src/dates.ts; both run the shared cases in packages/domain/cases.

/// The hour at which a new day starts.
public let dayStartHour = 5

/// Minutes from the start of the day (5:00): a day's 0:00 to 4:59 come after its 23:59. Times
/// within a day are compared this way.
/// - Parameters:
///   - hour: The hour, 0 to 23.
///   - minute: The minute, 0 to 59.
/// - Returns: Minutes from 5:00, 0 to 1439.
public func minuteOfDay(hour: Int, minute: Int) -> Int {
  ((hour - dayStartHour + 24) % 24) * 60 + minute
}

/// A local Gregorian day with a one-based month.
public struct DayKey: Equatable, Codable, Sendable {
  public let y: Int
  public let m: Int
  public let d: Int
}

/// Resolves the capture day with the recorded offset and the 5:00 boundary.
public func dayOf(atMs: Int64, offsetMinutes: Int?) -> DayKey? {
  guard let offsetMinutes, (-840...840).contains(offsetMinutes) else { return nil }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  let shifted = Date(timeIntervalSince1970: Double(atMs) / 1000 + Double(offsetMinutes - 300) * 60)
  let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
  guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
  return DayKey(y: year, m: month, d: day)
}
