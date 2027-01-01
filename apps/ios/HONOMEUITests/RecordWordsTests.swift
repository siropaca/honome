import Foundation
import HONOMEDomain
import HONOMEStore
import XCTest

final class RecordWordsTests: XCTestCase {
  /// A restored memo uses the same heading as a review of a late-night meal.
  func testRestoredMemoUsesTheRecordedDayAndClock() throws {
    let capture = try captureAt(2027, 1, 2, 19, 30, offset: 540)
    let clock = recordDayClock(atMs: capture.atMs, offsetMinutes: capture.offsetMinutes)
    let today = DayKey(y: 2027, m: 1, d: 3)
    let day = try XCTUnwrap(clock?.day)
    let time = RecordWords.time(clock)
    let review = RecordWords.when(
      day: RecordWords.dayTitle(day, today: today), clock: time, style: .review)
    XCTAssertEqual(review, String(localized: .mealYesterday) + " · 4:30")
    XCTAssertEqual(RecordWords.reviewWhen(clock, today: today), review)
    XCTAssertEqual(
      RecordWords.when(day: RecordWords.dayTitle(day, today: today), clock: time, style: .compact),
      String(localized: .mealYesterday) + " 4:30")
    XCTAssertEqual(RecordWords.reviewWhen(nil, today: today), "")
  }

  /// Uses the recorded offset for both sides of the preview's 5:00 boundary.
  func testPreviewCaptureTimeFollowsTheRecordDayAndRequiresAnOffset() throws {
    let before = try captureAt(2027, 1, 2, 19, 59, offset: 540)
    let after = try captureAt(2027, 1, 2, 20, 0, offset: 540)
    let unknown = try captureAt(2027, 1, 2, 19, 59, offset: nil)
    let now = Date(timeIntervalSince1970: Double(after.atMs) / 1000)
    let suffix = " " + String(localized: .previewTakenAt)
    XCTAssertEqual(
      RecordWords.takenAt(before, now: now), String(localized: .mealYesterday) + " 4:59" + suffix)
    XCTAssertEqual(
      RecordWords.takenAt(after, now: now), String(localized: .mealToday) + " 5:00" + suffix)
    XCTAssertNil(RecordWords.takenAt(unknown, now: now))
  }

  /// Review keeps the weekday and band keeps the shorter date across a year boundary.
  func testPreviousYearIsVisibleInBothDateFormats() {
    let day = DayKey(y: 2026, m: 12, d: 28)
    let today = DayKey(y: 2027, m: 1, d: 2)
    XCTAssertEqual(RecordWords.dayTitle(day, today: today), "2026年12月28日 月曜日")
    XCTAssertEqual(
      RecordWords.bandWhen(clock: "19:30", day: day, today: today), "2026年12月28日 19:30")
    XCTAssertEqual(RecordWords.bandWhen(clock: "19:30", day: today, today: today), "19:30")
  }

  /// Pending and absent places have distinct words and the same muted treatment.
  func testLocatingAndMissingPlacesStayDistinct() {
    let list = RecordWords.place(RecordDaysPlace.locating)
    let review = RecordWords.place(RecordMealPlace.locating)
    let missing = RecordWords.place(RecordDaysPlace.noPlace)
    XCTAssertEqual(list.name, String(localized: .placeLocating))
    XCTAssertEqual(review.name, list.name)
    XCTAssertEqual(missing.name, String(localized: .placeNone))
    XCTAssertTrue(review.kind.isMuted)
    XCTAssertTrue(missing.kind.isMuted)
    XCTAssertEqual(RecordWords.questionPlace(name: list.name, kind: list.kind), list.name)
  }

  /// Keeps count suffixes attached in syncing, arranging and removing copy.
  func testCountsKeepTheirLocalizedCounterAttached() {
    for suffix in [
      LocalizedStringResource.syncWaitingTitle, .syncMonths, .arrangeDidMove,
      .arrangeAskSplit, .mealRemoveMealYes,
    ] {
      XCTAssertEqual(RecordWords.count(12, suffix), "12\u{2060}" + String(localized: suffix))
    }
  }

  /// Builds a capture from a fixed UTC instant and an independent recorded offset.
  private func captureAt(
    _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, offset: Int?
  ) throws -> CaptureContext {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let instant = try XCTUnwrap(
      calendar.date(from: .init(year: year, month: month, day: day, hour: hour, minute: minute)))
    return CaptureContext(
      itemID: UUID(), photoID: UUID(), atMs: Int64(instant.timeIntervalSince1970 * 1000),
      offsetMinutes: offset, timeZone: nil, position: nil, appVersion: nil, build: nil,
      installID: nil)
  }
}
