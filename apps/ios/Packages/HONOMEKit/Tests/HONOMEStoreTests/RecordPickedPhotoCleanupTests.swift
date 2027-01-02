import Foundation
import GRDB
import HONOMEDomain
import Synchronization
import Testing

@testable import HONOMEStore

struct RecordPickedPhotoCleanupTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let build = RecordBuild(version: "1", number: 1178)

  @Test func launchKeepsPageCardAndUnconfirmedSavedCopies() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let files = try pickedFiles(database)
    let page = photo()
    let card = photo()
    let capture = try cap()
    _ = try await take(storage, capture)
    let savedFile = try await relocateOriginal(storage, capture: capture)
    let saved = try #require(PickedPhotoFiles.Entry.identify(savedFile)?.id)
    #expect(saved != capture.photoID)
    _ = try await storage.updatePickDraft(draft(page), expectedRevision: 0, updatedAt: fixtureTime)
    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    edit.photo = card
    _ = try await storage.writeItemEditDraft(edit, expectedRevision: 0, updatedAt: fixtureTime)

    let pageFiles = try seedCopy(page.copyID, in: files)
    let cardFiles = try seedCopy(card.copyID, in: files)
    try Data([0]).write(to: files.thumbnail(saved))
    let orphan = try seedCopy(UUID(), in: files)
    let pending = try seedPending(in: files)
    let other = files.directory.appending(path: "unknown.original")
    try Data([0]).write(to: other)

    _ = try await storage.recoverOnLaunch()
    expectFiles(pageFiles + cardFiles + [savedFile, files.thumbnail(saved), other], remain: true)
    expectFiles(orphan + [pending], remain: false)
  }

  @Test func selectionChangesAndDiscardSweepCommittedDrafts() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let files = try pickedFiles(database)
    let first = photo()
    let second = photo()
    let firstFiles = try seedCopy(first.copyID, in: files)
    let secondFiles = try seedCopy(second.copyID, in: files)
    let capture = try cap()
    _ = try await take(storage, capture)
    var card = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    card.photo = first
    let cardRevision = try await storage.updateItemEditDraft(
      card, expectedRevision: 0, updatedAt: fixtureTime)
    let firstRevision = try await storage.updatePickDraft(
      draft(first), expectedRevision: 0, updatedAt: fixtureTime)
    let nextRevision = try await storage.updatePickDraft(
      draft(second), expectedRevision: firstRevision, updatedAt: fixtureTime)
    expectFiles(firstFiles + secondFiles, remain: true)

    card.photo = second
    let replaced = try await storage.updateItemEditDraft(
      card, expectedRevision: cardRevision, updatedAt: fixtureTime)
    expectFiles(firstFiles, remain: false)
    expectFiles(secondFiles, remain: true)
    try await storage.discardPickDraft(expectedRevision: nextRevision)
    expectFiles(secondFiles, remain: true)
    try await storage.discardItemEditDraft(capture.itemID, expectedRevision: replaced)
    expectFiles(secondFiles, remain: false)
  }

  @Test(arguments: [RecordDraftTable.pick, .itemEdit])
  func unreadableActiveDraftBlocksSweep(_ table: RecordDraftTable) async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let files = try pickedFiles(database)
    let copies = try seedCopy(UUID(), in: files)
    let pending = try seedPending(in: files)
    let bytes = Data([0])
    try await storage.write { db, key in
      switch table {
      case .pick:
        try db.execute(
          sql:
            "INSERT INTO pick_drafts (account_id, revision, updated_at, payload) VALUES (?,?,?,?)",
          arguments: [key, 1, fixtureTime, bytes])
      case .itemEdit:
        try db.execute(
          sql: """
            INSERT INTO edit_drafts (account_id, item_id, meal_id, revision, updated_at, payload)
            VALUES (?,?,?,?,?,?)
            """, arguments: [key, UUID().recordKey, UUID().recordKey, 1, fixtureTime, bytes])
      default:
        Issue.record("Expected a photo draft table")
      }
    }
    try await storage.pruneUnreferencedPickedPhotos()
    expectFiles(copies + [pending], remain: true)
    if table == .pick {
      let opened = try await storage.openPickDraft()
      _ = try await storage.updatePickDraft(
        draft(photo()), expectedRevision: opened.revision, updatedAt: fixtureTime)
      try await storage.pruneUnreferencedPickedPhotos()
      expectFiles(copies + [pending], remain: true)
    }
  }

  @Test func otherOwnersUseTheirOwnReferencesAndUnknownOwnersAreLeftAlone() async throws {
    let database = try openDatabase()
    let first = database.recordStorage(ticket: ticket, build: build)
    let photo = photo()
    _ = try await first.updatePickDraft(draft(photo), expectedRevision: 0, updatedAt: fixtureTime)
    let firstFiles = try pickedFiles(database)
    let retained = try seedCopy(photo.copyID, in: firstFiles)
    let abandoned = try seedCopy(UUID(), in: firstFiles)
    let unknownFiles = try pickedFiles(database, owner: UUID())
    let unknown = try seedCopy(UUID(), in: unknownFiles)

    try database.saveSignOut(generation: 2, at: .now)
    let otherID = UUID()
    let other = SessionTicket(accountId: otherID.recordKey, sessionId: "other", generation: 3)
    try database.saveSignIn(.init(ticket: other, subject: "fixture", email: "", signedInAt: .now))
    let otherFiles = try pickedFiles(database, owner: otherID)
    let sameID = try seedCopy(photo.copyID, in: otherFiles)
    let current = database.recordStorage(ticket: other, build: build)

    try await current.pruneUnreferencedPickedPhotos()
    expectFiles(retained + unknown, remain: true)
    expectFiles(abandoned + sameID, remain: false)
  }

  @Test func aDraftAddedAfterDiscoveryIsProtectedByTheFinalRead() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let files = try pickedFiles(database)
    let selected = photo()
    let copies = try seedCopy(selected.copyID, in: files)
    let orphan = try seedCopy(UUID(), in: files)
    let payload = try JSONEncoder().encode(StoredPickDraft(payload: draft(selected)))
    try await storage.pruneUnreferencedPickedPhotos {
      let otherStore = try database.records(ticket: ticket)
      try otherStore.write { db, key in
        try db.execute(
          sql:
            "INSERT INTO pick_drafts (account_id, revision, updated_at, payload) VALUES (?,?,?,?)",
          arguments: [key, 1, fixtureTime, payload])
      }
    }
    expectFiles(copies, remain: true)
    expectFiles(orphan, remain: false)
  }

  @Test func databaseReadFailureAfterDiscoveryLeavesEveryFile() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let files = try pickedFiles(database)
    let copies = try seedCopy(UUID(), in: files)
    let pending = try seedPending(in: files)
    await #expect(throws: DatabaseError.self) {
      try await storage.pruneUnreferencedPickedPhotos {
        try database.queue.write { db in try db.drop(table: "local_photos") }
      }
    }
    expectFiles(copies + [pending], remain: true)
    try database.queue.close()
    await #expect(throws: DatabaseError.self) {
      try await storage.pruneUnreferencedPickedPhotos()
    }
    expectFiles(copies + [pending], remain: true)
  }

  @Test func restartSweepsBothAnInterruptedReceiptAndAPartiallyRemovedCopy() async throws {
    let database = try openDatabase()
    let files = try pickedFiles(database)
    let pending = try seedPending(in: files)
    let copies = try seedCopy(UUID(), in: files)
    try DurableRecordFiles.remove(copies[0])

    database.walMaintenance?.stop()
    try database.queue.close()
    let root = try #require(database.recordsFolder)
    let accountFiles = SQLiteAccountFiles(folder: root.deletingLastPathComponent())
    guard case .ready(let reopenedDatabase) = try accountFiles.openExisting(),
      let reopenedDatabase = reopenedDatabase as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    let reopened = reopenedDatabase.recordStorage(ticket: ticket, build: build)
    _ = try await reopened.recoverOnLaunch()
    expectFiles(copies + [pending], remain: false)
    try await reopened.pruneUnreferencedPickedPhotos()
    expectFiles(copies + [pending], remain: false)
  }

  @Test func activeLoaderProtectsStagingAndTheHandoffUntilClosed() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let files = try pickedFiles(database)
    let copyID = UUID()
    let input = workspace.directory.appending(path: "input.jpg")
    try jpeg().write(to: input)
    let copying = Mutex(false)
    let resume = DispatchSemaphore(value: 0)
    defer { resume.signal() }
    let loader = PickedPhotoLoader(files: files) { input, temporary, checkCurrent in
      copying.withLock { $0 = true }
      guard resume.wait(timeout: .now() + .seconds(10)) == .success else {
        throw PickedPhotoFailure.storageFailed
      }
      try PickedPhotoFiles.copyBytes(input, to: temporary, checkCurrent: checkCurrent)
    }
    let source = PickedPhotoSource { completion in
      Task.detached { completion(.success(input)) }
      return Progress(totalUnitCount: 1)
    }
    let receiving = await loader.enqueue(id: copyID, from: source)
    let deadline = ContinuousClock.now + .seconds(5)
    while !copying.withLock({ $0 }) {
      try #require(ContinuousClock.now < deadline)
      try await Task.sleep(for: .milliseconds(1))
    }
    let staging = try DurableRecordFiles.contents(files.directory)
    #expect(staging.count == 1)
    try await storage.pruneUnreferencedPickedPhotos()
    expectFiles(staging, remain: true)

    resume.signal()
    _ = try await receiving.value
    let published = [files.original(copyID), files.thumbnail(copyID)]
    try await storage.pruneUnreferencedPickedPhotos()
    expectFiles(published, remain: true)
    await loader.close()
    try await storage.pruneUnreferencedPickedPhotos()
    expectFiles(published, remain: false)
  }

  private func pickedFiles(_ database: SQLiteAccountDatabase, owner: UUID = owner) throws
    -> PickedPhotoFiles
  {
    .init(root: try #require(database.recordsFolder), owner: owner)
  }

  private func photo() -> RecordPickedPhoto {
    .init(copyID: UUID(), libraryID: nil, selectionNumber: 1, selectedTimeZone: "UTC")
  }

  private func draft(_ photo: RecordPickedPhoto) -> RecordPickDraftPayload {
    .init(openedAt: fixtureTime, offsetMinutes: 0, entry: .plus, photos: [photo])
  }

  private func seedCopy(_ id: UUID, in files: PickedPhotoFiles) throws -> [URL] {
    try DurableRecordFiles.directory(files.directory)
    let urls = [files.original(id), files.thumbnail(id)]
    for url in urls { try Data([0]).write(to: url) }
    return urls
  }

  private func seedPending(in files: PickedPhotoFiles) throws -> URL {
    let url = files.directory.appending(
      path: PickedPhotoFiles.Entry.pending.name(UUID()), directoryHint: .isDirectory)
    try DurableRecordFiles.directory(url)
    try Data([0]).write(to: url.appending(path: "image.original"))
    return url
  }

  private func expectFiles(_ files: [URL], remain: Bool) {
    for file in files {
      #expect(FileManager.default.fileExists(atPath: file.path) == remain)
    }
  }
}
