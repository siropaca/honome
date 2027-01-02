import Foundation
import GRDB
import Testing

@testable import HONOMEStore

struct RecordDaysWritePerformanceTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private func ms(_ value: Duration) -> Double {
    let parts = value.components
    return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
  }

  func seed(_ storage: RecordStorage, meals: Int) async throws {
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          CREATE TEMP TABLE b AS WITH RECURSIVE n(v) AS (VALUES(0) UNION ALL SELECT v+1 FROM n WHERE v<\(meals * 4 - 1))
          SELECT printf('00000000-0000-7000-8000-%012x', v/4+1) AS meal, printf('10000000-0000-7000-8000-%012x', v+1) AS item,
            printf('20000000-0000-7000-8000-%012x', v+1) AS photo, ? - 86400000 - (v/12)*86400000 + v%12*60000 AS at FROM n
          """, arguments: [fixtureTime])
      try db.execute(
        sql: """
          INSERT INTO meals SELECT DISTINCT ?, meal FROM b;
          INSERT INTO items SELECT ?, item, item, at, 540, NULL, 'device', NULL, at, 'camera', 'ios', '1', 1, 'fixture' FROM b;
          INSERT INTO photos SELECT ?, photo, at, 540, NULL, 'device', NULL, printf('%064d',0), 1, 'image/jpeg', 8, 6, 1 FROM b;
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis,
              rule, day_key, shown_decision_id, choice, decided_at)
          SELECT ?, item, item, meal, item, 'new', 'automatic', 1, NULL, NULL, 'automatic', at FROM b;
          INSERT INTO item_photos SELECT ?, item, photo, 0, item FROM b;
          INSERT INTO local_photos (account_id, photo_id, needs_upload, last_use, state) SELECT ?, photo, 0, 0, 'awaiting' FROM b;
          """, arguments: [owner, owner, owner, owner, owner, owner])
      try db.execute(sql: "DROP TABLE b")
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_DAYS_WRITE_BENCHMARK"] == "1"))
  func observationWriteCost() async throws {
    for observers in [0, 1, 2] {
      let storage = try openStorage()
      try await seed(storage, meals: 5000)
      var tasks: [Task<Void, Never>] = []
      for _ in 0..<observers {
        let obs = try await storage.observeDays(now: { recordDate(fixtureTime + 10_000) })
        tasks.append(Task { do { for try await _ in obs {} } catch {} })
      }
      try await Task.sleep(for: .seconds(2))
      var saves: [Double] = []
      for i in 0..<5 {
        let c = try cap(fixtureTime + Int64(i) * 1000)
        _ = try await storage.protect(jpeg(), capture: c, intent: .init())
        let v = try await storage.recordSnapshot(
          req(c.atMs, preview: .init(capture: c, newMealID: rid(c.atMs)))
        ).preview!
        let t = ContinuousClock.now
        _ = try await storage.save(capture: c, shown: v, atMs: c.atMs)
        saves.append(ms(t.duration(to: .now)))
      }
      print("PROBE observers=\(observers) save_ms=\(saves.map { Int($0) })")
      for t in tasks { t.cancel() }
    }
  }

}
