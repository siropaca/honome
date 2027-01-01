import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

@Suite(.serialized)
struct RecordArrangementSyncTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let now = fixtureTime + 10_000
  let epoch = UUID().recordKey

  @Test func arrangementHoldsPlaceAndTextThroughBackoff() async throws {
    let storage = try openStorage()
    let fixture = try await split(storage, confirmMovedItem: true)
    let arrangement = try await next(storage, .arrange)
    try await storage.deferSyncCommit(
      arrangement, until: now + 5_000, code: "network", rejected: false, retryWindowMs: nil)

    #expect(try await storage.syncOutbound(atMs: now, excluding: [], readySaves: []).isEmpty)
    #expect(
      try await storage.syncOutbound(
        atMs: now + 5_000, excluding: [fixture.arrange], readySaves: []
      ).isEmpty)
    let retry = try await next(storage, .arrange, at: now + 5_000)
    #expect(retry.operations == arrangement.operations)
    try await commit(storage, retry, after: fixture.high, at: now + 5_000)

    let place = try await next(storage, .place, at: now + 5_000)
    try await commit(storage, place, after: fixture.high + 1, at: now + 5_000)
    _ = try await next(storage, .mealMemo, at: now + 5_000)
  }

  enum Delivery: CaseIterable, Sendable {
    case saveFirst, arrangeFirst, restart
  }

  @Test(arguments: Delivery.allCases)
  func placeAndMemoResumeInEitherReceiptOrder(_ delivery: Delivery) async throws {
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let build = RecordBuild(version: "1", number: 478)
    let database = try #require(
      try files.create(
        build: build.number, at: .now,
        restoring: .init(
          ticket: ticket, subject: "fixture", email: "fixture@example.invalid", signedInAt: .now))
        as? SQLiteAccountDatabase)
    var storage = database.recordStorage(ticket: ticket, build: build)
    let fixture = try await split(storage, confirmMovedItem: false)
    var high = fixture.high

    // Use the same empty-meal result for dependencies rejected in an earlier send attempt.
    try await holdEmptyMeal(storage, meal: fixture.destination)

    if delivery == .saveFirst {
      let save = try await next(storage, .save)
      try await commit(storage, save, after: high)
      high += save.operations.count
    } else {
      let arrange = try await next(storage, .arrange, excluding: [fixture.save])
      try await commit(storage, arrange, after: high)
      high += 1
    }
    try await storage.finishSyncEmptyMeals()
    if delivery == .restart {
      try database.queue.close()
      guard case .ready(let opened) = try files.openExisting(),
        let reopened = opened as? SQLiteAccountDatabase
      else { throw RecordStoreError.unavailable }
      storage = reopened.recordStorage(ticket: ticket, build: build)
      _ = try await storage.recoverOnLaunch()
    }

    if delivery == .saveFirst {
      let arrange = try await next(storage, .arrange)
      try await commit(storage, arrange, after: high)
      high += 1
    } else {
      // A place sent after the arrangement may still get emptyMeal while the save is missing.
      try await holdEmptyMeal(storage, meal: fixture.destination)
      let save = try await next(storage, .save)
      try await commit(storage, save, after: high)
      high += save.operations.count
    }

    let place = try await next(storage, .place)
    try await commit(storage, place, after: high)
    let memo = try await next(storage, .mealMemo)
    try await commit(storage, memo, after: high + 1)
    #expect(try await storage.syncOutbound(atMs: now, excluding: [], readySaves: []).isEmpty)
    let meal = try #require(try await storage.mealSnapshot(id: fixture.destination))
    #expect(meal.items.map(\.id) == [fixture.moved])
    #expect(meal.memo == "split memo")
  }

  private func holdEmptyMeal(_ storage: RecordStorage, meal: UUID) async throws {
    let deadline = now + 60_000
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET last_code = 'emptyMeal', next_at = ?
          WHERE account_id = ? AND meal_id = ? AND kind IN ('place', 'mealMemo')
          """, arguments: [deadline, owner, meal.recordKey])
    }
  }

  private struct SplitFixture: Sendable {
    let save: String
    let arrange: String
    let destination: UUID
    let moved: UUID
    let high: Int
  }

  private func split(_ storage: RecordStorage, confirmMovedItem: Bool) async throws -> SplitFixture
  {
    let first = try cap()
    let moved = try cap(fixtureTime + 1)
    let source = try await take(storage, first, .init(selectedPlace: .home)).mealID
    _ = try await take(storage, moved)
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let firstSave = try await next(storage, .save)
    try await commit(storage, firstSave, after: 0)
    var high = firstSave.operations.count
    let pending = try await next(storage, .save)
    let save = try #require(pending.operations.first).op
    if confirmMovedItem {
      try await commit(storage, pending, after: high)
      high += pending.operations.count
    }

    let seen = try #require(try await storage.mealSnapshot(id: source))
    let result = try await storage.commitArrangement(
      from: .init(seen), action: .split(selected: [moved.itemID]), atMs: now)
    guard case .saved(let split) = result else { throw RecordStoreError.invalidSave }
    let open = try await storage.openMealMemo(split.mealID)
    var draft = RecordMealMemoDraftPayload(start: try #require(open.context))
    draft.text = "split memo"  // check-literals: allow test input
    #expect(
      try await storage.completeMealMemo(
        draft, expectedRevision: open.revision, atMs: now, offsetMinutes: 540) == .saved)
    let arrange = try await storage.readRecordRows { db, owner in
      try #require(
        try String.fetchOne(
          db, sql: "SELECT op FROM outbox WHERE account_id = ? AND kind = 'arrange'",
          arguments: [owner]))
    }
    return .init(
      save: save, arrange: arrange, destination: split.mealID, moved: moved.itemID, high: high)
  }

  private func next(
    _ storage: RecordStorage, _ kind: RecordsCommitRequestOperationsItemKind,
    excluding: Set<String> = [], at: Int64? = nil
  ) async throws -> RecordsCommitRequest {
    let at = at ?? now
    let batch = try #require(
      try await storage.syncOutbound(atMs: at, excluding: excluding, readySaves: []).first)
    try #require(batch.operations.first?.kind == kind)
    return try await storage.beginSyncCommit(batch, epoch: epoch, atMs: at)
  }

  private func commit(
    _ storage: RecordStorage, _ request: RecordsCommitRequest, after high: Int, at: Int64? = nil
  ) async throws {
    let results = request.operations.enumerated().map { index, op in
      RecordsCommitResponseResultsItem(
        op: op.op, result: .committed,
        entry: .init(
          seq: high + index + 1, op: op.op, kind: op.kind.rawValue, body: op.body, digest: op.digest
        ),
        photoId: nil)
    }
    try await storage.acceptSyncCommit(
      .init(owner: ticket.accountId, epoch: epoch, high: high + results.count, results: results),
      request: request, atMs: at ?? now)
  }
}
