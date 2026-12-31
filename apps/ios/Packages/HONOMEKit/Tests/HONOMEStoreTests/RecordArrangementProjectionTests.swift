import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite(.serialized)
struct RecordArrangementProjectionTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(arguments: [false, true])
  func incrementallyReceivedRecords(reverse: Bool) async throws {
    let source = try openStorage()
    let target = try openStorage()
    let a = try cap()
    let b = try cap(fixtureTime + 1_000)
    let c = try cap(fixtureTime + 2_000)
    let first = try await take(source, a, .init(mode: .new)).mealID.recordKey
    let second = try await take(source, b, .init(mode: .new)).mealID.recordKey
    _ = try await take(source, c)
    let saves = try await [saveBody(source, a), saveBody(source, b), saveBody(source, c)]
    let originalName = "Original name"  // check-literals: allow test input
    let originalMemo = "Original memo"  // check-literals: allow test input
    let original = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 2_001),
      itemId: b.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 540,
      name: .init(value: originalName), memo: .init(value: originalMemo),
      feeling: .init(value: .like, answeredAt: recordDate(fixtureTime + 2_001), surface: "card"))
    let pair = try PairArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 3_000),
      from: first, itemId: a.itemID.recordKey, items: [a.itemID.recordKey, b.itemID.recordKey],
      nameOp: original.op, feelingOp: original.op)
    let merge = try MergeArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 4_000),
      from: first, itemId: a.itemID.recordKey, other: second, earlier: first)
    let splitMeal = try rid()
    let split = try SplitArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 4_001),
      from: first, itemId: b.itemID.recordKey, to: splitMeal.recordKey,
      items: [b.itemID.recordKey], pending: nil)
    let editedName = "Group name"  // check-literals: allow test input
    let editedMemo = "Group memo"  // check-literals: allow test input
    let edit = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 5_000),
      itemId: a.itemID.recordKey, pairOp: pair.op, installId: install.recordKey,
      build: 478, offsetMin: 540, name: .init(value: editedName), memo: .init(value: editedMemo),
      feeling: .init(value: .love, answeredAt: recordDate(fixtureTime + 5_000), surface: "card"))
    let remove = try RemoveRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 6_000),
      itemId: a.itemID.recordKey, removedAt: recordDate(fixtureTime + 6_000),
      photoId: a.photoID.recordKey)

    var entries = try saves.map { try entry($0.op, "save", $0) }
    entries += try [
      entry(original.op, "edit", original), entry(pair.op, "arrange", pair),
      entry(merge.op, "arrange", merge), entry(split.op, "arrange", split),
      entry(edit.op, "edit", edit),
    ]
    let epoch = UUID().recordKey
    let high = entries.count + 1
    try await target.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
    for (index, change) in (reverse ? Array(entries.reversed()) : entries).enumerated() {
      try await receive(target, change, seq: index + 1, epoch: epoch, high: high)
    }

    let firstID = try #require(UUID(uuidString: first))
    let expectedSaves = saves.map {
      ArrangementSave(
        itemId: $0.item.itemId, mealId: $0.membership.mealId, photoId: $0.photo.photoId,
        atMs: recordMilliseconds($0.item.at), offsetMinutes: $0.item.offsetMin)
    }
    let expectedOperations = [
      ArrangementOperation(
        op: pair.op, changedAt: recordMilliseconds(pair.changedAt), from: first,
        action: .pair(items: pair.items, nameOp: original.op, feelingOp: original.op)),
      ArrangementOperation(
        op: merge.op, changedAt: recordMilliseconds(merge.changedAt), from: first,
        action: .merge(other: second, earlier: first)),
      ArrangementOperation(
        op: split.op, changedAt: recordMilliseconds(split.changedAt), from: first,
        action: .assign(items: split.items, mealId: splitMeal.recordKey)),
    ]
    let expected = resolveRecordArrangements(
      saves: expectedSaves, arrangements: expectedOperations, edits: [])
    try await checkMemberships(target, expected: expected)
    let detail = try #require(try await target.mealSnapshot(id: firstID))
    let grouped = try #require(detail.items.first { $0.id == a.itemID })
    #expect(grouped.photos.map(\.itemID) == [a.itemID, b.itemID])
    #expect(grouped.name == editedName)
    #expect(grouped.memo == editedMemo)
    #expect(grouped.feeling == .love)
    #expect(grouped.pairOp?.recordKey == pair.op)
    #expect(detail.appearances.first { $0.itemID == a.itemID }?.feeling == .love)
    #expect(try await target.mealSnapshot(id: splitMeal) == nil)
    let context = try await target.itemEditContext(b.itemID)
    #expect(context.itemID == a.itemID)
    #expect(context.fields == grouped.editFields)
    #expect(context.pairOp == grouped.pairOp)
    let band = try await target.recordSnapshot(req(fixtureTime + 6_000, sheet: firstID))
    #expect(band.meal?.id == firstID)
    #expect(band.sheet?.items == Array(detail.items.reversed()))

    try await receive(
      target, entry(remove.op, "remove", remove), seq: high, epoch: epoch, high: high)
    let afterRemoval = resolveRecordArrangements(
      saves: expectedSaves, arrangements: expectedOperations, edits: [],
      removed: [a.itemID.recordKey])
    try await checkMemberships(target, expected: afterRemoval)
    let remaining = try #require(try await target.mealSnapshot(id: firstID))
    #expect(remaining.items.map(\.id) == [c.itemID])
    let survivor = try #require(try await target.mealSnapshot(id: splitMeal)?.items.first)
    #expect(survivor.id == b.itemID)
    #expect(survivor.pairOp == nil)
    #expect(survivor.name == originalName)
    #expect(survivor.memo == originalMemo)
    #expect(survivor.feeling == .like)

    if reverse {
      let removedFirst = try openStorage()
      try await removedFirst.acceptSyncHead(
        .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
      try await receive(
        removedFirst, entry(remove.op, "remove", remove), seq: 1, epoch: epoch, high: high)
      for (index, change) in entries.reversed().enumerated() {
        try await receive(removedFirst, change, seq: index + 2, epoch: epoch, high: high)
      }
      try await checkMemberships(removedFirst, expected: afterRemoval)
    }

    try await target.write { db, owner in
      try db.execute(sql: "DELETE FROM arranged_items WHERE account_id = ?", arguments: [owner])
    }
    try await target.resetSync(epoch: UUID().recordKey)
    try await checkMemberships(target, expected: afterRemoval)
    let exact = try entry(pair.op, "arrange", pair).body.map { Data($0.utf8) }
    try await target.access { store in
      try store.write { db, _ in
        try store.activateSyncReplay(db, atMs: fixtureTime + 8_000)
        let body = try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [store.owner, pair.op])
        let durable = try Data.fetchOne(
          db, sql: "SELECT body FROM arrangements WHERE account_id = ? AND op = ?",
          arguments: [store.owner, pair.op])
        #expect(body == exact)
        #expect(durable == exact)
        let links = try String.fetchAll(
          db, sql: "SELECT item_id FROM outbox_items WHERE account_id = ? AND op = ?",
          arguments: [store.owner, pair.op])
        #expect(links == [b.itemID.recordKey])
      }
    }
  }

  @Test func localEditsRememberWhichPairWasOpen() async throws {
    let storage = try openStorage()
    let lead = try cap()
    let other = try cap(fixtureTime + 1_000)
    let meal = try await take(storage, lead).mealID
    _ = try await take(storage, other)
    let items = [lead.itemID.recordKey, other.itemID.recordKey]
    let pair = try PairArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 2_000),
      from: meal.recordKey, itemId: lead.itemID.recordKey, items: items, nameOp: nil, feelingOp: nil
    )
    try await project(storage, .pair(pair))
    let round = try await storage.beginUnderPhotoFeeling(itemID: lead.itemID)
    try await storage.saveUnderPhotoFeeling(
      .like, in: round, atMs: fixtureTime + 3_000, offsetMinutes: 540)
    await storage.finishUnderPhotoFeeling(round)
    let opened = try await storage.itemEditContext(lead.itemID)
    #expect(opened.fields.feeling.answer == .like)
    #expect(opened.pairOp?.recordKey == pair.op)

    let apart = try ApartArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 4_000),
      from: meal.recordKey, itemId: lead.itemID.recordKey, items: items)
    try await project(storage, .apart(apart))
    try await project(storage, .pair(pair))
    var draft = RecordEditDraftPayload(start: opened)
    let newName = "Edited after separation"  // check-literals: allow test input
    let unnamed = "Unnamed"  // check-literals: allow test input
    draft.name = newName
    let result = try await storage.completeItemEdit(
      draft, expectedRevision: 0, unnamedLabel: unnamed, atMs: fixtureTime + 5_000,
      offsetMinutes: 540)
    #expect(result == .saved)
    let detail = try #require(try await storage.mealSnapshot(id: meal))
    #expect(detail.items.count == 2)
    let edited = try #require(detail.items.first { $0.id == lead.itemID })
    let separate = try #require(detail.items.first { $0.id == other.itemID })
    #expect(edited.name == newName)
    #expect(edited.feeling == .like)
    #expect(separate.name == nil && separate.feeling == nil)
    #expect(detail.items.allSatisfy { $0.pairOp == nil && $0.photos.count == 1 })
    let pairOps = try await storage.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT pair_op FROM item_edits WHERE account_id = ? AND item_id = ?",
        arguments: [owner, lead.itemID.recordKey])
    }
    #expect(pairOps == [pair.op, pair.op])
  }

  private func project(_ storage: RecordStorage, _ body: ArrangeRecordBody) async throws {
    let raw = try APICodec.encoder().encode(body)
    let operation = try body.validateArrangement()
    try await storage.access { store in
      try store.write { db, _ in
        try store.projectArrangement(db, operation: operation, raw: raw, madeHere: true)
      }
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_ARRANGEMENT_BENCHMARK"] == "1"))
  func oneOperationAmongFiveThousandMeals() async throws {
    let target = try openStorage()
    try await RecordDaysWritePerformanceTests().seed(target, meals: 5_000)
    let samples = try await target.access { store in
      let meals = try store.read { db, _ in
        try String.fetchAll(
          db, sql: "SELECT meal_id FROM meals WHERE account_id = ? ORDER BY meal_id LIMIT 20",
          arguments: [store.owner])
      }
      return try meals.map { meal in
        try store.write { db, _ in
          let items = Array(try store.liveItemKeys(db, meal: meal).prefix(2))
          let first = try #require(items.first)
          let body = try PairArrangeRecordBody(
            owner: store.owner, op: rid().recordKey, changedAt: recordDate(fixtureTime),
            from: meal, itemId: first, items: items, nameOp: nil, feelingOp: nil)
          let operation = ArrangementOperation(.pair(body))
          let raw = try APICodec.encoder().encode(body)
          let start = ContinuousClock.now
          try store.projectArrangement(db, operation: operation, raw: raw, madeHere: true)
          let elapsed = start.duration(to: .now).components
          let count = try Int.fetchOne(
            db,
            sql: """
              SELECT count(*) FROM arranged_items WHERE account_id = ? AND pair_op = ?
              """, arguments: [store.owner, body.op])
          #expect(count == 2)
          return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
        }
      }
    }.sorted()
    #expect(samples.count == 20)
    let median = (samples[9] + samples[10]) / 2
    print(
      "Arrangement projection (5,000 meals, 20 samples) median_ms=\(median) max_ms=\(samples[19])")
  }

  private func checkMemberships(_ storage: RecordStorage, expected: RecordArrangement) async throws
  {
    let expectedLeads = Dictionary(
      uniqueKeysWithValues: expected.dishes.flatMap { dish in
        dish.photos.map { ($0.itemId, dish.photos.first?.itemId) }
      })
    let expectedPairs = Dictionary(
      uniqueKeysWithValues: expected.dishes.flatMap { dish in
        dish.photos.map { ($0.itemId, dish.pairOp) }
      })
    let actual = try await storage.read { db, owner in
      try Row.fetchAll(
        db,
        sql: """
          SELECT m.item_id, m.meal_id, m.lead_id, a.pair_op
          FROM record_memberships m LEFT JOIN arranged_items a USING (account_id, item_id)
          WHERE m.account_id = ?
          """, arguments: [owner]
      ).map {
        (
          item: $0["item_id"] as String, meal: $0["meal_id"] as String,
          lead: $0["lead_id"] as String, pair: $0["pair_op"] as String?
        )
      }
    }
    #expect(actual.count == expected.memberships.count)
    for row in actual {
      #expect(row.meal == expected.memberships[row.item])
      #expect(row.lead == (expectedLeads[row.item] ?? nil))
      #expect(row.pair == (expectedPairs[row.item] ?? nil))
    }
  }

  private func entry(_ op: String, _ kind: String, _ body: some Encodable) throws -> ReceivedRecord
  {
    let bytes = try APICodec.encoder().encode(body)
    return .init(
      seq: 0, op: op, kind: kind, body: String(decoding: bytes, as: UTF8.self),
      digest: OriginalPhoto.digest(bytes))
  }

  private func receive(
    _ storage: RecordStorage, _ value: ReceivedRecord, seq: Int, epoch: String, high: Int
  ) async throws {
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: high,
        entries: [
          .init(seq: seq, op: value.op, kind: value.kind, body: value.body, digest: value.digest)
        ],
        more: seq < high),
      through: high, atMs: fixtureTime + 7_000)
  }
}
