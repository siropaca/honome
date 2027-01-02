import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordPickSaveTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private static let build = RecordBuild(version: "1", number: 1178)
  private static let bytes = jpeg()
  private static let day: Int64 = 86_400_000

  @Test(arguments: [true, false])
  func addsPhotosToCurrentOrPreviousMealUsingSeparateClocks(current: Bool) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let capture = try await localCapture(storage)
    let meal = try await take(storage, capture)
    let opened = fixtureTime + 60_000
    let snapshot = mealSnapshot(meal.mealID, current: current)
    let files = try files(database)
    let previous = try photo(1, atMs: fixtureTime - Self.day, in: files, withPosition: true)
    let within = try photo(2, atMs: fixtureTime, in: files)
    let undated = try photo(3, in: files)
    let draft = RecordPickDraftPayload(
      openedAt: opened, offsetMinutes: 540, entry: .add(to: snapshot),
      photos: [undated, within, previous])
    let revision = try await checkpoint(storage, draft)
    let completion = try await save(storage, revision: revision, atMs: opened + Self.day)
    let operations = try await picks(storage)
    #expect(
      operations.map(\.membership.mealId) == Array(repeating: meal.mealID.recordKey, count: 3))
    #expect(
      operations.allSatisfy {
        $0.membership.basis == .chosen && $0.membership.countsAsLatest == current
      })
    let bodyFor = Dictionary(uniqueKeysWithValues: operations.map { ($0.source.localId, $0) })
    let old = try #require(bodyFor[previous.libraryID])
    #expect(old.photo.at == recordDate(fixtureTime - Self.day))
    #expect(old.item.at == recordDate(current ? opened : fixtureTime))
    #expect(old.item.clockSource == (current ? .opened : .meal))
    #expect(old.location.position?.source == "photo")
    let recent = try #require(bodyFor[within.libraryID])
    #expect(recent.item.clockSource == .exif && recent.item.at == recent.photo.at)
    let unknown = try #require(bodyFor[undated.libraryID])
    #expect(
      unknown.photo.at == nil && unknown.photo.offsetMin == nil && unknown.photo.wallTime == nil)
    #expect(unknown.photo.clockSource == .unknown)
    #expect(try await storage.mealSnapshot(id: meal.mealID)?.items.first?.id == capture.itemID)
    #expect(
      completion.items.map(\.copyID)
        == (current
          ? [within.copyID, previous.copyID, undated.copyID]
          : [previous.copyID, within.copyID, undated.copyID]))
  }

  @Test func travelPageWithOneHundredPhotosKeepsShownMealsAndOriginalPaths() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    var photos: [RecordPickedPhoto] = []
    var meals: [RecordPickDraftPayload.Meal] = []
    for day in 1...5 {
      let batch = try (1...20).map {
        try photo(day * 20 + $0, atMs: fixtureTime - Int64(day) * Self.day, in: files)
      }
      photos.append(contentsOf: batch)
      meals.append(newMeal(batch.reversed()))
    }
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 540, entry: .plus, photos: photos.reversed(),
      meals: meals)
    let revision = try await checkpoint(storage, draft)
    let completed = try await save(storage, revision: revision)
    let bodies = try await picks(storage)
    #expect(completed.items.count == 100)
    #expect(Set(completed.items.map(\.mealID)).count == 5)
    #expect(Set(bodies.map(\.item.savedAt)) == [recordDate(fixtureTime)])
    #expect(bodies.filter { $0.membership.action == .new }.count == 5)
    #expect(bodies.map(\.item.at) == bodies.map(\.item.at).sorted())
    #expect(bodies.map(\.op) == bodies.map(\.op).sorted())
    let manifest = try manifests(database).read(completed.saveGroup.recordKey)
    #expect(manifest.operations.count == 100)
    #expect(Set(manifest.photos.map(\.copyID)) == Set(photos.map(\.copyID)))
    #expect(try await storage.openPickDraft().draft == nil)
    for item in completed.items {
      let url = try await storage.access { store in
        try store.read { db, _ in try store.localOriginalURL(db, photo: item.photoID.recordKey) }
      }
      #expect(url?.path == files.original(item.copyID).path)
    }
  }

  @Test func duplicateStopsWholeSaveAndReturnsOnlyTheMatchedCopy() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let otherWindow = self.storage(database)
    let files = try files(database)
    let first = try photo(1, in: files)
    let firstRevision = try await checkpoint(storage, plus([first]))
    let existing = try await save(otherWindow, revision: firstRevision)
    let prior = try #require(existing.items.first)
    var duplicate = try photo(1, in: files)
    duplicate.name = "Fixture dish"
    let unique = try photo(2, in: files)
    var draft = plus([duplicate, unique])
    draft.groups = [
      .init(
        copyIDs: [duplicate.copyID, unique.copyID], nameSourceCopyID: duplicate.copyID,
        selectedName: duplicate.name)
    ]
    let revision = try await checkpoint(storage, draft, expected: existing.revision)
    let result = try await storage.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    guard case .alreadyRecorded(let matches) = result else {
      Issue.record("Expected a duplicate result")
      return
    }
    #expect(Set(matches.keys) == [duplicate.copyID])
    #expect(matches[duplicate.copyID]?.itemID == prior.itemID)
    #expect(try await picks(storage).count == 1)
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    #expect(try manifests(database).groups() == [existing.saveGroup.recordKey])
  }

  @Test func onlyUndatedPlusPhotosThatNeedTodayStopAtFive() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let five = recordMilliseconds(try Date.ISO8601FormatStyle().parse("2027-01-02T05:00:00Z"))
    let photo = try photo(1, in: files)
    let draft = plus([photo], opened: five - 1, offset: 0)
    let revision = try await checkpoint(storage, draft)
    let result = try await storage.completePickDraft(
      expectedRevision: revision, atMs: five, offsetMinutes: 0)
    #expect(result == .dayChanged)
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    #expect(try await picks(storage).isEmpty)
    let updated = plus([photo], opened: five, offset: 0)
    let refreshed = try await checkpoint(storage, updated, expected: revision)
    _ = try await save(storage, revision: refreshed, atMs: five, offset: 0)
    let body = try #require(try await picks(storage).first)
    #expect(body.item.at == recordDate(five) && body.item.clockSource == .opened)
    #expect(body.membership.dayKey == "2027-01-02")
    #expect(body.photo.at == nil && body.photo.wallTime == nil && body.photo.offsetMin == nil)
  }

  @Test func datedAndManuallyAnchoredPhotosKeepTheShownDayAcrossFive() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let five = recordMilliseconds(try Date.ISO8601FormatStyle().parse("2027-01-02T05:00:00Z"))
    let dated = try photo(1, atMs: five - 60_000, offset: 0, in: files)
    let undated = try photo(2, in: files)
    let meal = RecordPickDraftPayload.Meal(
      destination: .new(draftID: UUID()),
      assignments: [
        .init(copyID: dated.copyID),
        .init(
          copyID: undated.copyID, placement: .manual(automaticDestination: nil),
          itemClock: .init(atMs: five - 1, offsetMinutes: 0, wallTime: nil, source: .opened)),
      ])
    let draft = RecordPickDraftPayload(
      openedAt: five - 1, offsetMinutes: 0, entry: .plus, photos: [dated, undated], meals: [meal])
    let revision = try await checkpoint(storage, draft)
    _ = try await save(storage, revision: revision, atMs: five, offset: 0)
    #expect(try await picks(storage).map(\.membership.dayKey) == ["2027-01-01", "2027-01-01"])
  }

  @Test(arguments: [true, false])
  func removedMealUsesOpeningContextOnlyForExplicitAdd(adding: Bool) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let old = try await localCapture(storage)
    let shown = try await take(
      storage, old, .init(mode: .new, selectedPlace: .home))
    let decision = try #require(try await storage.mealSnapshot(id: shown.mealID)?.place)
    guard case .decided(let place, _) = decision else {
      Issue.record("Expected a home decision")
      return
    }
    let snapshot = mealSnapshot(shown.mealID, current: false, decision: place)
    let files = try files(database)
    let pickedAt = fixtureTime - Self.day
    let selected = try photo(1, atMs: pickedAt, in: files)
    let proposed = RecordPickDraftPayload.Meal(
      destination: .recorded(snapshot), assignments: [.init(copyID: selected.copyID)])
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 540, entry: adding ? .add(to: snapshot) : .plus,
      photos: [selected], meals: [proposed])
    let revision = try await checkpoint(storage, draft)
    _ = try await storage.removeItem(old.itemID, request: req(fixtureTime + 1, sheet: shown.mealID))
    let result = try await save(storage, revision: revision, atMs: fixtureTime + 2)
    let item = try #require(result.items.first)
    let body = try #require(try await picks(storage).first)
    #expect(item.replacedRemovedMeal && item.shownMealID == shown.mealID)
    #expect((item.mealID == shown.mealID) == adding)
    #expect(body.photo.at == recordDate(pickedAt))
    #expect(body.item.at == recordDate(adding ? fixtureTime : pickedAt))
    #expect(body.membership.action == .new)
    #expect(try await storage.mealSnapshot(id: item.mealID)?.items.map(\.id) == [item.itemID])
    #expect(result.places[item.mealID]?.selection == (adding ? .home : nil))
  }

  @Test func followsMergedMealButKeepsTheMealThatWasShownInTheResult() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let first = try await localCapture(storage)
    let second = try await localCapture(storage, atMs: fixtureTime + 1_000)
    let keep = try await take(storage, first, .init(mode: .new))
    let absorb = try await take(storage, second, .init(mode: .new))
    let from = try #require(try await storage.mealSnapshot(id: keep.mealID))
    let to = try #require(try await storage.mealSnapshot(id: absorb.mealID))
    let snapshot = mealSnapshot(absorb.mealID, current: true)
    let draft = RecordPickDraftPayload(
      openedAt: fixtureTime + 2_000, offsetMinutes: 540, entry: .add(to: snapshot),
      photos: [try photo(1, in: files)])
    let revision = try await checkpoint(storage, draft)
    let merge = try await storage.commitArrangement(
      from: .init(from), action: .merge(with: .init(to), selectedPlace: nil),
      atMs: fixtureTime + 3_000)
    guard case .saved = merge else {
      Issue.record("Expected to merge the recorded meals, got \(merge)")
      return
    }
    let result = try await save(storage, revision: revision, atMs: fixtureTime + 4_000)
    let item = try #require(result.items.first)
    #expect(item.mealID == keep.mealID && item.shownMealID == absorb.mealID)
    #expect(!item.replacedRemovedMeal)
    #expect(try await storage.mealSnapshot(id: keep.mealID)?.items.count == 3)
  }

  @Test func unreadConfirmationIsBoundToTheDraftWithoutDiscardingThosePhotosOnFailure() async throws
  {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let ready = try photo(1, in: files)
    var unread = try photo(2, in: files)
    unread.state = .unread
    let draft = plus([ready, unread])
    let revision = try await checkpoint(storage, draft)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    }
    let store = try database.records(ticket: ticket, build: Self.build)
    #expect(throws: POSIXError(.ENOSPC)) {
      try store.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540,
        confirmedUnreadCopyIDs: [unread.copyID]
      ) { _ in throw POSIXError(.ENOSPC) }
    }
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    #expect(FileManager.default.fileExists(atPath: files.original(unread.copyID).path))
    let outcome = try await storage.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540,
      confirmedUnreadCopyIDs: [unread.copyID])
    guard case .saved(let result) = outcome else {
      Issue.record("Expected to save only the ready photo")
      return
    }
    #expect(result.items.map(\.copyID) == [ready.copyID])
    #expect(!FileManager.default.fileExists(atPath: files.original(unread.copyID).path))
  }

  @Test func twoWindowsConsumeTheSameRevisionOnlyOnce() async throws {
    let database = try openDatabase()
    let first = storage(database)
    let second = storage(database)
    let files = try files(database)
    let draft = plus([try photo(1, in: files)])
    let revision = try await checkpoint(first, draft)
    async let firstSave = try? first.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    async let secondSave = try? second.completePickDraft(
      expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    let results = await [firstSave, secondSave]
    #expect(results.compactMap { $0 }.count == 1)
    #expect(try await picks(first).count == 1)
    #expect(try manifests(database).groups().count == 1)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await second.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime + 1, offsetMinutes: 540)
    }
  }

  @Test(arguments: [
    "meals", "items", "photos", "item_photos", "memberships", "item_locations",
    "photo_sources", "local_photos", "outbox", "outbox_items", "pick_drafts",
    "local_photos.save_group", "outbox.save_group",
  ])
  func errorAtEveryWriteRollsBackTheWholeDraft(table: String) async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let draft = plus([try photo(1, in: files), try photo(2, in: files)])
    let revision = try await checkpoint(storage, draft)
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    let usage = RecordEditUsageConsent(
      recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil)
    let target = table.split(separator: ".", maxSplits: 1)
    let write = target.count == 2 ? "UPDATE OF \(target[1])" : "INSERT"
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TRIGGER fail_pick BEFORE \(write) ON \(target[0]) BEGIN
            SELECT RAISE(ABORT, 'fixture');
          END;
          """)
    }
    await #expect(throws: DatabaseError.self) {
      try await storage.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540, usage: usage)
    }
    try await expectUnchanged(storage, database: database, draft: draft)
    try await storage.write { db, _ in try db.execute(sql: "DROP TRIGGER fail_pick") }
    _ = try await save(storage, revision: revision, usage: usage)
    try await storage.read { (db, _) throws -> Void in
      #expect(try String.fetchAll(db, sql: "SELECT name FROM usage_events") == ["pickSave"])
      #expect(try String.fetchOne(db, sql: "SELECT detail FROM usage_events") == nil)
    }
  }

  @Test func usageFailureDoesNotBlockTheSave() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let revision = try await checkpoint(storage, plus([try photo(1, in: files)]))
    try await storage.updateUsageConsent(
      recorder: "fixture", revision: 1, granted: true, discard: false)
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TRIGGER fail_usage BEFORE INSERT ON usage_events BEGIN
            SELECT RAISE(ABORT, 'fixture');
          END;
          """)
    }
    _ = try await save(
      storage, revision: revision,
      usage: .init(recorder: "fixture", revision: 1, wall: fixtureTime, uptimeMs: nil))
    try await storage.read { (db, _) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM items") == 1)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM usage_events") == 0)
    }
  }

  @Test func fileFailureAndFailureAfterPublishingKeepTheDraft() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let draft = plus([try photo(1, in: files), try photo(2, in: files)])
    let revision = try await checkpoint(storage, draft)
    let directory = try manifests(database).directory
    try DurableRecordFiles.directory(directory.deletingLastPathComponent())
    try Data().write(to: directory)
    await #expect(throws: (any Error).self) {
      try await storage.completePickDraft(
        expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
    }
    try DurableRecordFiles.remove(directory)
    try await expectUnchanged(storage, database: database, draft: draft)
    let store = try database.records(ticket: ticket, build: Self.build)
    #expect(throws: POSIXError(.ENOSPC)) {
      try store.completePickDraft(expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540)
      { point in
        if point == .afterSaveFile { throw POSIXError(.ENOSPC) }
      }
    }
    try await expectUnchanged(storage, database: database, draft: draft)
    _ = try await save(storage, revision: revision)
  }

  @Test func launchRebuildsMissingAndStaleFilesAndDropsConfirmedSave() async throws {
    let database = try openDatabase()
    let first = storage(database)
    let files = try files(database)
    let revision = try await checkpoint(first, plus([try photo(1, in: files)]))
    let completed = try await save(first, revision: revision)
    let fileset = try manifests(database)
    let group = completed.saveGroup.recordKey
    let original = try fileset.read(group)
    try DurableRecordFiles.remove(fileset.file(group))
    _ = try await storage(database).recoverOnLaunch()
    #expect(try fileset.read(group) == original)

    try await first.write { db, _ in try db.execute(sql: "DELETE FROM outbox") }
    _ = try await storage(database).recoverOnLaunch()
    #expect(try fileset.read(group).operations.isEmpty)
    #expect(try fileset.read(group).photos == original.photos)

    try await first.write { db, owner in
      try db.execute(
        sql: "UPDATE sync_state SET epoch = 'fixture', initial_done = 1 WHERE account_id = ?",
        arguments: [owner])
      try db.execute(sql: "UPDATE local_photos SET needs_upload = 0, confirmed_epoch = 'fixture'")
    }
    _ = try await storage(database).recoverOnLaunch()
    #expect(try fileset.groups().isEmpty)
    #expect(FileManager.default.fileExists(atPath: files.original(completed.items[0].copyID).path))
  }

  @Test func cleanupHonorsRecoveryFilesAndFailsClosedForUnreadableFiles() async throws {
    let database = try openDatabase()
    let first = storage(database)
    let files = try files(database)
    let kept = try photo(1, in: files)
    let revision = try await checkpoint(first, plus([kept]))
    let completed = try await save(first, revision: revision)
    let orphan = try photo(2, in: files)
    try await first.write { db, _ in
      try db.execute(sql: "DELETE FROM outbox")
      try db.execute(sql: "DELETE FROM local_photos")
      try db.execute(sql: "UPDATE install SET install_id = ?", arguments: [UUID().recordKey])
    }
    let second = storage(database)
    try await second.pruneUnreferencedPickedPhotos()
    _ = try await second.recoverOnLaunch()
    #expect(FileManager.default.fileExists(atPath: files.original(kept.copyID).path))
    #expect(!FileManager.default.fileExists(atPath: files.original(orphan.copyID).path))

    let uncertain = try photo(3, in: files)
    let file = try manifests(database).file(completed.saveGroup.recordKey)
    try Data([0]).write(to: file)
    _ = try await storage(database).recoverOnLaunch()
    #expect(FileManager.default.fileExists(atPath: files.original(uncertain.copyID).path))
    #expect(FileManager.default.fileExists(atPath: files.original(kept.copyID).path))
    #expect(try Data(contentsOf: file) == Data([0]))
  }

  @Test func rewritingTheSaveFileOmitsOriginalsAlreadyMarkedForCleanup() async throws {
    let database = try openDatabase()
    let storage = storage(database)
    let files = try files(database)
    let revision = try await checkpoint(
      storage, plus([try photo(1, in: files), try photo(2, in: files)]))
    let saved = try await save(storage, revision: revision)
    let group = saved.saveGroup.recordKey
    let removed = saved.items[0]
    let surviving = saved.items[1]
    let store = try database.records(ticket: ticket, build: Self.build)
    try store.write { db, owner in
      try db.execute(
        sql: "DELETE FROM item_photos WHERE account_id = ? AND item_id = ?",
        arguments: [owner, removed.itemID.recordKey])
      _ = try store.retireLocalPhoto(db, key: removed.photoID.recordKey)
      try store.dropItemWork(db, item: removed.itemID.recordKey, inFlight: false, atMs: fixtureTime)
      try store.writeSaveFile(db, saveGroup: group)
    }
    let value = try manifests(database).read(group)
    #expect(value.photos.map(\.photoID) == [surviving.photoID])
    #expect(value.operations.count == 1)
  }

  #if os(macOS)
    @Test(arguments: [PickSavePoint.afterSaveFile, .afterCommit])
    func processDeathLeavesTheDraftOrCompleteSave(point: PickSavePoint) async throws {
      let database = try openDatabase()
      let root = try #require(database.recordsFolder)
      let folder = root.deletingLastPathComponent()
      let files = try files(database)
      let draft = plus([try photo(1, in: files), try photo(2, in: files)])
      let revision = try await checkpoint(storage(database), draft)
      try database.queue.close()
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [folder = folder as URL, revision = revision as Int64, point] in
        let db = try Self.reopen(folder)
        let store = try db.records(ticket: ticket, build: Self.build)
        _ = try store.completePickDraft(
          expectedRevision: revision, atMs: fixtureTime, offsetMinutes: 540
        ) { reached in
          if reached == point {
            kill(getpid(), SIGKILL)
            while true { pause() }
          }
        }
      }
      let reopened = try Self.reopen(folder)
      let recovered = storage(reopened)
      _ = try await recovered.recoverOnLaunch()
      if point == .afterCommit {
        #expect(try await recovered.openPickDraft().draft == nil)
        #expect(try await picks(recovered).count == 2)
        #expect(try manifests(reopened).groups().count == 1)
      } else {
        try await expectUnchanged(recovered, database: reopened, draft: draft)
      }
      for photo in draft.photos {
        #expect(FileManager.default.fileExists(atPath: files.original(photo.copyID).path))
      }
    }

    private static func reopen(_ folder: URL) throws -> SQLiteAccountDatabase {
      guard case .ready(let account) = try SQLiteAccountFiles(folder: folder).openExisting() else {
        throw RecordStoreError.unavailable
      }
      return try #require(account as? SQLiteAccountDatabase)
    }
  #endif

  private func storage(_ database: SQLiteAccountDatabase) -> RecordStorage {
    database.recordStorage(ticket: ticket, build: Self.build)
  }

  private func localCapture(_ storage: RecordStorage, atMs: Int64 = fixtureTime) async throws
    -> CaptureContext
  {
    let install = try #require(try await storage.recordInstallID())
    return try .init(
      itemID: rid(atMs), photoID: rid(atMs), atMs: atMs, offsetMinutes: 540, timeZone: nil,
      position: nil, appVersion: "1", build: 1178, installID: install)
  }

  private func files(_ database: SQLiteAccountDatabase) throws -> PickedPhotoFiles {
    try .init(root: #require(database.recordsFolder), owner: owner)
  }

  private func manifests(_ database: SQLiteAccountDatabase) throws -> RecordSaveFiles {
    try .init(root: #require(database.recordsFolder), owner: owner.recordKey)
  }

  private func photo(
    _ number: Int, atMs: Int64? = nil, offset: Int = 540, in files: PickedPhotoFiles,
    withPosition: Bool = false
  ) throws -> RecordPickedPhoto {
    let copy = UUID()
    let bytes = Self.bytes + Data(String(number).utf8)
    let digest = OriginalPhoto.digest(bytes)
    try DurableRecordFiles.directory(files.directory)
    try bytes.write(to: files.original(copy))
    let wall = atMs.map {
      String(recordDate($0 + Int64(offset) * 60_000).ISO8601Format().dropLast())
    }
    let position: CapturePosition? =
      withPosition
      ? .init(
        point: .init(lat: 1, lon: 2, accuracyM: nil), measuredAtMs: nil, source: .photo,
        reduced: false)
      : nil
    return .init(
      copyID: copy, libraryID: "fixture-\(number)", selectionNumber: number,
      selectedTimeZone: "GMT",
      state: .ready(
        .init(
          original: .init(
            sha256: digest, byteCount: bytes.count, mediaType: "image/jpeg", pixelWidth: 8,
            pixelHeight: 6, orientation: 1),
          originalSHA256: digest, originalType: "image/jpeg", atMs: atMs,
          offsetMinutes: atMs == nil ? nil : offset, wallTime: wall, position: position)))
  }

  private func newMeal(_ photos: [RecordPickedPhoto]) -> RecordPickDraftPayload.Meal {
    .init(destination: .new(draftID: UUID()), assignments: photos.map { .init(copyID: $0.copyID) })
  }

  private func plus(
    _ photos: [RecordPickedPhoto], opened: Int64 = fixtureTime, offset: Int = 540
  ) -> RecordPickDraftPayload {
    .init(
      openedAt: opened, offsetMinutes: offset, entry: .plus, photos: photos,
      meals: [newMeal(photos)])
  }

  private func mealSnapshot(
    _ id: UUID, current: Bool, decision: PlaceRecordBodyDecision? = nil
  ) -> RecordWriteMealSnapshot {
    .init(
      mealID: id, startedAt: fixtureTime, startedOffsetMinutes: 540,
      lastAt: fixtureTime, lastOffsetMinutes: 540, wasCurrent: current,
      decision: decision, shop: nil)
  }

  private func checkpoint(
    _ storage: RecordStorage, _ draft: RecordPickDraftPayload, expected: Int64 = 0
  ) async throws -> Int64 {
    try await storage.updatePickDraft(draft, expectedRevision: expected, updatedAt: draft.openedAt)
  }

  private func save(
    _ storage: RecordStorage, revision: Int64, atMs: Int64 = fixtureTime, offset: Int = 540,
    usage: RecordEditUsageConsent? = nil
  ) async throws -> RecordPickCompletion {
    let result = try await storage.completePickDraft(
      expectedRevision: revision, atMs: atMs, offsetMinutes: offset, usage: usage)
    guard case .saved(let completion) = result else {
      Issue.record("Expected a saved draft, got \(result)")
      throw RecordStoreError.invalidSave
    }
    return completion
  }

  private func picks(_ storage: RecordStorage) async throws -> [PickRecordBody] {
    try await storage.read { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'pick' ORDER BY rowid",
        arguments: [owner]
      ).map { try APICodec.decoder().decode(PickRecordBody.self, from: $0) }
    }
  }

  private func expectUnchanged(
    _ storage: RecordStorage, database: SQLiteAccountDatabase, draft: RecordPickDraftPayload
  ) async throws {
    #expect(try await storage.openPickDraft().draft?.payload == draft)
    try await storage.read { (db, _) throws -> Void in
      for table in [
        "meals", "items", "photos", "item_photos", "memberships", "item_locations",
        "photo_sources", "local_photos", "outbox", "outbox_items", "usage_events",
      ] {
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") == 0)
      }
    }
    #expect(try manifests(database).groups().isEmpty)
  }
}
