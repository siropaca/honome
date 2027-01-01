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
  guard let offsetMinutes, (-840...840).contains(offsetMinutes) else { return nil }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  let shifted = Date(
    timeIntervalSince1970: Double(atMs) / 1000 + Double(offsetMinutes - dayStartHour * 60) * 60)
  let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
  guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
  return DayKey(y: year, m: month, d: day)
}

/// Capture clock values used by the day list and meal review.
public struct RecordDayClock: Equatable, Codable, Sendable {
  public let day: DayKey
  public let hour: Int
  public let minute: Int
  public let minuteOfDay: Int
  public let msWithinMinute: Int
}

/// Reads a capture day and its local clock from the recorded offset.
public func recordDayClock(atMs: Int64, offsetMinutes: Int?) -> RecordDayClock? {
  guard let offsetMinutes, let day = dayOf(atMs: atMs, offsetMinutes: offsetMinutes) else {
    return nil
  }
  let duration: Int64 = 86_400_000
  let withinDay =
    ((atMs % duration + Int64(offsetMinutes) * 60_000) % duration + duration) % duration
  let hour = Int(withinDay / 3_600_000)
  let minute = Int((withinDay / 60_000) % 60)
  return .init(
    day: day, hour: hour, minute: minute, minuteOfDay: minuteOfDay(hour: hour, minute: minute),
    msWithinMinute: Int(withinDay % 60_000))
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
