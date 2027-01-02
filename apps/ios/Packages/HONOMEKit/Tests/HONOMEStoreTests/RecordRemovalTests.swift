import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordRemovalTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func removingTheLastPairedDishRemovesAllOriginalsAndCountsOneRemoval() async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let firstName = "Tea"  // check-literals: allow test input
    let hiddenName = "Green tea"  // check-literals: allow test input
    let memo = "Original memo"  // check-literals: allow test input
    let editedAt = fixtureTime + 2
    try await storage.access { store in
      try store.write { db, _ in
        for (id, name) in [(first.itemID, firstName), (second.itemID, hiddenName)] {
          let edit = ItemEdit(
            op: try rid(editedAt).recordKey, changedAt: editedAt, name: .init(value: name),
            memo: .init(value: memo),
            feeling: .init(answer: .declined, answeredAt: editedAt, surface: "card"))
          try store.writeItemEdit(
            db, item: id.recordKey, edit: edit, atMs: editedAt, offsetMinutes: 540)
        }
      }
    }
    let snapshot = try #require(try await storage.mealSnapshot(id: meal))
    let source = RecordArrangementMeal(id: meal, items: snapshot.items, place: .unknown)
    guard
      case .saved = try await storage.commitArrangement(
        from: source,
        action: .pair(selected: [first.itemID, second.itemID], selectedName: first.itemID),
        atMs: fixtureTime + 3)
    else {
      Issue.record("Expected a saved pair")
      return
    }
    let status = try await storage.syncStatus()
    #expect(status.unsyncedItemCount == 1)
    #expect(status.totalCount == 1)

    let shown = try #require(try await storage.removalConfirmation(for: .item(first.itemID)))
    #expect(shown.clearsMealMemo)
    #expect(shown.items.first?.name == firstName)
    #expect(shown.photoCount == 2)
    #expect(shown.photos.map(\.id) == [first.photoID, second.photoID])
    guard
      case .removed(let result) = try await storage.remove(shown, request: offline(fixtureTime + 4))
    else {
      Issue.record("Expected the confirmed pair to be removed")
      return
    }
    #expect(result.closedMeal)
    #expect(Set(result.retiredPhotos) == [first.photoID, second.photoID])
    let removes = try await removals(storage)
    #expect(
      Set(removes.map(\.itemId)) == [
        first.itemID.recordKey, second.itemID.recordKey,
      ])
    #expect(removes.allSatisfy { ($0.leadId ?? $0.itemId) == first.itemID.recordKey })
    #expect(try await storage.syncStatus().removedPendingCount == 1)
    try await storage.write { db, owner in
      let remaining = try Int.fetchOne(
        db,
        sql: """
          SELECT (SELECT count(*) FROM item_edits WHERE account_id = :owner)
            + (SELECT count(*) FROM outbox WHERE account_id = :owner AND kind = 'edit')
          """, arguments: ["owner": owner])
      #expect(remaining == 0)
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1 WHERE account_id = ? AND kind = 'remove'
            AND json_extract(CAST(body AS TEXT), '$.itemId') = ?
          """, arguments: [owner, first.itemID.recordKey])
    }
    #expect(try await storage.syncStatus().removedPendingCount == 1)
  }

  @Test func mergedMealReconfirmsEachMemoAndEveryPhotoThenClearsBothSources() async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let third = try await capture(storage, at: fixtureTime + 2)
    let other = try await take(storage, third, .init(mode: .new)).mealID
    let firstMemo = "First meal"  // check-literals: allow test input
    let otherMemo = "Second meal"  // check-literals: allow test input
    _ = try await writeMemo(firstMemo, meal: meal, storage: storage)
    _ = try await writeMemo(otherMemo, meal: other, storage: storage)
    let opening = RecordArrangementMeal(try #require(try await storage.mealSnapshot(id: meal)))
    let neighbor = RecordArrangementMeal(try #require(try await storage.mealSnapshot(id: other)))
    guard
      case .saved = try await storage.commitArrangement(
        from: opening, action: .merge(with: neighbor, selectedPlace: nil), atMs: fixtureTime + 3)
    else {
      Issue.record("Expected a saved merge")
      return
    }
    let merged = RecordArrangementMeal(try #require(try await storage.mealSnapshot(id: meal)))
    guard
      case .saved = try await storage.commitArrangement(
        from: merged, action: .pair(selected: [first.itemID, third.itemID], selectedName: nil),
        atMs: fixtureTime + 4)
    else {
      Issue.record("Expected a saved pair")
      return
    }
    let shown = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    #expect(shown.items.count == 2)
    #expect(shown.photos.map(\.id) == [first.photoID, second.photoID, third.photoID])

    let changed = "New version of the absorbed memo"  // check-literals: allow test input
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO meal_memos VALUES (?, ?, ?, ?, ?)",
        arguments: [owner, try rid().recordKey, other.recordKey, changed, fixtureTime + 6])
    }
    let request = offline(fixtureTime + 9, meal: meal)
    guard
      case .confirmationChanged(let refreshed) = try await storage.remove(shown, request: request)
    else {
      Issue.record("Expected to confirm the absorbed meal's new memo version")
      return
    }
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE roll_jobs SET state = 'written', uncertain = 0, local_id = 'fixture'
          WHERE account_id = ? AND photo_id = ?
          """, arguments: [owner, third.photoID.recordKey])
    }
    guard
      case .confirmationChanged(let withRoll) = try await storage.remove(
        refreshed, request: request)
    else {
      Issue.record("Expected to confirm the non-lead photo's camera roll status")
      return
    }
    #expect(withRoll.photos.filter(\.isInCameraRoll).map(\.itemID) == [third.itemID])
    #expect(try await removals(storage).isEmpty)
    guard case .removed(let result) = try await storage.remove(withRoll, request: request) else {
      Issue.record("Expected to remove the confirmed meal")
      return
    }
    #expect(result.closedMeal)
    let nullTargets = try await storage.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT meal_id FROM outbox WHERE account_id = ? AND kind = 'mealMemo'
            AND json_type(CAST(body AS TEXT), '$.memo.value') = 'null'
          """, arguments: [owner])
    }
    #expect(Set(nullTargets) == [meal.recordKey, other.recordKey])
    #expect(try await storage.syncStatus().removedPendingCount == 2)
  }

  @Test func pairingAfterConfirmationRequiresShowingTheNewPhotos() async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let shown = try #require(try await storage.removalConfirmation(for: .item(first.itemID)))
    let snapshot = try #require(try await storage.mealSnapshot(id: meal))
    let source = RecordArrangementMeal(id: meal, items: snapshot.items, place: .unknown)
    guard
      case .saved = try await storage.commitArrangement(
        from: source, action: .pair(selected: [first.itemID, second.itemID], selectedName: nil),
        atMs: fixtureTime + 3)
    else {
      Issue.record("Expected a saved pair")
      return
    }
    guard
      case .confirmationChanged(let updated) = try await storage.remove(
        shown, request: offline(fixtureTime + 4))
    else {
      Issue.record("Expected to confirm the new photos")
      return
    }
    #expect(updated.clearsMealMemo)
    #expect(try await removals(storage).isEmpty)
  }

  @Test func removalKeepsAnOriginalUsedByAnotherDraft() async throws {
    let storage = try openStorage()
    let saved = try cap()
    _ = try await take(storage, saved)
    let draft = CaptureContext(
      itemID: try rid(), photoID: saved.photoID, atMs: fixtureTime + 1, offsetMinutes: 540,
      timeZone: nil, position: nil, appVersion: "1", build: 478, installID: install)
    _ = try await storage.protect(jpeg(), capture: draft)
    let original = try await storage.originalURL(for: draft)

    let result = try await storage.removeItem(saved.itemID, request: req(fixtureTime + 2))

    #expect(result.retiredPhotos.isEmpty)
    #expect(FileManager.default.fileExists(atPath: original.path))
    let state = try await storage.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT state FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, saved.photoID.recordKey])
    }
    #expect(state == "available")
    let recovered = try await storage.recoverOnLaunch()
    #expect(recovered.drafts.map(\.capture.context.itemID) == [draft.itemID])
    #expect(FileManager.default.fileExists(atPath: original.path))
    let recoveredState = try await storage.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT state FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, draft.photoID.recordKey])
    }
    #expect(recoveredState == "available")
  }

  @Test func aCorrectedRemovalCannotQueueAnOriginalAlreadyLostDuringCleanup() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 978)
    let storage = database.recordStorage(ticket: ticket, build: build)
    let capture = try cap()
    _ = try await take(storage, capture)
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
    let save = try await storage.read { db, owner in
      let queued = try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'save'",
        arguments: [owner])
      return try APICodec.decoder().decode(SaveRecordBody.self, from: #require(queued))
    }
    let formerEpoch = UUID().recordKey
    try await storage.write { db, owner in
      try db.execute(
        sql: """
            UPDATE local_photos SET confirmed_epoch = ?, first_upload = 'pending', needs_upload = 0
            WHERE account_id = ? AND photo_id = ?
          """, arguments: [formerEpoch, owner, capture.photoID.recordKey])
    }
    let shown = try #require(try await storage.removalConfirmation(for: .item(capture.itemID)))
    let url = try await storage.originalURL(for: capture)
    let store = try database.records(ticket: ticket, build: build)
    enum Interrupted: Error, Equatable { case committed }
    #expect(throws: Interrupted.committed) {
      try store.remove(shown, request: offline(fixtureTime + 2)) {
        if $0 == .afterCommit { throw Interrupted.committed }
      }
    }
    try FileManager.default.removeItem(at: url)
    let retired = try await storage.read { db, owner in
      let row = try Row.fetchOne(
        db,
        sql: "SELECT path, confirmed_epoch, first_upload FROM local_photos WHERE account_id = ?",
        arguments: [owner])
      return [
        row?["path"] as String?, row?["confirmed_epoch"] as String?,
        row?["first_upload"] as String?,
      ]
    }
    #expect(retired == ["captures/\(ticket.accountId)/\(capture.name.stem).original", nil, nil])

    let removal = try #require(try await removals(storage).first)
    try store.write { db, _ in
      var effects = SyncRemovals()
      let correction = VoidRemoveRecordBody(
        owner: removal.owner, op: removal.op, changedAt: removal.changedAt, itemId: removal.itemId)
      try store.materializeSyncRecord(db, body: .voidRemove(correction), seq: 2, removals: &effects)
      try store.materializeSyncRecord(db, body: .save(save), seq: 1, removals: &effects)
    }
    #expect(try await storage.syncDownloadCandidates().map(\.id) == [capture.photoID.recordKey])
    let waitsForUpload = try await storage.read { db, owner in
      try Bool.fetchOne(
        db, sql: "SELECT needs_upload FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, capture.photoID.recordKey])
    }
    #expect(waitsForUpload == false)
  }

  @Test(arguments: ["mealMemo", "remove"])
  func failureRollsBackEveryItemAndTheMemo(kind: String) async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let text = "Before removing"  // check-literals: allow test input
    let revision = try await writeMemo(text, meal: meal, storage: storage)
    let opened = try await storage.openMealMemo(meal)
    var draft = RecordMealMemoDraftPayload(start: try #require(opened.context))
    draft.text = "Unfinished edit"  // check-literals: allow test input
    let draftRevision = try await storage.writeMealMemoDraft(
      draft, expectedRevision: revision, updatedAt: fixtureTime + 3)
    let confirmed = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    let firstURL = try await storage.originalURL(for: first)
    let secondURL = try await storage.originalURL(for: second)
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER fail_removal BEFORE INSERT ON outbox
          WHEN NEW.kind = '\(kind)'
            AND (SELECT count(*) FROM removed_items WHERE account_id = NEW.account_id) = 2
          BEGIN SELECT RAISE(ABORT, 'fixture'); END
          """)
    }

    await #expect(throws: DatabaseError.self) {
      try await storage.remove(confirmed, request: offline(fixtureTime + 4, meal: meal))
    }

    #expect(try await removals(storage).isEmpty)
    #expect(try await storage.removalConfirmation(for: .meal(meal)) == confirmed)
    let after = try await storage.openMealMemo(meal)
    #expect(after.revision == draftRevision && after.draft != nil)
    #expect(after.context == opened.context)
    #expect(FileManager.default.fileExists(atPath: firstURL.path))
    #expect(FileManager.default.fileExists(atPath: secondURL.path))
  }

  @Test func removingPreviousMealCommitsEachItemAndOneMemoClear() async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let text = "Earlier memo"  // check-literals: allow test input
    let memoTime = fixtureTime + 30
    let revision = try await writeMemo(text, meal: meal, storage: storage, at: memoTime)
    let latest = try await capture(storage, at: fixtureTime + 10)
    let newest = try await take(storage, latest, .init(mode: .new))
    let request = offline(fixtureTime + 20, meal: meal)
    let shown = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    #expect(shown.items.map(\.id) == [second.itemID, first.itemID])
    #expect(shown.allItemsKnown && shown.clearsMealMemo)
    let firstURL = try await storage.originalURL(for: first)
    let secondURL = try await storage.originalURL(for: second)

    async let firstPress = storage.remove(shown, request: request)
    async let secondPress = storage.remove(shown, request: request)
    let outcomes = try await [firstPress, secondPress]
    let committed = outcomes.compactMap { outcome -> RecordRemoval? in
      guard case .removed(let result) = outcome else { return nil }
      return result
    }
    let result = try #require(committed.first)
    #expect(committed.count == 1)
    #expect(
      outcomes.contains {
        if case .noTarget = $0 { return true }
        return false
      })
    #expect(result.closedMeal && result.snapshot.meal?.id == newest.mealID)
    #expect(result.snapshot.sheet == nil)
    #expect(Set(result.retiredPhotos) == [first.photoID, second.photoID])
    #expect(!FileManager.default.fileExists(atPath: firstURL.path))
    #expect(!FileManager.default.fileExists(atPath: secondURL.path))
    let bodies = try await removals(storage)
    #expect(Set(bodies.map(\.itemId)) == [first.itemID.recordKey, second.itemID.recordKey])
    #expect(Set(bodies.map(\.op)).count == 2)
    #expect(bodies.allSatisfy { $0.removedAt == recordDate(request.nowMs) })
    let clear = try await storage.read { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'mealMemo'",
        arguments: [owner]
      ).map { try APICodec.decoder().decode(MealMemoRecordBody.self, from: $0) }
    }
    #expect(clear.count == 1)
    #expect(clear.first?.mealId == meal.recordKey && clear.first?.memo.value == nil)
    #expect(clear.first.map { recordMilliseconds($0.changedAt) } == memoTime + 1)
    let memo = try await storage.openMealMemo(meal)
    #expect(memo.revision == revision + 1 && memo.draft == nil)
  }

  @Test func membershipChangesRequireConfirmingTheNewList() async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let text = "Keep this memo"  // check-literals: allow test input
    _ = try await writeMemo(text, meal: meal, storage: storage)
    let old = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    _ = try await storage.removeItem(second.itemID, request: offline(fixtureTime + 2))
    let third = try await capture(storage, at: fixtureTime + 3)
    #expect(try await take(storage, third, .init(mode: .join)).mealID == meal)

    guard
      case .confirmationChanged(let updated) = try await storage.remove(
        old, request: offline(fixtureTime + 4, meal: meal))
    else {
      Issue.record("Expected a new confirmation when a member was replaced")
      return
    }
    #expect(updated.items.map(\.id) == [third.itemID, first.itemID])
    #expect(try await removals(storage).map(\.itemId) == [second.itemID.recordKey])

    let single = try #require(try await storage.removalConfirmation(for: .item(first.itemID)))
    guard case .removed = try await storage.remove(single, request: offline(fixtureTime + 5))
    else {
      Issue.record("Expected the confirmed item to be removed")
      return
    }
    #expect(try await storage.mealSnapshot(id: meal)?.items.map(\.id) == [third.itemID])
    #expect(try await storage.openMealMemo(meal).context?.value == text)
  }

  @Test func onlyCertainLocalRollResultsAndTheLatestMemoOpAreConfirmed() async throws {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let initial = "First memo"  // check-literals: allow test input
    _ = try await writeMemo(initial, meal: meal, storage: storage)
    let shown = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE roll_jobs SET state = 'written', uncertain = 1, local_id = 'fixture'
          WHERE account_id = ? AND photo_id = ?;
          UPDATE roll_jobs SET state = 'written', local_id = NULL
          WHERE account_id = ? AND photo_id = ?;
          INSERT INTO roll_jobs (account_id, photo_id, install_id, intent, state, submitted,
            uncertain, local_id) VALUES (?, ?, ?, 'save', 'written', 1, 0, 'fixture')
          """,
        arguments: [
          owner, first.photoID.recordKey, owner, second.photoID.recordKey,
          owner, second.photoID.recordKey, UUID().recordKey,
        ])
    }
    #expect(try await storage.removalConfirmation(for: .meal(meal)) == shown)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE roll_jobs SET uncertain = 0 WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, first.photoID.recordKey])
    }
    let request = offline(fixtureTime + 10)
    guard
      case .confirmationChanged(let withRoll) = try await storage.remove(shown, request: request)
    else {
      Issue.record("Expected a new confirmation after a camera roll result")
      return
    }
    #expect(withRoll.items.flatMap(\.photos).map(\.isInCameraRoll) == [false, true])
    #expect(withRoll.latestMemoOp == shown.latestMemoOp)

    let edited = "Updated memo"  // check-literals: allow test input
    _ = try await writeMemo(edited, meal: meal, storage: storage)
    guard
      case .confirmationChanged(let withMemo) = try await storage.remove(withRoll, request: request)
    else {
      Issue.record("Expected a new confirmation after changing an existing memo")
      return
    }
    #expect(withMemo.hasMealMemo && withMemo.latestMemoOp != withRoll.latestMemoOp)
    #expect(try await removals(storage).isEmpty)
  }

  @Test func lateSyncKeepsTheUnconfirmedAdditionAndDoesNotRestoreRemovedSaves() async throws {
    let storage = try openStorage()
    let other = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let firstSave = try await saveEntry(storage, item: first.itemID, seq: 1)
    let secondSave = try await saveEntry(storage, item: second.itemID, seq: 2)
    let epoch = UUID().recordKey
    try await receive([firstSave], epoch: epoch, storage: other)
    let unknownLast = try #require(
      try await other.removalConfirmation(for: .item(first.itemID)))
    #expect(unknownLast.clearsMealMemo && !unknownLast.canRemove)
    try await receive([secondSave], epoch: epoch, storage: other)
    let waiting = try #require(try await other.removalConfirmation(for: .meal(meal)))
    #expect(!waiting.allItemsKnown && !waiting.canRemove)
    #expect(waiting.items.map(\.id) == [second.itemID, first.itemID])
    #expect(waiting.items.first?.photos.first?.id == second.photoID)
    let oneOfTwo = try #require(try await other.removalConfirmation(for: .item(second.itemID)))
    #expect(oneOfTwo.canRemove && !oneOfTwo.clearsMealMemo)
    let request = offline(fixtureTime + 10)
    guard case .confirmationChanged = try await other.remove(waiting, request: request) else {
      Issue.record("Expected an incomplete meal to stay available for confirmation")
      return
    }
    #expect(try await removals(other).isEmpty)
    try await other.finishSyncRead(through: 2, atMs: fixtureTime + 2)
    #expect(try await other.removalConfirmation(for: .meal(meal))?.canRemove == true)

    let late = try await capture(other, at: fixtureTime + 3)
    #expect(try await take(other, late, .init(mode: .join)).mealID == meal)
    let lateSave = try await saveEntry(other, item: late.itemID, seq: 3)
    let confirmed = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    guard case .removed = try await storage.remove(confirmed, request: request) else {
      Issue.record("Expected the local meal to be removed while offline")
      return
    }
    #expect(try await storage.refreshSyncTiming(atMs: fixtureTime + 11).waitSince == fixtureTime)
    try await receive([firstSave, secondSave, lateSave], epoch: epoch, storage: storage)
    #expect(try await storage.mealSnapshot(id: meal)?.items.map(\.id) == [late.itemID])
    #expect(try await storage.openMealMemo(meal).context?.value == nil)
    guard case .noTarget = try await storage.remove(confirmed, request: request) else {
      Issue.record("Expected the repeated confirmation to ignore the late addition")
      return
    }
    var offered: Set<String> = []
    for _ in 0..<2 {
      let batches = try await storage.syncOutbound(atMs: fixtureTime + 11, excluding: offered)
      let next = try #require(batches.first?.operations.first)
      #expect(next.kind == .remove)
      offered.insert(next.op)
    }
    #expect(offered == Set(try await removals(storage).map(\.op)))
    let remaining = try await storage.syncOutbound(atMs: fixtureTime + 11, excluding: offered)
    #expect(!remaining.flatMap(\.operations).contains { $0.kind == .save })

    try await other.resetSync(epoch: UUID().recordKey)
    #expect(try await other.removalConfirmation(for: .meal(meal))?.canRemove == false)
  }

  @Test(arguments: [false, true])
  func anotherRecordedItemKeepsTheSharedPhotoUntilItsFinalReferenceIsRemoved(alternate: Bool)
    async throws
  {
    let storage = try openStorage()
    let (first, second, meal) = try await twoItems(storage)
    let original =
      if alternate { try await relocateOriginal(storage, capture: first) } else {
        try await storage.originalURL(for: first)
      }
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO item_photos (account_id, item_id, photo_id, ordinal, save_id)
          SELECT account_id, item_id, ?, 1, save_id FROM items WHERE account_id = ? AND item_id = ?
          """, arguments: [first.photoID.recordKey, owner, second.itemID.recordKey])
    }
    let shown = try #require(try await storage.removalConfirmation(for: .item(first.itemID)))
    guard
      case .removed(let firstRemoval) = try await storage.remove(
        shown, request: offline(fixtureTime + 3))
    else {
      Issue.record("Expected the first item to be removed")
      return
    }
    #expect(firstRemoval.retiredPhotos.isEmpty)
    #expect(FileManager.default.fileExists(atPath: original.path))
    let last = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    guard
      case .removed(let lastRemoval) = try await storage.remove(
        last, request: offline(fixtureTime + 4))
    else {
      Issue.record("Expected the last item to be removed")
      return
    }
    #expect(Set(lastRemoval.retiredPhotos) == [first.photoID, second.photoID])
    #expect(!FileManager.default.fileExists(atPath: original.path))
  }

  @Test func launchFinishesCleanupAfterTheBatchHasCommitted() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 478)
    let storage = database.recordStorage(ticket: ticket, build: build)
    let (first, second, meal) = try await twoItems(storage)
    let shown = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    let urls = [
      try await relocateOriginal(storage, capture: first),
      try await storage.originalURL(for: second),
    ]
    let store = try database.records(ticket: ticket, build: build)

    enum Interruption: Error, Equatable { case committed }
    #expect(throws: Interruption.committed) {
      try store.remove(shown, request: offline(fixtureTime + 5)) {
        if $0 == .afterCommit { throw Interruption.committed }
      }
    }
    #expect(try await storage.mealSnapshot(id: meal) == nil)
    #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    let recovered = try await storage.recoverOnLaunch()
    #expect(recovered.drafts.isEmpty)
    #expect(urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    #expect(try await removals(storage).count == 2)
  }

  @Test func aCancelledConfirmationDoesNotWrite() async throws {
    let storage = try openStorage()
    let (_, _, meal) = try await twoItems(storage)
    let shown = try #require(try await storage.removalConfirmation(for: .meal(meal)))
    let request = offline(fixtureTime + 5)
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await storage.remove(shown, request: request)
    }

    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await storage.removalConfirmation(for: .meal(meal)) == shown)
    #expect(try await removals(storage).isEmpty)
  }

  private func saveEntry(_ storage: RecordStorage, item: UUID, seq: Int) async throws
    -> RecordsChangesResponseEntriesItem
  {
    let body = try await storage.read { db, owner in
      try Data.fetchOne(
        db,
        sql: """
          SELECT q.body FROM outbox q JOIN outbox_items i USING (account_id, op)
          WHERE q.account_id = ? AND q.kind = 'save' AND i.item_id = ?
          """, arguments: [owner, item.recordKey])
    }
    let bytes = try #require(body)
    let save = try APICodec.decoder().decode(SaveRecordBody.self, from: bytes)
    return .init(
      seq: seq, op: save.op, kind: save.kind, body: String(decoding: bytes, as: UTF8.self),
      digest: OriginalPhoto.digest(bytes))
  }

  private func receive(
    _ entries: [RecordsChangesResponseEntriesItem], epoch: String, storage: RecordStorage
  ) async throws {
    let high = try #require(entries.last?.seq)
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: high, entries: entries, more: false),
      through: high)
  }

  private func capture(_ storage: RecordStorage, at time: Int64) async throws -> CaptureContext {
    let id = try await storage.read { db, _ in
      try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1")
    }
    let installation = try #require(id.flatMap(UUID.init(uuidString:)))
    return try .init(
      itemID: rid(time), photoID: rid(time), atMs: time, offsetMinutes: 540,
      timeZone: nil, position: nil, appVersion: "1", build: 478, installID: installation)
  }

  private func twoItems(_ storage: RecordStorage) async throws -> (
    CaptureContext, CaptureContext, UUID
  ) {
    let first = try await capture(storage, at: fixtureTime)
    let meal = try await take(storage, first).mealID
    let second = try await capture(storage, at: fixtureTime + 1)
    #expect(try await take(storage, second, .init(mode: .join)).mealID == meal)
    return (first, second, meal)
  }

  private func writeMemo(
    _ text: String, meal: UUID, storage: RecordStorage, at time: Int64 = fixtureTime + 2
  ) async throws -> Int64 {
    let opened = try await storage.openMealMemo(meal)
    var payload = RecordMealMemoDraftPayload(start: try #require(opened.context))
    payload.text = text
    #expect(
      try await storage.completeMealMemo(
        payload, expectedRevision: opened.revision, atMs: time,
        offsetMinutes: 540) == .saved)
    return try await storage.openMealMemo(meal).revision
  }

  private func removals(_ storage: RecordStorage) async throws -> [RemoveRecordBody] {
    try await storage.read { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'remove'",
        arguments: [owner]
      ).map { try APICodec.decoder().decode(RemoveRecordBody.self, from: $0) }
    }
  }

  private func offline(_ atMs: Int64, meal: UUID? = nil) -> RecordReadRequest {
    .init(nowMs: atMs, offsetMinutes: 540, online: false, mealID: meal)
  }
}
