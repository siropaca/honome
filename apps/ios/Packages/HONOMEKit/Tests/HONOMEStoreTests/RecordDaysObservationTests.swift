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
    try await withTaskCancellationHandler {
      defer { completion.signal() }
      let observation = try await storage.observeDays(
        now: {
          let first = fetchCount.withLock { count in
            count += 1
            return count == 1
          }
          if first {
            start.yield(())
            completion.wait()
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
    } onCancel: {
      completion.signal()
    }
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
    try await storage.saveUnderPhotoFeelingAnswer(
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

  /// A dish in an earlier meal keeps its name on the list after a newer meal is recorded.
  @Test(.timeLimit(.minutes(1))) func writtenNamesDoNotDependOnTheLatestMeal() async throws {
    let storage = try openStorage()
    let item = try await storage.beginWriteDraftLocation(openedAt: fixtureTime, expectedRevision: 0)
    let revision = try await storage.updateWriteDraft(
      RecordWriteDraftPayload(
        openedAt: fixtureTime, offsetMinutes: 540, entry: .plus(currentMeal: nil),
        items: [.init(name: "Soup")], selectedPlace: .home, mealChoice: .new,
        measurementItemID: item),
      expectedRevision: 0, updatedAt: fixtureTime)
    let written = try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: fixtureTime + 1)
    let later = try cap(fixtureTime + 5 * 3_600_000)
    _ = try await take(storage, later)
    let latest = try await storage.recordSnapshot(req(later.atMs)).meal
    #expect(latest?.id != written.mealID)

    var items = try await storage.observeDayItemAppearances(
      itemIDs: [written.itemID, later.itemID]
    ).makeAsyncIterator()
    let initial = try #require(try await items.next())
    #expect(initial.map(\.itemID) == [written.itemID, later.itemID])
    #expect(initial.map(\.name) == ["Soup", nil])
    #expect(initial.first?.photo == nil)

    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO item_edits (account_id, item_id, op, field, value, changed_at)
          VALUES (?, ?, ?, 'name', 'Hot soup', ?)
          """,
        arguments: [
          owner, written.itemID.recordKey, try rid(later.atMs + 1).recordKey, later.atMs + 1,
        ])
    }
    let renamed = try #require(try await items.next())
    #expect(renamed.map(\.name) == ["Hot soup", nil])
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
