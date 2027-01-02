import Foundation

/// The day rules (docs/design/direction.md "日付", docs/ux/recording.md): a day starts at 5:00, so
/// what is eaten between 0:00 and 5:00 belongs to the day before. The source of truth is
/// packages/domain/src/dates.ts; both run the shared cases in packages/domain/cases.

/// The hour at which a new day starts.
public let dayStartHour = 5

package let recordOffsetMinuteRange = -840...840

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
public struct DayKey: Hashable, Codable, Sendable {
  public let y: Int
  public let m: Int
  public let d: Int

  /// Creates a Gregorian calendar day from its year, month and day.
  public init(y: Int, m: Int, d: Int) {
    self.y = y
    self.m = m
    self.d = d
  }
}

/// A date label whose relative words are supplied by the caller.
public enum DayLabel: Equatable, Sendable {
  case today, yesterday
  case date(String)
}

/// Counts calendar days from the first day to the second, independent of daylight saving time.
public func daysBetween(_ first: DayKey, _ second: DayKey) -> Int {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  guard
    let start = calendar.date(from: DateComponents(year: first.y, month: first.m, day: first.d)),
    let end = calendar.date(from: DateComponents(year: second.y, month: second.m, day: second.d))
  else { return 0 }
  return calendar.dateComponents([.day], from: start, to: end).day ?? 0
}

/// Chooses a relative day or a full date, including the year when it differs or is unknown.
public func dayHeading(_ day: DayKey, today: DayKey?) -> DayLabel {
  if let today {
    switch daysBetween(day, today) {
    case 0: return .today
    case 1: return .yesterday
    default: break
    }
  }
  let year = day.y == today?.y ? "" : "\(day.y)年"  // check-literals: allow date format
  let date = "\(day.m)月\(day.d)日"  // check-literals: allow date format
  return .date(year + date)
}

/// Uses an unpadded month and day for compact notes in the same year.
public func shortDay(_ day: DayKey, today: DayKey) -> DayLabel {
  let heading = dayHeading(day, today: today)
  if case .date = heading, day.y == today.y {
    return .date("\(day.m)/\(day.d)")
  }
  return heading
}

/// Formats a 24-hour clock time, padding only the minutes.
public func clockTime(hour: Int, minute: Int) -> String {
  "\(hour):" + String(format: "%02d", minute)
}

/// A date with its weekday, always with a half-width space between them: 11月28日 土曜日.
/// The OS's localized template joins the two in Japanese, so the form is written out.
/// - Parameters:
///   - day: The day.
///   - today: Today's day. The year is added when it differs.
/// - Returns: The date and the weekday.
public func dayNote(_ day: DayKey, today: DayKey?) -> String {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  let parts = DateComponents(year: day.y, month: day.m, day: day.d)
  guard let date = calendar.date(from: parts) else { return "" }
  let format = DateFormatter()
  format.calendar = calendar
  format.timeZone = .gmt
  format.locale = Locale(identifier: "ja_JP")
  let year = day.y == today?.y ? "" : "y年"  // check-literals: allow date format
  format.dateFormat = year + "M月d日 EEEE"  // check-literals: allow date format
  return format.string(from: date)
}

/// Resolves the capture day with the recorded offset and the 5:00 boundary.
public func dayOf(atMs: Int64, offsetMinutes: Int?) -> DayKey? {
  recordDayClock(atMs: atMs, offsetMinutes: offsetMinutes)?.day
}

/// Capture clock values used by the day list and meal review.
public struct RecordDayClock: Equatable, Codable, Sendable {
  public let day: DayKey
  public let hour: Int
  public let minute: Int
  public let minuteOfDay: Int
  public let msWithinMinute: Int
}

/// Expresses a local clock on a UTC scale so wall times can be compared without a time zone.
func recordLocalTimeMs(atMs: Int64?, offsetMinutes: Int?, wallTime: String?) -> Int64? {
  if let wallTime,
    let parts = wallTime.wholeMatch(
      of: /([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]{3}))?/),
    !wallTime.hasPrefix("0000-")
  {
    let iso = String(parts.1) + "Z"
    let style = Date.ISO8601FormatStyle()
    if let date = try? style.parse(iso), style.format(date) == iso {
      let milliseconds = parts.2.flatMap { Int64($0) } ?? 0
      return Int64((date.timeIntervalSince1970 * 1_000).rounded()) + milliseconds
    }
  }
  guard let atMs, let offsetMinutes, recordOffsetMinuteRange.contains(offsetMinutes) else {
    return nil
  }
  let (localMs, overflow) = atMs.addingReportingOverflow(Int64(offsetMinutes) * 60_000)
  return overflow ? nil : localMs
}

/// Reads the local capture clock, using the recorded instant and offset when wall time is absent.
public func recordDayClock(atMs: Int64?, offsetMinutes: Int?, wallTime: String? = nil)
  -> RecordDayClock?
{
  guard
    let localMs = recordLocalTimeMs(atMs: atMs, offsetMinutes: offsetMinutes, wallTime: wallTime)
  else { return nil }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  let shifted = Date(timeIntervalSince1970: Double(localMs) / 1_000 - Double(dayStartHour) * 3_600)
  let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
  guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
  let duration: Int64 = 86_400_000
  let withinDay = (localMs % duration + duration) % duration
  let hour = Int(withinDay / 3_600_000)
  let minute = Int((withinDay / 60_000) % 60)
  return .init(
    day: .init(y: year, m: month, d: day),
    hour: hour, minute: minute, minuteOfDay: minuteOfDay(hour: hour, minute: minute),
    msWithinMinute: Int(withinDay % 60_000))
}

/// Returns the next recording-day boundary at the given fixed offset.
package func recordDayEnd(atMs: Int64, offsetMinutes: Int?) -> Int64? {
  guard let clock = recordDayClock(atMs: atMs, offsetMinutes: offsetMinutes) else { return nil }
  let elapsed = Int64(clock.minuteOfDay * 60_000 + clock.msWithinMinute)
  let (end, overflow) = atMs.addingReportingOverflow(86_400_000 - elapsed)
  return overflow ? nil : end
}

public struct RecordDayMealOrder: Sendable {
  public let id: String
  public let atMs: Int64
  public let clock: RecordDayClock?
  public let isCurrent: Bool

  public init(id: String, atMs: Int64, clock: RecordDayClock?, isCurrent: Bool) {
    self.id = id
    self.atMs = atMs
    self.clock = clock
    self.isCurrent = isCurrent
  }
}

/// Orders meals within a day, using the first live capture for each meal.
public func recordDayMealPrecedes(_ a: RecordDayMealOrder, _ b: RecordDayMealOrder) -> Bool {
  if a.isCurrent != b.isCurrent { return a.isCurrent }
  return (a.clock?.minuteOfDay ?? -1, a.clock?.msWithinMinute ?? -1, a.atMs, a.id)
    > (b.clock?.minuteOfDay ?? -1, b.clock?.msWithinMinute ?? -1, b.atMs, b.id)
}
