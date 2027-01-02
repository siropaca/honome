import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import Testing

@testable import HONOMEStore

struct RecordWriteDraftTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func v8MigrationKeepsProtectedPhotoAndAddsOnlyTheWritingSlot() async throws {
    let files = SQLiteAccountFiles(folder: workspace.directory)
    try FileManager.default.createDirectory(at: files.folder, withIntermediateDirectories: true)
    let queue = try SQLiteAccountDatabase.connect(path: files.file.path)
    let account = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime))
    _ = try SQLiteAccountDatabase.make(
      queue: queue, build: 1129, at: recordDate(fixtureTime), restoring: account, through: "v8")
    let legacy = SQLiteAccountDatabase(queue: queue, recordsFolder: files.recordsDirectory)
    let storage = legacy.recordStorage(ticket: ticket, build: .init(version: "1", number: 1129))
    let capture = try cap()
    let draft = try await storage.protect(jpeg(), capture: capture)
    let before = try queue.read(schema)
    #expect(before["write_drafts"] == nil)
    try SQLiteAccountDatabase.migrate(queue, through: "v9")
    let after = try queue.read(schema)
    #expect(after["write_drafts"] != nil)
    #expect(after.filter { $0.key != "write_drafts" } == before)
    try queue.close()

    guard case .ready(let reopened) = try files.openExisting(),
      let db = reopened as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    let current = db.recordStorage(ticket: ticket, build: .init(version: "1", number: 1130))
    #expect(try await current.locationJobs(atMs: fixtureTime).map(\.itemID) == [capture.itemID])
    #expect(
      try await current.resumeRecordSelection(itemID: capture.itemID).capture == draft.capture)
    #expect(try await current.openWriteDraft().revision == 0)
    let opened = fixtureTime + 1
    let measurement = try await current.beginWriteDraftLocation(
      openedAt: opened, expectedRevision: 0)
    let input = RecordWriteDraftPayload(
      openedAt: opened, offsetMinutes: 540, entry: .plus(currentMeal: nil),
      items: [.init(name: "Fixture")], mealChoice: .new, measurementItemID: measurement)
    let revision = try await current.updateWriteDraft(input, expectedRevision: 0, updatedAt: opened)
    let saved = try await current.completeWriteDraft(expectedRevision: revision, atMs: opened + 1)
    #expect(saved.itemID == measurement)
    #expect(try await current.openWriteDraft().draft == nil)
    #expect(
      try await current.resumeRecordSelection(itemID: capture.itemID).capture == draft.capture)
  }

  @Test func blankNameClearsOnlyThePayloadAndGuardsAgainstLateWrites() async throws {
    let storage = try openStorage()
    let input = payload("fixture name")
    let revision = try await storage.updateWriteDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await storage.openWriteDraft().draft?.payload == input)
    #expect(try await storage.recordSignOutSummary() == .init(unsentCount: 0, hasDraft: true))
    #expect(try await storage.syncStatus().hasDraft)

    let cleared = try await storage.updateWriteDraft(
      payload(" \t\r\n\u{3000}\u{FEFF}"), expectedRevision: revision, updatedAt: fixtureTime)
    let opening = try await storage.openWriteDraft()
    #expect(opening.draft == nil && opening.revision == cleared && cleared > revision)
    #expect(try await storage.recordDraftRecoveryOrder().isEmpty)
    #expect(try await !storage.recordSignOutSummary().hasDraft)
    #expect(try await !storage.syncStatus().hasDraft)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.updateWriteDraft(input, expectedRevision: revision, updatedAt: fixtureTime)
    }
  }

  @Test func unreadableVersionIsDiscardedOnceAndRetiresItsRevision() async throws {
    let storage = try openStorage()
    let input = payload("fixture name")
    let revision = try await storage.updateWriteDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    try await storage.write { db, owner in
      let unreadable = Data(#"{"version":2,"payload":{}}"#.utf8)
      try db.execute(
        sql: "UPDATE write_drafts SET payload = ? WHERE account_id = ?",
        arguments: [unreadable, owner])
    }

    #expect(try await storage.recordDraftRecoveryOrder() == [.write(revision: revision)])
    await #expect(throws: RecordEditError.unreadableDraft) {
      try await storage.updateWriteDraft(input, expectedRevision: revision, updatedAt: fixtureTime)
    }
    let first = try await storage.openWriteDraft(expectedRevision: revision)
    #expect(first.discardedUnreadable && first.draft == nil && first.revision > revision)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.openWriteDraft(expectedRevision: revision)
    }
    let later = try await storage.openWriteDraft()
    #expect(!later.discardedUnreadable && later.draft == nil && later.revision == first.revision)
    #expect(try await storage.recordDraftRecoveryOrder().isEmpty)
  }

  @Test func recoveryRekeysTheWindowBeforeItCanDeliverLocation() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 1130)
    let original = database.recordStorage(ticket: ticket, build: build)
    let oldID = try await original.beginWriteDraftLocation(
      openedAt: fixtureTime, expectedRevision: 0)
    let input = payload("fixture name", itemID: oldID)
    let revision = try await original.updateWriteDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await original.openWriteDraft().draft?.payload.measurementItemID == oldID)
    #expect(try await original.locationJobs(atMs: fixtureTime).map(\.itemID) == [oldID])

    let relaunched = database.recordStorage(ticket: ticket, build: build)
    _ = try await relaunched.recoverOnLaunch()
    #expect(try await relaunched.locationJobs(atMs: fixtureTime).map(\.itemID) == [oldID])
    _ = try await relaunched.recoverDraftsForPresentation()
    let job = try #require(try await relaunched.locationJobs(atMs: fixtureTime).first)
    #expect(job.itemID != oldID)
    let recovered = try #require(try await relaunched.openWriteDraft().draft)
    #expect(recovered.payload.measurementItemID == job.itemID)
    #expect(recovered.revision > revision && recovered.updatedAt == fixtureTime)
    _ = try await relaunched.recoverDraftsForPresentation()
    #expect(try await relaunched.locationJobs(atMs: fixtureTime).map(\.itemID) == [job.itemID])

    let now = recordDate(fixtureTime + 10)
    let fix = try #require(CaptureLocation(latitude: 1, longitude: 2, accuracy: 5, measuredAt: now))
    var window = job.window
    window.resume(at: recordDate(fixtureTime))
    window.offer(fix, receivedAt: now)
    window.beginResolving(at: now)
    #expect(try await relaunched.checkpointLocation(itemID: job.itemID, window: window) == .applied)
    #expect(
      try await relaunched.finishLocation(itemID: oldID, status: .denied, atMs: fixtureTime + 11)
        != .applied)
    #expect(
      try await relaunched.finishLocation(
        itemID: job.itemID, status: .located(fix, nil), atMs: fixtureTime + 11) == .applied)
    var typedBeforeFix = recovered.payload
    typedBeforeFix.items[0].name = "fixture edited"
    let next = try await relaunched.updateWriteDraft(
      typedBeforeFix, expectedRevision: recovered.revision, updatedAt: fixtureTime + 12)
    let final = try #require(try await relaunched.openWriteDraft().draft)
    #expect(final.revision == next && final.payload.items == typedBeforeFix.items)
    #expect(final.payload.locationFix?.position == fix.recordPosition)
    #expect(try await relaunched.locationJobs(atMs: fixtureTime + 13).isEmpty)
  }

  @Test func locationCanFinishBeforeTypingOrWhileTheNameIsBlank() async throws {
    let storage = try openStorage()
    let id = try await storage.beginWriteDraftLocation(openedAt: fixtureTime, expectedRevision: 0)
    #expect(try await storage.openWriteDraft().draft == nil)
    #expect(try await !storage.recordSignOutSummary().hasDraft)
    #expect(
      try await storage.read { db, _ in
        try Int.fetchOne(db, sql: "SELECT count(*) FROM pending_fixes")
      } == 1)
    #expect(
      try await storage.finishLocation(itemID: id, status: .denied, atMs: fixtureTime + 1)
        == .applied)
    let input = payload("fixture name", itemID: id)
    let revision = try await storage.updateWriteDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime + 2)
    #expect(try await storage.openWriteDraft().draft?.payload.locationFix?.state == .denied)
    let cleared = try await storage.updateWriteDraft(
      payload("", itemID: id), expectedRevision: revision, updatedAt: fixtureTime + 3)
    #expect(try await storage.openWriteDraft().draft == nil)
    let retyped = try await storage.updateWriteDraft(
      input, expectedRevision: cleared, updatedAt: fixtureTime + 4)
    #expect(try await storage.openWriteDraft().draft?.payload.locationFix?.state == .denied)
    try await storage.discardWriteDraft(expectedRevision: retyped, atMs: fixtureTime + 5)
    #expect(try await storage.openWriteDraft().draft == nil)
    #expect(
      try await storage.beginWriteDraftLocation(
        openedAt: fixtureTime + 6, expectedRevision: retyped + 1)
        != id)
  }

  @Test func recoveryDropsAnAbandonedBlankWindow() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 1130)
    let original = database.recordStorage(ticket: ticket, build: build)
    _ = try await original.beginWriteDraftLocation(openedAt: fixtureTime, expectedRevision: 0)
    let relaunched = database.recordStorage(ticket: ticket, build: build)
    _ = try await relaunched.recoverDraftsForPresentation()
    #expect(try await relaunched.openWriteDraft().draft == nil)
    #expect(
      try await relaunched.read { db, _ in
        try Int.fetchOne(db, sql: "SELECT count(*) FROM pending_fixes")
      } == 0)
  }

  @Test func reopeningAClosedBlankEditorReleasesItsOldMeasurement() async throws {
    let storage = try openStorage()
    let opening = try await storage.openWriteDraft()
    let old = try await storage.beginWriteDraftLocation(
      openedAt: fixtureTime, expectedRevision: opening.revision)
    await storage.closeWriteDraft()

    let reopened = try await storage.openWriteDraft()
    #expect(reopened.draft == nil)
    let new = try await storage.beginWriteDraftLocation(
      openedAt: fixtureTime + 1, expectedRevision: reopened.revision)
    #expect(new != old)
    #expect(try await storage.locationJobs(atMs: fixtureTime + 1, itemID: old).isEmpty)
  }

  @Test func recoversInputAcrossEditorsByLatestUpdateAfterPhotoRecovery() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let pendingPhoto = try cap(fixtureTime + 1)
    _ = try await storage.protect(jpeg(), capture: pendingPhoto)
    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    edit.name = "fixture edit"
    var memo = try RecordMealMemoDraftPayload(
      start: #require(try await storage.openMealMemo(saved.mealID).context))
    memo.text = "fixture memo"  // check-literals: allow test input

    let itemRevision = try await storage.updateItemEditDraft(
      edit, expectedRevision: 0, updatedAt: fixtureTime)
    let writeRevision = try await storage.updateWriteDraft(
      payload("fixture draft"), expectedRevision: 0, updatedAt: fixtureTime)
    let memoRevision = try await storage.writeMealMemoDraft(
      memo, expectedRevision: 0, updatedAt: fixtureTime)
    let recovery = try await storage.recoverDraftsForPresentation()
    #expect(recovery.drafts.map(\.capture.context.itemID) == [pendingPhoto.itemID])
    #expect(
      try await storage.recordDraftRecoveryOrder() == [
        .card(.init(target: .mealMemo(saved.mealID), revision: memoRevision)),
        .write(revision: writeRevision),
        .card(.init(target: .item(capture.itemID), revision: itemRevision)),
      ])
  }

  @Test func chosenShopKeepsItsPositionWhileTheDraftRefersToIt() async throws {
    let storage = try openStorage()
    let shop = try rid()
    let createOp = try rid()
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO shops VALUES (?,?,?,?,?,NULL,1,2,5,?,'device',0)",
        arguments: [
          owner, shop.recordKey, "fixture shop", fixtureTime, createOp.recordKey, fixtureTime,
        ])
    }

    var selected = payload("fixture name")
    selected.selectedPlace = .shop(shop)
    let revision = try await storage.updateWriteDraft(
      selected, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await pruneAndGetShopLatitude(storage, shop) == 1)
    try await storage.discardWriteDraft(expectedRevision: revision, atMs: fixtureTime + 1)
    #expect(try await pruneAndGetShopLatitude(storage, shop) == nil)
  }

  @Test func logOutLeavesDraftAvailableOnlyForTheSameAccount() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 1130)
    let storage = database.recordStorage(ticket: ticket, build: build)
    let input = payload("fixture name")
    _ = try await storage.updateWriteDraft(input, expectedRevision: 0, updatedAt: fixtureTime)

    try database.saveSignOut(generation: 2, at: recordDate(fixtureTime + 1))
    await #expect(throws: RecordStoreError.wrongSession) { try await storage.openWriteDraft() }
    let other = SessionTicket(accountId: UUID().recordKey, sessionId: "other", generation: 3)
    try database.saveSignIn(.init(ticket: other, subject: "other", email: "", signedInAt: .now))
    let visitor = database.recordStorage(ticket: other, build: build)
    #expect(try await visitor.openWriteDraft().draft == nil)
    #expect(try await !visitor.recordSignOutSummary().hasDraft)
    try database.saveSignOut(generation: 4, at: .now)
    let returning = SessionTicket(
      accountId: ticket.accountId, sessionId: "returning", generation: 5)
    try database.saveSignIn(
      .init(ticket: returning, subject: "fixture", email: "", signedInAt: .now))
    #expect(
      try await database.recordStorage(ticket: returning, build: build).openWriteDraft().draft?
        .payload == input)
  }

  @Test func clearingInAFailedCommitLeavesTheInputAvailable() async throws {
    let storage = try openStorage()
    let input = payload("fixture name")
    let revision = try await storage.updateWriteDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    await #expect(throws: RecordStoreError.invalidSave) {
      try await storage.access { store in
        try store.write { db, _ in
          #expect(try store.writeDraftForCommit(db, expectedRevision: revision).payload == input)
          _ = try store.invalidateWriteDraft(db, expectedRevision: revision, atMs: fixtureTime)
          throw RecordStoreError.invalidSave
        }
      }
    }
    #expect(try await storage.openWriteDraft(expectedRevision: revision).draft?.payload == input)
  }

  @MainActor
  @Test func draftQueueWritesOnlyTheLatestWaitingInput() async {
    let queue = RecordDraftWriteQueue<Int>()
    let (started, start) = AsyncStream<Void>.makeStream()
    let (unblock, release) = AsyncStream<Void>.makeStream()
    var writes: [Int] = []
    func write(_ input: Int) async {
      writes.append(input)
      guard input == 1 else { return }
      start.yield(())
      var iterator = unblock.makeAsyncIterator()
      _ = await iterator.next()
    }

    queue.submit(1, write: write)
    var iterator = started.makeAsyncIterator()
    _ = await iterator.next()
    queue.submit(2, write: write)
    queue.submit(3, write: write)
    release.yield(())
    await queue.flush()
    #expect(writes == [1, 3])
  }

  private func schema(_ db: Database) throws -> [String: String] {
    try Dictionary(
      uniqueKeysWithValues: Row.fetchAll(
        db, sql: "SELECT name, sql FROM sqlite_schema WHERE sql IS NOT NULL"
      ).map { ($0["name"] as String, $0["sql"] as String) })
  }

  private func payload(_ name: String, itemID: UUID? = nil) -> RecordWriteDraftPayload {
    .init(
      openedAt: fixtureTime, offsetMinutes: 540, entry: .plus(currentMeal: nil),
      items: [.init(name: name)], mealChoice: .new, field: .name(itemIndex: 0),
      measurementItemID: itemID)
  }

  private func pruneAndGetShopLatitude(_ storage: RecordStorage, _ shop: UUID) async throws
    -> Double?
  {
    try await storage.access { store in
      try store.write { db, owner in
        try store.pruneUnusedPlaces(db)
        return try Double.fetchOne(
          db, sql: "SELECT lat FROM shops WHERE account_id = ? AND shop_id = ?",
          arguments: [owner, shop.recordKey])
      }
    }
  }
}
