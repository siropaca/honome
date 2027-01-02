import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

#if os(macOS)
  import Darwin
#endif

@Suite(.serialized)
struct RecordArrangementCommitTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let now = fixtureTime + 10_000

  @Test func splitKeepsNewItemsAndStagesOneOperation() async throws {
    let storage = try openStorage()
    let (first, second, source) = try await meal(storage)
    let usage = try await consent(storage)
    let newer = try cap(fixtureTime + 2_000)
    _ = try await take(storage, newer)
    let result = try await storage.commitArrangement(
      from: source, action: .split(selected: [second.itemID]), atMs: now, usage: usage)
    guard case .saved(let saved) = result else {
      Issue.record("Expected a saved split")
      return
    }
    #expect(saved.itemID == second.itemID)
    #expect(saved.itemCount == 1)
    #expect(try await storage.mealSnapshot(id: saved.mealID)?.items.map(\.id) == [second.itemID])
    #expect(
      try await storage.mealSnapshot(id: source.id)?.items.map(\.id) == [
        first.itemID, newer.itemID,
      ])
    let wire = try await storage.readRecordRows { db, owner in
      let row = try #require(
        try Row.fetchOne(
          db,
          sql: """
            SELECT a.body, a.made_here, q.body AS queued, q.meal_id, x.item_id
            FROM arrangements a JOIN outbox q USING (account_id, op)
            JOIN outbox_items x USING (account_id, op) WHERE a.account_id = ?
            """, arguments: [owner]))
      #expect((row["made_here"] as Bool) == true)
      #expect((row["body"] as Data) == (row["queued"] as Data))
      #expect((row["meal_id"] as String) == saved.mealID.recordKey)
      #expect((row["item_id"] as String) == second.itemID.recordKey)
      return try APICodec.decoder().decode(SplitArrangeRecordBody.self, from: row["body"])
    }
    #expect(wire.from == source.id.recordKey)
    #expect(wire.to == saved.mealID.recordKey)
    #expect(wire.items == [second.itemID.recordKey])

    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    let otherOps = try await storage.readRecordRows { db, owner in
      try String.fetchAll(
        db, sql: "SELECT op FROM outbox WHERE account_id = ? AND kind <> 'arrange'",
        arguments: [owner])
    }
    let batch = try #require(
      try await storage.syncOutbound(atMs: now, excluding: Set(otherOps)).first)
    #expect(batch.operations.map(\.kind) == [.arrange])
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: now)
    #expect(request.operations.map(\.op) == [wire.op])
    let retry = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: now + 1)
    #expect(retry.operations == request.operations)
    let operation = try #require(request.operations.first)
    let received = RecordsChangesResponseEntriesItem(
      seq: 1, op: operation.op, kind: operation.kind.rawValue, body: operation.body,
      digest: operation.digest)
    try await storage.acceptSyncCommit(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        results: [
          .init(
            op: operation.op, result: .committed,
            entry: .init(
              seq: received.seq, op: received.op, kind: received.kind,
              body: received.body, digest: received.digest), photoId: nil)
        ]), request: retry, atMs: now + 2)
    #expect(try await storage.syncOutbound(atMs: now + 2, excluding: Set(otherOps)).isEmpty)
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, entries: [received], more: false),
      through: 1)
    #expect(try await usageNames(storage) == ["mealSplit"])

    let peer = try openStorage()
    _ = try await consent(peer)
    try await peer.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await peer.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: 1, entries: [received], more: false),
      through: 1)
    #expect(try await storedOperations(peer).count == 1)
    #expect(try await usageNames(peer).isEmpty)
  }

  @Test func rollsBackProjectionAndQueueAfterOutboxInsert() async throws {
    let storage = try openStorage()
    let (first, second, source) = try await meal(storage)
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER fail_arrangement_link BEFORE INSERT ON outbox_items
          WHEN EXISTS (SELECT 1 FROM outbox WHERE op = NEW.op AND kind = 'arrange')
          BEGIN SELECT RAISE(ABORT, 'fixture'); END
          """)
    }
    await #expect(throws: DatabaseError.self) {
      try await storage.commitArrangement(
        from: source, action: .split(selected: [second.itemID]), atMs: now)
    }
    #expect(
      try await storage.mealSnapshot(id: source.id)?.items.map(\.id) == [
        first.itemID, second.itemID,
      ])
    try await storage.readRecordRows { db, owner -> Void in
      for sql in [
        "SELECT count(*) FROM arrangements WHERE account_id = ?",
        "SELECT count(*) FROM arranged_items WHERE account_id = ?",
        "SELECT count(*) FROM outbox WHERE account_id = ? AND kind = 'arrange'",
        """
        SELECT count(*) FROM outbox_items x LEFT JOIN outbox q USING (account_id, op)
        WHERE x.account_id = ? AND q.op IS NULL
        """,
      ] {
        let count = try Int.fetchOne(db, sql: sql, arguments: [owner])
        #expect(count == 0)
      }
      let meals = try Int.fetchOne(
        db, sql: "SELECT count(*) FROM meals WHERE account_id = ?", arguments: [owner])
      #expect(meals == 1)
    }
  }

  @Test(arguments: [true, false])
  func removalsOnlyShrinkTheOriginalSelection(removeSelected: Bool) async throws {
    let storage = try openStorage()
    let (first, second, initial) = try await meal(storage)
    let third = try cap(fixtureTime + 2_000)
    _ = try await take(storage, third)
    let source = try await snapshot(storage, initial.id)
    let removed = removeSelected ? first : third
    _ = try await storage.removeItem(removed.itemID, request: req(now))

    let result = try await storage.commitArrangement(
      from: source, action: .split(selected: [first.itemID, second.itemID]), atMs: now + 1)
    if removeSelected {
      let saved = try savedResult(result)
      #expect(saved.itemID == second.itemID)
      #expect(saved.itemCount == 1)
      #expect(try await snapshot(storage, saved.mealID).items.map(\.id) == [second.itemID])
      #expect(try await snapshot(storage, initial.id).items.map(\.id) == [third.itemID])
    } else {
      #expect(result == .chooseAgain(.selectionNowEntireMeal))
      #expect(try await storedOperations(storage).isEmpty)
    }
  }

  @Test func vanishedDestinationAndChangedGroupRequireAnotherSelection() async throws {
    let storage = try openStorage()
    let (first, second, source) = try await meal(storage)
    let other = try cap(fixtureTime + 3_000)
    let otherID = try await take(storage, other, .init(mode: .new)).mealID
    let destination = try await snapshot(storage, otherID)
    _ = try await storage.removeItem(other.itemID, request: req(now))
    #expect(
      try await storage.commitArrangement(
        from: source, action: .move(selected: [second.itemID], to: destination), atMs: now + 1)
        == .chooseAgain(.destinationGone))

    _ = try savedResult(
      try await storage.commitArrangement(
        from: source, action: .pair(selected: [first.itemID, second.itemID], selectedName: nil),
        atMs: now + 2))
    #expect(
      try await storage.commitArrangement(
        from: source, action: .split(selected: [second.itemID]), atMs: now + 3)
        == .chooseAgain(.groupsChanged))
    #expect(try await storedOperations(storage).count == 1)
    #expect(try await usageNames(storage).isEmpty)
  }

  @Test func mergeAndPairRecheckTheOptionsShownInTheirPrompts() async throws {
    let storage = try openStorage()
    let (first, second, initial) = try await meal(storage)
    let other = try cap(fixtureTime + 3_000)
    let otherID = try await take(storage, other, .init(mode: .new)).mealID

    _ = try await storage.changeMealPlace(
      mealID: initial.id, shownDecisionID: nil,
      place: .home, atMs: now)
    let shop = "Test shop"  // check-literals: allow test input
    let otherDecision = try await storage.changeMealPlace(
      mealID: otherID, shownDecisionID: nil,
      place: .newShop(id: rid(), name: shop), atMs: now)
    let source = try await snapshot(storage, initial.id)
    let destination = try await snapshot(storage, otherID)
    #expect(source.placeChoices(with: destination) == [initial.id, otherID])
    _ = try await storage.changeMealPlace(
      mealID: otherID, shownDecisionID: otherDecision,
      place: .home, atMs: now + 1)
    #expect(
      try await storage.commitArrangement(
        from: source,
        action: .merge(with: destination, selectedPlace: otherID), atMs: now + 2)
        == .chooseAgain(.placesChanged))

    let firstName = "Tea"  // check-literals: allow test input
    let secondName = "Coffee"  // check-literals: allow test input
    let newName = "Water"  // check-literals: allow test input
    _ = try await writeEdit(storage, first.itemID, name: firstName, at: now + 3)
    _ = try await writeEdit(storage, second.itemID, name: secondName, at: now + 4)
    let named = try await snapshot(storage, initial.id)
    let selection: Set<UUID> = [first.itemID, second.itemID]
    #expect(named.nameChoices(selected: selection).map(\.name) == [firstName, secondName])
    let chosenEdit = try await writeEdit(storage, second.itemID, name: newName, at: now + 5)
    #expect(
      try await storage.commitArrangement(
        from: named,
        action: .pair(selected: selection, selectedName: second.itemID), atMs: now + 2)
        == .chooseAgain(.namesChanged))

    let refreshed = try await snapshot(storage, initial.id)
    let paired = try savedResult(
      try await storage.commitArrangement(
        from: refreshed,
        action: .pair(selected: selection, selectedName: second.itemID), atMs: now + 2))
    #expect(paired.itemID == first.itemID)
    let visible = try await snapshot(storage, source.id)
    #expect(visible.items.first?.name == newName)
    #expect(visible.items.first?.feelingAnswer == .declined)
    #expect(visible.items.first?.photos.map(\.itemID) == [first.itemID, second.itemID])
    guard case .pair(let body) = try #require(try await storedOperations(storage).first) else {
      Issue.record("Expected a pair body")
      return
    }
    #expect(body.nameOp == chosenEdit)
    #expect(body.feelingOp == chosenEdit)
    #expect(recordMilliseconds(body.changedAt) == now + 6)
  }

  @Test func eachSuccessfulActionCountsOnceWithCurrentConsent() async throws {
    let storage = try openStorage()
    let (first, second, initial) = try await meal(storage)
    let third = try cap(fixtureTime + 2_000)
    _ = try await take(storage, third)
    let fourth = try cap(fixtureTime + 3_000)
    let neighbor = try await take(storage, fourth, .init(mode: .new)).mealID
    let usage = try await consent(storage)
    let source = try await snapshot(storage, initial.id)
    let split = try savedResult(
      try await storage.commitArrangement(
        from: source, action: .split(selected: [first.itemID]), atMs: now, usage: usage))
    let destination = try await snapshot(storage, neighbor)
    let moved = try savedResult(
      try await storage.commitArrangement(
        from: source, action: .move(selected: [second.itemID], to: destination), atMs: now + 1,
        usage: usage))
    #expect(moved.mealID == neighbor)
    #expect(moved.itemID == second.itemID)
    #expect(moved.itemCount == 1)

    let splitMeal = try await snapshot(storage, split.mealID)
    let current = try await snapshot(storage, initial.id)
    let merged = try savedResult(
      try await storage.commitArrangement(
        from: current, action: .merge(with: splitMeal, selectedPlace: nil), atMs: now + 2,
        usage: usage))
    #expect(merged.mealID == initial.id)
    #expect(merged.itemID == first.itemID)
    #expect(try await storage.mealSnapshot(id: split.mealID) == nil)

    let mergedMeal = try await snapshot(storage, initial.id)
    let pair = try savedResult(
      try await storage.commitArrangement(
        from: mergedMeal, action: .pair(selected: [first.itemID, third.itemID], selectedName: nil),
        atMs: now + 3, usage: usage))
    let pairedMeal = try await snapshot(storage, initial.id)
    let apart = try savedResult(
      try await storage.commitArrangement(
        from: pairedMeal, action: .apart(itemID: pair.itemID), atMs: now + 4, usage: usage))
    #expect(apart.itemID == first.itemID)
    #expect(apart.itemCount == 2)
    #expect(
      try await snapshot(storage, initial.id).items.map(\.id) == [first.itemID, third.itemID])
    #expect(
      try await storage.commitArrangement(
        from: pairedMeal, action: .apart(itemID: pair.itemID), atMs: now + 4, usage: usage)
        == .chooseAgain(.groupsChanged))

    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 2, granted: false, discard: false)
    let reOpened = try await snapshot(storage, initial.id)
    _ = try savedResult(
      try await storage.commitArrangement(
        from: reOpened, action: .pair(selected: [first.itemID, third.itemID], selectedName: nil),
        atMs: now + 5, usage: usage))
    #expect(try await storedOperations(storage).count == 6)
    #expect(
      try await usageNames(storage) == [
        "mealSplit", "dishMove", "mealMerge", "dishPair", "dishApart",
      ])
  }

  @Test func insufficientSpaceRollsBackAndCanBeRetried() async throws {
    let storage = try openStorage()
    let (first, second, source) = try await meal(storage)
    try await storage.write { db, _ in
      db.add(
        function: DatabaseFunction("fixture_full", argumentCount: 0) { _ -> Int in
          throw DatabaseError(resultCode: .SQLITE_FULL)
        })
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER fail_arrangement_space BEFORE INSERT ON outbox
          WHEN NEW.kind = 'arrange'
          BEGIN SELECT fixture_full(); END
          """)
    }
    let action = RecordArrangementAction.split(selected: [second.itemID])
    #expect(
      try await storage.commitArrangement(from: source, action: action, atMs: now)
        == .insufficientSpace)
    #expect(try await storedOperations(storage).isEmpty)
    #expect(
      try await snapshot(storage, source.id).items.map(\.id) == [first.itemID, second.itemID])
    try await storage.write { db, _ in
      try db.execute(sql: "DROP TRIGGER fail_arrangement_space")
    }
    _ = try savedResult(
      try await storage.commitArrangement(from: source, action: action, atMs: now))
  }

  @Test func oversizedBodyLeavesTheWholeMealInPlace() async throws {
    let storage = try openStorage()
    let first = try cap()
    let mealID = try await take(storage, first).mealID
    let count = 1_700
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          CREATE TEMP TABLE fixture_arrangement_items AS
          WITH RECURSIVE numbers(n) AS (
            VALUES (1) UNION ALL SELECT n + 1 FROM numbers WHERE n < ?
          )
          SELECT printf('01800000-0000-7000-8000-%012x', n) AS item,
            printf('01800000-0000-7001-8000-%012x', n) AS photo,
            printf('01800000-0000-7002-8000-%012x', n) AS save FROM numbers;
          INSERT INTO items
          SELECT i.account_id, f.item, f.save, i.at, i.offset_min, i.zone, i.clock_source, i.wall_time,
            i.saved_at, i.method, i.platform, i.app_version, i.build, i.install_id
          FROM fixture_arrangement_items f CROSS JOIN items i WHERE i.account_id = ? AND i.item_id = ?;
          INSERT INTO photos
          SELECT p.account_id, f.photo, p.at, p.offset_min, p.zone, p.clock_source, p.wall_time,
            p.sha256, p.byte_count, p.media_type, p.pixel_w, p.pixel_h, p.orientation
          FROM fixture_arrangement_items f CROSS JOIN photos p WHERE p.account_id = ? AND p.photo_id = ?;
          INSERT INTO item_photos
          SELECT ?, f.item, f.photo, 0, f.save FROM fixture_arrangement_items f;
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis,
              rule, day_key, shown_decision_id, choice, decided_at, counts_as_latest)
          SELECT m.account_id, f.item, f.save, m.meal_id, f.save, m.action, m.basis,
            m.rule, m.day_key, m.shown_decision_id, m.choice, m.decided_at, m.counts_as_latest
          FROM fixture_arrangement_items f CROSS JOIN memberships m WHERE m.account_id = ? AND m.item_id = ?;
          DROP TABLE fixture_arrangement_items;
          """,
        arguments: [
          count, owner, first.itemID.recordKey, owner, first.photoID.recordKey,
          owner, owner, first.itemID.recordKey,
        ])
    }
    let source = try await snapshot(storage, mealID)
    let selection = Set(source.items.map(\.id)).subtracting([first.itemID])
    #expect(selection.count == count)
    #expect(
      try await storage.commitArrangement(
        from: source, action: .split(selected: selection), atMs: now) == .operationTooLarge)
    #expect(try await storedOperations(storage).isEmpty)
    #expect(try await snapshot(storage, mealID).items.count == count + 1)
  }

  @Test func joinedItemMemoMustFitAnEditBody() async throws {
    let storage = try openStorage()
    let (first, second, initial) = try await meal(storage)
    let at = now
    try await storage.access { store in
      try store.write { db, _ in
        for item in [first.itemID, second.itemID] {
          let memo = String(repeating: "🍵", count: 8_192)  // check-literals: allow test input
          let edit = ItemEdit(op: try rid(at).recordKey, changedAt: at, memo: .init(value: memo))
          try store.writeItemEdit(
            db, item: item.recordKey, edit: edit, atMs: at, offsetMinutes: 540)
        }
      }
    }
    let source = try await snapshot(storage, initial.id)
    #expect(
      try await storage.commitArrangement(
        from: source,
        action: .pair(selected: [first.itemID, second.itemID], selectedName: nil),
        atMs: now + 1) == .operationTooLarge)
    #expect(try await storedOperations(storage).isEmpty)
    #expect(try await snapshot(storage, initial.id).items.count == 2)
  }

  #if os(macOS)
    @Test(arguments: [true, false])
    func reopensAfterProcessExit(beforeCommit: Bool) async throws {
      let folder: URL = workspace.directory
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let database = try #require(
        try SQLiteAccountFiles(folder: folder).create(
          build: 478, at: .now,
          restoring: .init(
            ticket: ticket, subject: "fixture", email: "fixture@example.invalid", signedInAt: .now))
          as? SQLiteAccountDatabase)
      let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
      let (first, second, source) = try await meal(storage)
      try await storage.write { db, owner in
        try db.execute(sql: "DELETE FROM outbox WHERE account_id = ?", arguments: [owner])
        try db.execute(
          sql: "UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?", arguments: [owner])
        try db.execute(
          sql: "UPDATE sync_state SET wait_since = NULL WHERE account_id = ?", arguments: [owner])
      }
      try database.queue.close()

      try await #require(processExitsWith: .exitCode(77)) {
        [
          folder = folder as URL, beforeCommit = beforeCommit as Bool,
          mealID = source.id as UUID, itemID = second.itemID as UUID, at = now as Int64
        ] in
        let storage = try Self.openForProcessTest(folder)
        if beforeCommit {
          try await storage.write { db, _ in
            db.add(
              function: DatabaseFunction("fixture_exit", argumentCount: 0) { _ in
                Darwin._exit(77)
              })
            try db.execute(
              sql: """
                CREATE TEMP TRIGGER exit_arrangement_wait BEFORE UPDATE OF wait_since ON sync_state
                WHEN NEW.wait_since IS NOT NULL
                BEGIN SELECT fixture_exit(); END
                """)
          }
        }
        let opened = try #require(try await storage.mealSnapshot(id: mealID))
        let result = try await storage.commitArrangement(
          from: .init(opened), action: .split(selected: [itemID]), atMs: at)
        if !beforeCommit, case .saved = result { Darwin._exit(77) }
      }

      let reopened = try Self.openForProcessTest(folder)
      let sourceItems = try await snapshot(reopened, source.id).items.map(\.id)
      #expect(sourceItems == (beforeCommit ? [first.itemID, second.itemID] : [first.itemID]))
      let expectedWait = beforeCommit ? nil : now
      try await reopened.readRecordRows { db, owner -> Void in
        let ops = try Int.fetchOne(
          db,
          sql: """
            SELECT count(*) FROM arrangements a JOIN outbox q USING (account_id, op)
            JOIN outbox_items x USING (account_id, op) WHERE a.account_id = ?
            """, arguments: [owner])
        let wait = try Int64.fetchOne(
          db, sql: "SELECT wait_since FROM sync_state WHERE account_id = ?", arguments: [owner])
        #expect(ops == (beforeCommit ? 0 : 1))
        #expect(wait == expectedWait)
      }
    }

    private static func openForProcessTest(_ folder: URL) throws -> RecordStorage {
      guard case .ready(let database) = try SQLiteAccountFiles(folder: folder).openExisting(),
        let sqlite = database as? SQLiteAccountDatabase
      else { throw RecordStoreError.unavailable }
      return sqlite.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    }
  #endif

  private func snapshot(_ storage: RecordStorage, _ mealID: UUID) async throws
    -> RecordArrangementMeal
  {
    .init(try #require(try await storage.mealSnapshot(id: mealID)))
  }

  private func savedResult(_ result: RecordArrangementCompletion) throws -> RecordArrangementSaved {
    guard case .saved(let value) = result else {
      Issue.record("Expected a saved result, received \(result)")
      throw RecordStoreError.invalidSave
    }
    return value
  }

  private func storedOperations(_ storage: RecordStorage) async throws -> [ArrangeRecordBody] {
    try await storage.readRecordRows { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT body FROM arrangements WHERE account_id = ? ORDER BY changed_at, op",
        arguments: [owner]
      ).map { try APICodec.decoder().decode(ArrangeRecordBody.self, from: $0) }
    }
  }

  private func consent(_ storage: RecordStorage) async throws -> RecordEditUsageConsent {
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    return .init(recorder: "fixture", revision: 1, wall: now, uptimeMs: nil)
  }

  private func usageNames(_ storage: RecordStorage) async throws -> [String] {
    try await storage.readRecordRows { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT name FROM usage_events WHERE account_id = ? AND detail IS NULL AND answer IS NULL
          ORDER BY rowid
          """, arguments: [owner])
    }
  }

  private func writeEdit(_ storage: RecordStorage, _ item: UUID, name: String, at: Int64)
    async throws -> String
  {
    let op = try rid(at).recordKey
    try await storage.access { store in
      try store.write { db, _ in
        let edit = ItemEdit(
          op: op, changedAt: at, name: .init(value: name),
          feeling: .init(answer: .declined, answeredAt: at, surface: "card"))
        try store.writeItemEdit(db, item: item.recordKey, edit: edit, atMs: at, offsetMinutes: 540)
      }
    }
    return op
  }

  private func meal(_ storage: RecordStorage) async throws
    -> (CaptureContext, CaptureContext, RecordArrangementMeal)
  {
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let id = try await take(storage, first).mealID
    _ = try await take(storage, second)
    let review = try #require(try await storage.mealSnapshot(id: id))
    return (first, second, .init(review))
  }
}
