import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordPickDraftTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let build = RecordBuild(version: "1", number: 1178)

  @Test func photoOnlyPageHasADraftWithoutRequiringDiscardConfirmation() async throws {
    let storage = try openStorage()
    let input = page()
    #expect(!input.hasEdits)
    let revision = try await storage.updatePickDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(revision == 1)
    #expect(try await storage.recordSignOutSummary() == .init(unsentCount: 0, hasDraft: true))
    #expect(try await storage.syncStatus().hasDraft)
    #expect(try await storage.recordDraftRecoveryOrder() == [.pick(revision: revision)])
    let opened = try await storage.openPickDraft(expectedRevision: revision)
    #expect(opened.draft?.payload == input.resuming())
    #expect(opened.draft?.payload.photos.first?.state == .unread)
    #expect(opened.draft?.payload.hasEdits == false)
    await #expect(throws: RecordStoreError.draftBusy) {
      try await storage.openPickDraft(addingTo: UUID())
    }

    let discarded = try await storage.discardPickDraft(expectedRevision: revision)
    #expect(discarded == revision + 1)
    #expect(try await storage.openPickDraft() == .init(draft: nil, revision: discarded))
    #expect(try await !storage.recordSignOutSummary().hasDraft)
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.updatePickDraft(input, expectedRevision: revision, updatedAt: fixtureTime)
    }
    #expect(
      try await storage.updatePickDraft(input, expectedRevision: discarded, updatedAt: fixtureTime)
        == discarded + 1)
  }

  @Test func resumesTheVisibleArrangementAndRawNamesWithTheOriginalClocks() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let first = readyPhoto(name: "  e\u{301} ")
    var second = readyPhoto(name: "second")
    second.selectionNumber = 2
    let loading = page().photos[0]
    let assigned = RecordPickDraftPayload.Meal.Destination.new(draftID: UUID())
    let original = RecordPickDraftPayload.Meal.ID.new(UUID())
    let clock = RecordPickDraftPayload.Meal.ItemClock(
      atMs: fixtureTime - 86_400_000 + 125, offsetMinutes: nil,
      wallTime: "2027-01-14T16:00:00.125",
      source: .exif)
    let group = RecordPickDraftPayload.Group(
      copyIDs: [first.copyID, second.copyID], nameSourceCopyID: second.copyID,
      selectedName: second.name, editedName: "")
    let payload = RecordPickDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 480, entry: .plus, photos: [first, second, loading],
      meals: [
        .init(
          destination: assigned,
          assignments: [
            .init(
              copyID: first.copyID, placement: .manual(automaticDestination: original),
              itemClock: clock),
            .init(copyID: second.copyID, itemClock: clock),
          ], selectedPlace: .shop(UUID()))
      ], groups: [group],
      position: .arrange(meal: assigned.id, selectedCopyIDs: [second.copyID]))
    let revision = try await storage.updatePickDraft(
      payload, expectedRevision: 0, updatedAt: fixtureTime)

    let reopenedAt = fixtureTime + 3_600_000
    let reopenedZone = try #require(TimeZone(secondsFromGMT: -7 * 3_600))
    let reopened = database.recordStorage(ticket: ticket, build: build)
    let draft = try #require(try await reopened.openPickDraft().draft)
    #expect(draft.revision == revision)
    #expect(draft.payload == payload.resuming())
    let originalInput = draft.payload.photos[0].offsetInput(isInJapan: false)
    let currentInput = PhotoOffsetInput(
      id: originalInput.id, wallTime: originalInput.wallTime, offsetMinutes: nil,
      isInJapan: false, selectedTimeZone: reopenedZone.identifier)
    let originalOffsets = inferPhotoOffsets(photos: [originalInput], records: [], nowMs: reopenedAt)
    let currentOffsets = inferPhotoOffsets(photos: [currentInput], records: [], nowMs: reopenedAt)
    #expect(originalOffsets[originalInput.id]?.atMs == clock.atMs)
    #expect(currentOffsets[currentInput.id]?.offsetMinutes == -420)
    #expect(originalOffsets != currentOffsets)
    #expect(draft.payload.photos[0].name.utf8.elementsEqual(first.name.utf8))
    #expect(draft.payload.groups[0].name.isEmpty)
    #expect(draft.payload.hasEdits)

    var separated = draft.payload
    separated.groups[0].editedName = second.name
    separated.dissolveGroup(containing: second.copyID)
    #expect(separated.photos[0].name.utf8.elementsEqual(first.name.utf8))
    #expect(separated.photos[1].name == second.name)
    var cleared = draft.payload
    cleared.dissolveGroup(containing: second.copyID)
    #expect(cleared.groups.isEmpty)
    #expect(cleared.photos[0].name.isEmpty)
    #expect(cleared.photos[1].name == second.name)
  }

  @Test func revertingPageChangesClearsDiscardConfirmation() {
    var input = page()
    let id = input.photos[0].copyID
    let automatic = RecordPickDraftPayload.Meal.Destination.new(draftID: UUID())
    let moved = RecordPickDraftPayload.Meal.Destination.new(draftID: UUID())
    input.photos[0].name = "entered"
    #expect(input.hasEdits)
    input.photos[0].name = ""
    input.meals = [
      .init(
        destination: moved,
        assignments: [
          .init(copyID: id, placement: .manual(automaticDestination: automatic.id))
        ], defaultPlace: .automatic(.noPlace))
    ]
    #expect(input.hasEdits)
    input.meals[0].destination = automatic
    #expect(!input.hasEdits)
    input.meals[0].selectedPlace = .home
    #expect(input.hasEdits)
    input.meals[0].selectedPlace = RecordPlace.noPlace
    #expect(!input.hasEdits)
    input.photos[0].name = "excluded"
    input.photos[0].isExcluded = true
    #expect(!input.hasEdits)
  }

  @Test func photoOnlyCardResumesAlongsideOtherDrafts() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let writing = RecordWriteDraftPayload(
      openedAt: fixtureTime, offsetMinutes: 0, entry: .plus(currentMeal: nil),
      items: [.init(name: "fixture dish")], mealChoice: .new)
    let writingRevision = try await storage.updateWriteDraft(
      writing, expectedRevision: 0, updatedAt: fixtureTime)
    let saved = try await storage.completeWriteDraft(
      expectedRevision: writingRevision, atMs: fixtureTime + 1)
    let pendingCapture = try cap()
    _ = try await storage.protect(jpeg(), capture: pendingCapture)
    let pageInput = page()
    let pageRevision = try await storage.updatePickDraft(
      pageInput, expectedRevision: 0, updatedAt: fixtureTime)
    let newWritingRevision = try await storage.updateWriteDraft(
      writing, expectedRevision: writingRevision + 1, updatedAt: fixtureTime)
    var card = RecordEditDraftPayload(start: try await storage.itemEditContext(saved.itemID))
    #expect(card.photo == nil && !card.hasEdits && card.requiresName(whenUnattached: true))
    card.photo = pageInput.photos[0]
    #expect(card.hasEdits && card.requiresName(whenUnattached: true))
    let pendingRevision = try await storage.updateItemEditDraft(
      card, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(
      try await storage.itemEditDraft(saved.itemID)?.payload.photo?.state == .unread)
    card.photo = readyPhoto()
    #expect(card.hasEdits && !card.requiresName(whenUnattached: true))
    let cardRevision = try await storage.updateItemEditDraft(
      card, expectedRevision: pendingRevision, updatedAt: fixtureTime)
    #expect(cardRevision == pendingRevision + 1)

    let reopened = database.recordStorage(ticket: ticket, build: build)
    let recovery = try await reopened.recoverDraftsForPresentation()
    #expect(recovery.drafts.map(\.capture.context.itemID) == [pendingCapture.itemID])
    #expect(
      try await reopened.recordDraftRecoveryOrder() == [
        .card(.init(target: .item(saved.itemID), revision: cardRevision)),
        .write(revision: newWritingRevision), .pick(revision: pageRevision),
      ])
    let resumed = try #require(try await reopened.itemEditDraft(saved.itemID))
    #expect(resumed.payload == card)
    #expect(resumed.payload.name == resumed.payload.start.fields.name.value)
    await #expect(throws: RecordEditError.invalidEdit) {
      try await reopened.completeItemEdit(
        resumed.payload, expectedRevision: resumed.revision, unnamedLabel: "名前なし",
        atMs: fixtureTime + 2, offsetMinutes: 0)
    }
    #expect(try await reopened.itemEditDraft(saved.itemID) == resumed)
    #expect(try await reopened.openWriteDraft().draft?.payload == writing)
    #expect(try await reopened.openPickDraft().draft?.payload == pageInput.resuming())
  }

  @Test func onlyTheSameAccountCanResumeAnAddedMealDraft() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let meal = RecordWriteMealSnapshot(
      mealID: UUID(), startedAt: fixtureTime, startedOffsetMinutes: 0,
      lastAt: fixtureTime, lastOffsetMinutes: 0, wasCurrent: false, decision: nil, shop: nil)
    let payload = page(entry: .add(to: meal))
    let revision = try await storage.updatePickDraft(
      payload, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await storage.openPickDraft(addingTo: meal.mealID).revision == revision)
    #expect(try await storage.openPickDraft().draft?.payload.entry.meal == meal)
    await #expect(throws: RecordStoreError.draftBusy) {
      try await storage.openPickDraft(addingTo: UUID())
    }

    try database.saveSignOut(generation: 2, at: .now)
    await #expect(throws: RecordStoreError.wrongSession) { try await storage.openPickDraft() }
    let other = SessionTicket(accountId: UUID().recordKey, sessionId: "other", generation: 3)
    try database.saveSignIn(.init(ticket: other, subject: "other", email: "", signedInAt: .now))
    let visitor = database.recordStorage(ticket: other, build: build)
    #expect(try await visitor.openPickDraft() == .init(draft: nil, revision: 0))
    _ = try await visitor.updatePickDraft(page(), expectedRevision: 0, updatedAt: fixtureTime)
    try database.saveSignOut(generation: 4, at: .now)
    let returning = SessionTicket(
      accountId: ticket.accountId, sessionId: "returning", generation: 5)
    try database.saveSignIn(
      .init(ticket: returning, subject: "fixture", email: "", signedInAt: .now))
    let resumed = database.recordStorage(ticket: returning, build: build)
    #expect(try await resumed.openPickDraft().draft?.payload == payload.resuming())
  }

  @Test func unreadableDraftIsRetainedAndCanBeRestoredAtLaunchIfDecodable() async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: build)
    let payload = page()
    let unreadable = Data(#"{"version":2,"payload":{}}"#.utf8)
    let revision = try await storage.updatePickDraft(
      payload, expectedRevision: 0, updatedAt: fixtureTime)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE pick_drafts SET payload = ? WHERE account_id = ?",
        arguments: [unreadable, owner])
    }
    await #expect(throws: RecordEditError.staleDraftRevision) {
      try await storage.openPickDraft(expectedRevision: 0)
    }
    let fresh = try await storage.openPickDraft(expectedRevision: revision)
    #expect(fresh.draft == nil && fresh.revision == revision + 1)
    #expect(try await storage.recordDraftRecoveryOrder().isEmpty)
    #expect(try await !storage.recordSignOutSummary().hasDraft)
    #expect(try await archivedBytes(storage, revision: revision) == unreadable)
    let replacement = try await storage.updatePickDraft(
      page(), expectedRevision: fresh.revision, updatedAt: fixtureTime)
    #expect(try await storage.openPickDraft().draft?.revision == replacement)
    #expect(try await archivedBytes(storage, revision: revision) == unreadable)

    let decodable = try JSONEncoder().encode(StoredPickDraft(payload: payload))
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE unreadable_drafts SET payload = ? WHERE account_id = ? AND revision = ?",
        arguments: [decodable, owner, revision])
    }
    let reopened = database.recordStorage(ticket: ticket, build: build)
    _ = try await reopened.recoverOnLaunch()
    #expect(try await reopened.openPickDraft().draft?.revision == replacement)
    #expect(try await archivedBytes(reopened, revision: revision) == decodable)
    let discarded = try await reopened.discardPickDraft(expectedRevision: replacement)
    _ = try await reopened.recoverOnLaunch()
    #expect(try await reopened.openPickDraft().draft == nil)

    let nextLaunch = database.recordStorage(ticket: ticket, build: build)
    _ = try await nextLaunch.recoverOnLaunch()
    let restored = try #require(try await nextLaunch.openPickDraft().draft)
    #expect(restored.revision == discarded + 1 && restored.updatedAt == fixtureTime)
    #expect(restored.payload == payload.resuming())
    #expect(try await archivedBytes(nextLaunch, revision: revision) == nil)
  }

  @Test func pruningKeepsOnlyReferencedShopsAndStopsOnUnreadableActiveInput() async throws {
    let storage = try openStorage()
    let referenced = UUID()
    let unused = UUID()
    try await storage.write { db, owner in
      for shop in [referenced, unused] {
        try db.execute(
          sql: "INSERT INTO shops VALUES (?,?,?,?,?,NULL,1,2,5,?,'device',0)",
          arguments: [
            owner, shop.recordKey, "fixture shop", fixtureTime, UUID().recordKey, fixtureTime,
          ])
      }
    }
    var input = page()
    input.meals = [
      .init(
        destination: .new(draftID: UUID()),
        assignments: [.init(copyID: input.photos[0].copyID)], selectedPlace: .shop(referenced))
    ]
    let revision = try await storage.updatePickDraft(
      input, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await shopsWithCoordinates(storage) == [referenced.recordKey])
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE pick_drafts SET payload = x'00' WHERE account_id = ?",
        arguments: [owner])
    }
    #expect(try await shopsWithCoordinates(storage) == [referenced.recordKey])
    let next = try await storage.updatePickDraft(
      page(), expectedRevision: revision, updatedAt: fixtureTime)
    #expect(next == revision + 1)
    #expect(try await archivedBytes(storage, revision: revision) == Data([0]))
    #expect(try await shopsWithCoordinates(storage).isEmpty)
  }

  private func page(entry: RecordPickDraftPayload.Entry = .plus) -> RecordPickDraftPayload {
    .init(
      openedAt: fixtureTime, offsetMinutes: 0, entry: entry,
      photos: [
        .init(
          copyID: UUID(), libraryID: "fixture-asset", selectionNumber: 1, selectedTimeZone: "GMT")
      ])
  }

  private func readyPhoto(name: String = "") -> RecordPickedPhoto {
    let digest = String(repeating: "a", count: 64)
    return .init(
      copyID: UUID(), libraryID: nil, selectionNumber: 1, selectedTimeZone: "GMT+0800", name: name,
      state: .ready(
        .init(
          original: .init(
            sha256: digest, byteCount: 10, mediaType: "image/jpeg", pixelWidth: 10,
            pixelHeight: 10, orientation: 1),
          originalSHA256: digest, originalType: "public.jpeg", atMs: nil, offsetMinutes: nil,
          wallTime: "2027-01-14T16:00:00.125", position: nil)))
  }

  private func archivedBytes(_ storage: RecordStorage, revision: Int64) async throws -> Data? {
    try await storage.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT payload FROM unreadable_drafts WHERE account_id = ? AND revision = ?",
        arguments: [owner, revision])
    }
  }

  private func shopsWithCoordinates(_ storage: RecordStorage) async throws -> [String] {
    try await storage.access { store in
      try store.write { db, owner in
        try store.pruneUnusedPlaces(db)
        return try String.fetchAll(
          db, sql: "SELECT shop_id FROM shops WHERE account_id = ? AND lat IS NOT NULL",
          arguments: [owner])
      }
    }
  }
}
