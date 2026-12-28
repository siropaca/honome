import Foundation
import GRDB
import HONOMEDomain
import Synchronization
import Testing

@testable import HONOMEStore

struct RecordDaysObservationTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(.timeLimit(.minutes(1))) func commitWhileTheFirstSnapshotIsReadingIsNotLost() async throws {
    let database = try openDatabase()
    #expect(database.queue is DatabasePool)
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let capture = try cap()
    _ = try await take(storage, capture)
    let (started, start) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let completion = DispatchSemaphore(value: 0)
    let fetchCount = Mutex(0)
    let waitExpired = Mutex(false)
    defer { completion.signal() }
    let observation = try await storage.observeDays(
      now: {
        let first = fetchCount.withLock { count in
          count += 1
          return count == 1
        }
        if first {
          start.yield(())
          let result = completion.wait(timeout: .now() + .seconds(3))
          if result == .timedOut { waitExpired.withLock { $0 = true } }
        }
        return recordDate(fixtureTime + 1_000)
      }, timeZone: { .gmt })
    for await _ in started { break }
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE items SET at = ? WHERE account_id = ?",
        arguments: [fixtureTime + 23, owner])
    }
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE items SET at = ? WHERE account_id = ?",
        arguments: [fixtureTime + 42, owner])
    }
    completion.signal()
    var observations = observation.makeAsyncIterator()
    let first = try #require(try await observations.next())
    let firstTime = first.days.first?.meals.first?.items.first?.atMs
    if firstTime != fixtureTime + 42 {
      let latest = try #require(try await observations.next())
      #expect(latest.days.first?.meals.first?.items.first?.atMs == fixtureTime + 42)
    }
    #expect(!waitExpired.withLock { $0 })
  }

  @Test(.timeLimit(.minutes(1))) func displayChangesAreSeparateFromStructure() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let structuralReads = Mutex(0)
    let days = try await storage.observeDays(
      now: {
        structuralReads.withLock { $0 += 1 }
        return recordDate(fixtureTime + 10_000)
      }, timeZone: { .gmt })
    let appearances = try await storage.observeDayItemAppearances(itemIDs: [capture.itemID])
    var structure = days.makeAsyncIterator()
    var items = appearances.makeAsyncIterator()
    let initialDays = try #require(try await structure.next())
    let initial = try #require(try await items.next()?.first)

    try await storage.write { db, owner in
      try db.execute(
        sql:
          "UPDATE local_photos SET publication_version = publication_version + 1 WHERE account_id = ?",
        arguments: [owner])
    }
    let photo = try #require(try await items.next()?.first)
    #expect(photo.photo != initial.photo)
    #expect(photo.feeling == initial.feeling)

    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    try await storage.saveUnderPhotoFeeling(
      .like, in: round, atMs: fixtureTime + 4, offsetMinutes: 540)
    await storage.finishUnderPhotoFeeling(round)
    let feeling = try #require(try await items.next()?.first)
    #expect(feeling.photo == photo.photo)
    #expect(feeling.feeling == .like)
    #expect(structuralReads.withLock { $0 } == 1)

    try await storage.write { db, owner in
      try db.execute(sql: "UPDATE items SET at = at + 1 WHERE account_id = ?", arguments: [owner])
    }
    let newDays = try #require(try await structure.next())
    #expect(newDays != initialDays)
  }

  @Test func listUsesThePlaceWinnerAndRejectsAnInvalidParent() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let home = try rid().recordKey
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO place_decisions
            (account_id, decision_id, meal_id, kind, origin, surface, selected_at, previous_id, depth, seq)
          VALUES (?, ?, ?, 'home', 'user', 'sheet', ?, NULL, 1, 1),
            (?, ?, ?, 'none', 'auto', 'camera', ?, NULL, 0, 2),
            (?, ?, ?, 'none', 'user', 'sheet', ?, ?, 5, 3)
          """,
        arguments: [
          owner, home, saved.mealID.recordKey, fixtureTime,
          owner, try rid().recordKey, saved.mealID.recordKey, fixtureTime + 1,
          owner, try rid().recordKey, saved.mealID.recordKey, fixtureTime + 2, home,
        ])
    }
    #expect(
      try await storage.daysSnapshot(req(fixtureTime)).days.first?.meals.first?.place == .home)
  }
}
