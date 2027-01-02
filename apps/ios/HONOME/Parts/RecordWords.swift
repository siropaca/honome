import Foundation
import HONOMEDesign
import HONOMEDomain
import HONOMEStore

/// Builds the date, time and place words shared by the record surfaces.
nonisolated enum RecordWords {
  enum WhenStyle { case review, compact }

  enum PlaceKind: String, Decodable, Sendable {
    case home, area, shop, locating, none

    var isMuted: Bool { self == .locating || self == .none }
  }

  struct Place: Sendable {
    let name: String
    let kind: PlaceKind
  }

  static let separator = " · "

  /// Uses the same counted notice on both the live review and its fixed examples.
  static func writeAddedNotice(count: Int, timed: Bool = true) -> AppNotice {
    AppNotice(
      message: .writeAdded, text: self.count(count, .writeAdded), timed: timed, ground: .photo)
  }

  /// Places a new meal's location and its sync status beneath the save confirmation.
  /// A meal is new when it holds nothing but the dishes just saved.
  static func keptDetail(
    place: String, count: Int, saved: Int = 1, placeChanged: Bool, status: String?
  ) -> String {
    let name = placeChanged || count == saved ? place : ""
    let total = placeChanged && count > 1 ? self.count(count, .mealDishes) : ""
    return line([name, total, status ?? ""])
  }

  /// Says that it was saved, and how many meals it made when the chosen photos made several. Those
  /// have no one place to go under it.
  static func kept(meals: Int = 1) -> String {
    meals > 1 ? count(meals, .stripKeptMeals) : String(localized: .stripKept)
  }

  /// Keeps a count and its localized counter together in a line of copy.
  static func count(_ number: Int, _ counter: LocalizedStringResource) -> String {
    JapaneseCounter.join(number, counter: String(localized: counter))
  }

  /// Joins visible pieces on a single line.
  static func line(_ pieces: [String?], separator: String = RecordWords.separator) -> String {
    pieces.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: separator)
  }

  /// Starts a nonempty trailing group with the same separator as the rest of the line.
  static func lineSuffix(_ pieces: [String?]) -> String {
    let suffix = line(pieces)
    return suffix.isEmpty ? "" : separator + suffix
  }

  /// Joins a day and clock with the separator used by the surface.
  static func when(day: String?, clock: String?, style: WhenStyle) -> String {
    line([day, clock], separator: style == .review ? separator : " ")
  }

  /// Formats a stored local capture clock.
  static func time(_ clock: RecordDayClock?) -> String {
    guard let clock else { return "" }
    return clockTime(hour: clock.hour, minute: clock.minute)
  }

  /// Gives a date its relative label or its calendar date with a weekday.
  static func dayTitle(_ day: DayKey, today: DayKey?) -> String {
    switch dayHeading(day, today: today) {
    case .date: dayNote(day, today: today)
    case let relative: dayWords(relative)
    }
  }

  /// Formats the title used by a review and a restored meal memo.
  static func reviewWhen(_ clock: RecordDayClock?, today: DayKey?) -> String {
    when(day: clock.map { dayTitle($0.day, today: today) }, clock: time(clock), style: .review)
  }

  /// Uses the same local day boundary as the live day list.
  static func today(now: Date = .now) -> DayKey? {
    dayOf(
      atMs: Int64((now.timeIntervalSince1970 * 1000).rounded()),
      offsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60)
  }

  /// Formats the earliest capture in the band without deriving meal membership.
  static func timeDetail(_ meal: RecordMealView, in snapshot: RecordSnapshot) -> String? {
    guard let clock = meal.items.last?.clock else { return nil }
    return bandWhen(clock: time(clock), day: clock.day, today: snapshot.today)
  }

  /// Adds the band title, date and sync status in their display order.
  static func stripCaption(current: Bool, when: String? = nil, status: String? = nil) -> String {
    line([String(localized: current ? .mealNow : .mealEarlier), when, status])
  }

  /// Omits today's label in the band and keeps older dates compact.
  static func bandWhen(clock: String?, day: DayKey?, today: DayKey?) -> String {
    bandWhen(day.map { dayHeading($0, today: today) }, clock: clock)
  }

  /// Renders a relative or calendar label in the band, including in its sample scenes.
  static func bandWhen(_ day: DayLabel?, clock: String?) -> String {
    when(day: day == .today ? nil : day.map(dayWords), clock: clock, style: .compact)
  }

  /// Formats the recovery notice with the local capture clock.
  static func takenAt(_ capture: CaptureContext, now: Date = .now) -> String? {
    guard
      let clock = recordDayClock(
        atMs: capture.atMs, offsetMinutes: capture.offsetMinutes, wallTime: capture.wallTime)
    else { return nil }
    let referenceDay =
      if let offset = capture.offsetMinutes {
        dayOf(atMs: Int64((now.timeIntervalSince1970 * 1000).rounded()), offsetMinutes: offset)
      } else {
        today(now: now)
      }
    return takenAt(dayHeading(clock.day, today: referenceDay), clock: time(clock))
  }

  /// Adds the recovery notice to the same compact date and time used by the live preview.
  static func takenAt(_ day: DayLabel, clock: String) -> String {
    line([dayWords(day), clock, String(localized: .previewTakenAt)], separator: " ")
  }

  /// Turns a day classification into the app's localized words.
  static func dayWords(_ day: DayLabel) -> String {
    switch day {
    case .today: String(localized: .mealToday)
    case .yesterday: String(localized: .mealYesterday)
    case .date(let date): date
    }
  }

  /// Names the meal of a day that a dish is added to.
  static func addTo(_ day: String) -> String { day + String(localized: .writeAddTo) }

  /// Formats a fixture date whose year is unspecified.
  static func sampleDay(month: Int, day: Int) -> DayLabel {
    .date("\(month)" + String(localized: .mealMonth) + "\(day)" + String(localized: .mealDay))
  }

  /// Reads the sortable calendar key used by the sample scenes.
  static func dayKey(_ id: String) -> DayKey? {
    let parts = id.split(separator: "-")
    guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
      let day = Int(parts[2])
    else { return nil }
    return DayKey(y: year, m: month, d: day)
  }

  /// Formats the place retained in the day list.
  static func place(_ value: RecordDaysPlace) -> Place {
    switch value {
    case .locating: .init(name: String(localized: .placeLocating), kind: .locating)
    case .unknown, .noPlace: .init(name: String(localized: .placeNone), kind: .none)
    case .home: .init(name: String(localized: .placeHome), kind: .home)
    case .region(let name): .init(name: name, kind: .area)
    case .shop(let name): .init(name: name, kind: .shop)
    }
  }

  /// Formats a meal's place with its display kind.
  static func place(_ value: RecordMealPlace) -> Place {
    switch value {
    case .locating: place(RecordDaysPlace.locating)
    case .unknown: place(RecordDaysPlace.unknown)
    case .decided(let decision, let shop):
      switch decision.kind {
      case .home: place(.home)
      case .none: place(.noPlace)
      case .shop: place(shop.map { .shop($0.name) } ?? .noPlace)
      case .region: place(decision.region.map { .region($0.label) } ?? .noPlace)
      }
    }
  }

  /// Formats a preview selection using the shop name read by its caller.
  static func previewPlace(_ selection: RecordPlace?, locating: Bool, shopName: String?) -> Place {
    switch selection {
    case .shop: place(shopName.map(RecordDaysPlace.shop) ?? .noPlace)
    case .newShop(_, let name): place(.shop(name))
    case .home: place(.home)
    case .region(let region): place(.region(region.label))
    case nil, .some(.noPlace): place(locating ? RecordDaysPlace.locating : .noPlace)
    }
  }

  /// Keeps the previous-meal label in a question when there is no place.
  static func questionPlace(name: String, kind: PlaceKind) -> String {
    kind == .none ? String(localized: .mealEarlier) : name
  }
}
