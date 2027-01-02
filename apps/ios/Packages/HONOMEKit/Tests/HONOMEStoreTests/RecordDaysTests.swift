import Foundation
import GRDB
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordDaysTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func daysAndReviewUseTheFirstLiveCapture() async throws {
    let storage = try openStorage()
    let first = try cap(fixtureTime)
    let second = try cap(fixtureTime + 60_000)
    let saved = try await take(storage, first)
    _ = try await take(storage, second)
    let request = req(second.atMs)
    let days = try await storage.daysSnapshot(request)
    let meal = try #require(days.days.first?.meals.first)
    #expect(meal.id == saved.mealID)
    #expect(meal.items.map(\.id) == [first.itemID, second.itemID])
    #expect(meal.clock == recordDayClock(atMs: first.atMs, offsetMinutes: first.offsetMinutes))
    let review = try await storage.mealSnapshot(id: saved.mealID)
    #expect(review?.items.map(\.id) == [first.itemID, second.itemID])
    _ = try await storage.removeItem(first.itemID, request: request)
    #expect(
      try await storage.daysSnapshot(request).days.first?.meals.first?.clock
        == recordDayClock(atMs: second.atMs, offsetMinutes: second.offsetMinutes))
  }

  @Test func futureCaptureUsesTheSameCurrentMealAsTheBand() async throws {
    let storage = try openStorage()
    let first = try cap(fixtureTime)
    _ = try await take(storage, first)
    _ = try await take(storage, cap(fixtureTime + 5 * 3_600_000))
    let request = req(fixtureTime + 60_000)
    let band = try await storage.recordSnapshot(request)
    let days = try await storage.daysSnapshot(request)
    let shown = days.days.flatMap(\.meals).first(where: \.isCurrent)?.id
    #expect(shown == (band.band == .current ? band.meal?.id : nil))
  }

  @Test func wallTimeWithoutOffsetReachesDaysReviewBandAndCamera() async throws {
    let storage = try openStorage()
    let at = Int64(1_798_830_000_000)
    let wall = "2027-01-02T04:00:00"
    let capture = CaptureContext(
      itemID: try rid(at), photoID: try rid(at), atMs: at, offsetMinutes: nil, timeZone: nil,
      position: nil, appVersion: "1", build: 478, installID: install,
      clockSource: .exif, wallTime: wall)
    let first = try await take(storage, capture)
    let next = try cap(at + 60_000)
    let request = req(next.atMs)
    let days = try await storage.daysSnapshot(request)
    let section = try #require(days.days.first)
    let clock = try #require(section.meals.first?.clock)
    #expect(section.day == DayKey(y: 2027, m: 1, d: 1))
    #expect(clock.hour == 4 && clock.minute == 0)
    #expect(try await storage.mealSnapshot(id: first.mealID)?.clock == clock)
    #expect(try await storage.recordSnapshot(request).band == .current)
    #expect(try await take(storage, next).mealID == first.mealID)
  }

  @Test func initialPartialListStillRestoresAndTombstonesAreNotEmpty() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    #expect(try await storage.syncStatus().daysAvailability == .loading)
    let epoch = UUID().uuidString.lowercased()
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
    #expect(try await storage.syncStatus().daysAvailability == .records)
    _ = try await storage.removeItem(capture.itemID, request: req(fixtureTime))
    #expect(try await storage.syncStatus().daysAvailability == .removed)
  }
}

extension RecordDaysTests {
  @Test func historicalDishCanBeEditedFromReview() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let first = try await take(storage, capture)
    _ = try await take(storage, cap(fixtureTime + 4 * 3_600_000))
    let start = try await storage.itemEditContext(capture.itemID)
    var draft = RecordEditDraftPayload(start: start)
    draft.name = "fixture dish"
    _ = try await storage.completeItemEdit(
      draft, expectedRevision: 0, unnamedLabel: "fixture", atMs: fixtureTime + 1, offsetMinutes: 540
    )
    let round = try await storage.beginUnderPhotoFeeling(
      itemID: capture.itemID, surface: .reviewPhoto)
    try await storage.saveUnderPhotoFeelingAnswer(
      .like, in: round, atMs: fixtureTime + 2, offsetMinutes: 540)
    await storage.finishUnderPhotoFeeling(round)
    let review = try await storage.mealSnapshot(id: first.mealID)
    #expect(review?.items.first?.name == "fixture dish")
    #expect(review?.appearances.first?.feeling == .like)
    let surface = try await storage.read { db, owner in
      try String.fetchOne(
        db,
        sql: """
          SELECT json_extract(CAST(body AS TEXT), '$.feeling.surface')
          FROM outbox WHERE account_id = ? AND kind = 'edit' AND json_type(CAST(body AS TEXT), '$.feeling') IS NOT NULL
          """, arguments: [owner])
    }
    #expect(surface == "reviewPhoto")
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_DAYS_BENCHMARK"] == "1"))
  func measureFiveThousandMeals() async throws {
    let storage = try openStorage()
    let shop = try rid()
    let measuredMeal = "00000000-0000-7000-8000-000000000001"
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          CREATE TEMP TABLE benchmark_rows AS
          WITH RECURSIVE n(value) AS (VALUES(0) UNION ALL SELECT value+1 FROM n WHERE value<19999)
          SELECT printf('00000000-0000-7000-8000-%012x', value/4+1) AS meal,
            printf('10000000-0000-7000-8000-%012x', value+1) AS item,
            printf('20000000-0000-7000-8000-%012x', value+1) AS photo,
            ? + (value/12)*86400000 + value%12*60000 AS at FROM n;
          """, arguments: [fixtureTime])
      try db.execute(
        sql: """
          INSERT INTO meals SELECT DISTINCT ?, meal FROM benchmark_rows;
          INSERT INTO items SELECT ?, item, item, at, 540, NULL, 'device', NULL,
            at, 'camera', 'ios', '1', 1, 'fixture' FROM benchmark_rows;
          INSERT INTO photos SELECT ?, photo, at, 540, NULL, 'device', NULL,
            printf('%064d',0), 1, 'image/jpeg', 8, 6, 1 FROM benchmark_rows;
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis,
              rule, day_key, shown_decision_id, choice, decided_at)
          SELECT ?, item, item, meal, item, 'new', 'automatic', 1,
            NULL, NULL, 'automatic', at FROM benchmark_rows;
          INSERT INTO item_photos SELECT ?, item, photo, 0, item FROM benchmark_rows;
          """, arguments: [owner, owner, owner, owner, owner])
      try db.execute(
        sql: """
          INSERT INTO shops(account_id, shop_id, name, created_at, created_op)
          VALUES (?, ?, 'fixture shop', ?, ?)
          """,
        arguments: [owner, shop.uuidString.lowercased(), fixtureTime, shop.uuidString.lowercased()])
      try db.execute(
        sql: """
          INSERT INTO place_decisions
            (account_id, decision_id, meal_id, kind, origin, surface, selected_at, depth, shop_id)
          SELECT ?, meal, meal, 'shop', 'user', 'sheet', min(at), 1, ?
          FROM benchmark_rows GROUP BY meal
          """, arguments: [owner, shop.uuidString.lowercased()])
      try db.execute(sql: "DROP TABLE benchmark_rows")
    }
    let clock = ContinuousClock()
    let mealID = try #require(UUID(uuidString: measuredMeal))
    var all: [Double] = []
    var one: [Double] = []
    var refreshed: [Double] = []
    for _ in 0..<10 {
      let start = clock.now
      let snapshot = try await storage.daysSnapshot(req(fixtureTime + 200_000_000_000))
      all.append(milliseconds(start.duration(to: clock.now)))
      #expect(snapshot.days.flatMap(\.meals).count == 5_000)
      #expect(snapshot.days.flatMap(\.meals).flatMap(\.items).count == 20_000)
      try await storage.write { db, owner in
        try db.execute(
          sql:
            "UPDATE items SET at = at + 1 WHERE account_id = ? AND item_id = (SELECT min(item_id) FROM items WHERE account_id = ?)",
          arguments: [owner, owner])
      }
      let changed = clock.now
      let review = try await storage.mealSnapshot(id: mealID)
      one.append(milliseconds(changed.duration(to: clock.now)))
      #expect(review?.items.count == 4)
      let reload = clock.now
      let refreshedDays = try await storage.daysSnapshot(req(fixtureTime + 200_000_000_000))
      refreshed.append(milliseconds(reload.duration(to: clock.now)))
      #expect(refreshedDays.days.flatMap(\.meals).count == 5_000)
    }
    print(
      "DAYS_BENCHMARK full_ms=\(all) changed_meal_ms=\(one) reload_after_change_ms=\(refreshed)")
  }

  private func milliseconds(_ value: Duration) -> Double {
    let parts = value.components
    return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
  }
}
