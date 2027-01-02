import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

struct RecordedPhotoLookupTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func localSelectionMatchesByIDAndByEitherStoredDigest() async throws {
    let storage = try openStorage()
    let local = try #require(try await storage.recordInstallID())
    let pick = try picked(install: local, asset: "selected")
    try await project([pick], into: storage)

    let edited = RecordedPhotoLookup(
      id: UUID(), libraryID: "selected", originalSHA256: digest("edit"))
    let stored = RecordedPhotoLookup(id: UUID(), libraryID: nil, originalSHA256: pick.photo.sha256)
    let rawSHA = try #require(pick.source.originalSha256)
    let converted = PickedPhoto(
      id: UUID(),
      original: .init(
        sha256: digest("different conversion"), byteCount: 16, mediaType: "image/png",
        pixelWidth: 8, pixelHeight: 6, orientation: 1),
      metadata: try #require(RecordImageFile(jpeg())).metadata,
      conversionSource: .init(sha256: rawSHA, type: "public.tiff"))
    let matches = try await storage.recordedPhotos(
      matching: [edited, stored, .init(converted, libraryID: "another asset")])
    let expected = try target(pick)
    #expect(matches == [edited.id: expected, stored.id: expected, converted.id: expected])
    let confirmation = try #require(
      try await storage.removalConfirmation(for: .item(expected.itemID)))
    #expect(confirmation.photos.map(\.isInCameraRoll) == [true])
  }

  @Test func cameraRollIDBeatsDigestAndLookupRechecksAfterRemoval() async throws {
    let storage = try openStorage()
    let local = try #require(try await storage.recordInstallID())
    let camera = try CaptureContext(
      itemID: rid(), photoID: rid(), atMs: fixtureTime, offsetMinutes: 540, timeZone: nil,
      position: nil, appVersion: "1", build: 478, installID: local)
    let meal = try await take(storage, camera).mealID
    let roll = try await RecordCameraRoll.current(storage: storage, library: Library(.allowed))
    #expect(
      try await roll.add(photoID: camera.photoID, intent: .automatic) == .written(localID: "p1"))

    let changed = digest("picker bytes with position")
    let other = try picked(install: local, asset: "other", storedSHA: changed)
    try await project([other], into: storage)
    let lookup = RecordedPhotoLookup(id: UUID(), libraryID: "p1", originalSHA256: changed)
    let cameraBytes = RecordedPhotoLookup(
      id: UUID(), libraryID: nil, originalSHA256: OriginalPhoto.digest(jpeg()))
    let onlyID = RecordedPhotoLookup(id: UUID(), libraryID: "p1")
    let expected = RecordedPhotoMatch(
      mealID: meal, itemID: camera.itemID, sourceItemID: camera.itemID, photoID: camera.photoID)
    let before = try await storage.recordedPhotos(matching: [lookup, cameraBytes, onlyID])
    #expect(before == [lookup.id: expected, cameraBytes.id: expected, onlyID.id: expected])

    let confirmation = try #require(
      try await storage.removalConfirmation(for: .item(camera.itemID)))
    #expect(confirmation.photos.map(\.isInCameraRoll) == [true])
    let removal = try await storage.remove(
      confirmation, request: .init(nowMs: fixtureTime + 10, offsetMinutes: 540, online: false))
    guard case .removed = removal else {
      Issue.record("Expected the camera item to be removed")
      return
    }
    let after = try await storage.access { store in
      try store.write { db, _ in
        try store.recordedPhotos(db, matching: [lookup, cameraBytes, onlyID])
      }
    }
    #expect(after == [lookup.id: try target(other)])
  }

  @Test func changedCopiesAndUnreceivedRecordsDoNotMatch() async throws {
    let storage = try openStorage()
    let local = try #require(try await storage.recordInstallID())
    let remote = try picked(install: UUID(), asset: "remote")
    let saved = try picked(install: local, asset: "saved", storedSHA: digest("saved file"))
    try await project([saved], into: storage)
    let unchanged = RecordedPhotoLookup(
      id: UUID(), libraryID: nil, originalSHA256: remote.photo.sha256)
    #expect(try await storage.recordedPhotos(matching: [unchanged]).isEmpty)
    try await project([remote], into: storage)

    let changedRemote = RecordedPhotoLookup(
      id: UUID(), libraryID: "remote", originalSHA256: digest("no position"))
    let changedCopies = ["returned", "screenshot", "exported"].map {
      RecordedPhotoLookup(id: UUID(), libraryID: $0, originalSHA256: digest($0))
    }
    let matches = try await storage.recordedPhotos(
      matching: [unchanged, changedRemote] + changedCopies)
    let expected = try target(remote)
    #expect(matches == [unchanged.id: expected])
    let confirmation = try #require(
      try await storage.removalConfirmation(for: .item(expected.itemID)))
    #expect(confirmation.photos.map(\.isInCameraRoll) == [false])
  }

  @Test func missingAndUnconfirmedRollIDsDoNotMatch() async throws {
    let storage = try openStorage()
    let local = try #require(try await storage.recordInstallID())
    let capture = try cap()
    _ = try await take(storage, capture)
    let asset = RecordedPhotoLookup(
      id: UUID(), libraryID: "placeholder", originalSHA256: digest("different bytes"))
    for (state, uncertain, localID) in [
      ("failed", true, nil), ("pending", false, "placeholder"), ("written", true, "placeholder"),
    ] as [(String, Bool, String?)] {
      try await storage.write { db, owner in
        try db.execute(
          sql: """
            INSERT INTO roll_jobs (account_id, photo_id, install_id, intent, state, submitted, uncertain, local_id)
            VALUES (?, ?, ?, 'save', ?, 1, ?, ?)
            ON CONFLICT (account_id, photo_id, install_id) DO UPDATE
              SET state = excluded.state, uncertain = excluded.uncertain, local_id = excluded.local_id
            """,
          arguments: [owner, capture.photoID.recordKey, local.recordKey, state, uncertain, localID])
      }
      #expect(try await storage.recordedPhotos(matching: [asset]).isEmpty)
      let confirmation = try #require(
        try await storage.removalConfirmation(for: .item(capture.itemID)))
      #expect(confirmation.photos.map(\.isInCameraRoll) == [false])
    }
  }

  @Test func attachmentAndSecondGroupedPhotoLeadToTheDisplayedItem() async throws {
    let storage = try openStorage()
    let local = try #require(try await storage.recordInstallID())
    let revision = try await storage.openWriteDraft().revision
    let updated = try await storage.updateWriteDraft(
      .init(
        openedAt: fixtureTime, offsetMinutes: 540, entry: .plus(currentMeal: nil),
        items: [.init(name: "Fixture dish")], mealChoice: .new),
      expectedRevision: revision, updatedAt: fixtureTime)
    let written = try await storage.completeWriteDraft(expectedRevision: updated, atMs: fixtureTime)
    let photo = try picked(install: local, asset: "attachment").photo
    let attach = try AttachRecordBody(
      owner: ticket.accountId, op: photo.saveId, changedAt: recordDate(fixtureTime),
      itemId: written.itemID.recordKey, photo: try recordWireCopy(photo),
      source: .init(installId: local.recordKey, localId: "attachment"),
      photoLocation: .init(state: .unavailable, position: nil, region: nil, resolvedAt: nil))
    try await storage.access { store in
      try store.write { db, _ in try store.receiveSyncAttach(db, attach, seq: 1) }
    }
    let attachment = RecordedPhotoLookup(id: UUID(), libraryID: "attachment")
    let attached = try #require(
      try await storage.recordedPhotos(matching: [attachment])[attachment.id])
    #expect(attached.itemID == written.itemID && attached.mealID == written.mealID)

    let camera = try cap(fixtureTime + 1)
    let cameraMeal = try await take(storage, camera, .init(mode: .new)).mealID
    let writtenMeal = try #require(try await storage.mealSnapshot(id: written.mealID))
    let neighbor = try #require(try await storage.mealSnapshot(id: cameraMeal))
    guard
      case .saved = try await storage.commitArrangement(
        from: .init(writtenMeal), action: .merge(with: .init(neighbor), selectedPlace: nil),
        atMs: fixtureTime + 2)
    else {
      Issue.record("Expected the camera item to move into the written meal")
      return
    }
    let meal = try #require(try await storage.mealSnapshot(id: written.mealID))
    guard
      case .saved = try await storage.commitArrangement(
        from: .init(meal),
        action: .pair(selected: [written.itemID, camera.itemID], selectedName: nil),
        atMs: fixtureTime + 3)
    else {
      Issue.record("Expected the two items to form a group")
      return
    }
    let cameraLookup = RecordedPhotoLookup(
      id: UUID(), libraryID: nil, originalSHA256: OriginalPhoto.digest(jpeg()))
    let matches = try await storage.recordedPhotos(matching: [attachment, cameraLookup])
    let second = try #require(matches[cameraLookup.id])
    #expect(matches[attachment.id] == attached)
    #expect(second.itemID == written.itemID && second.mealID == written.mealID)
    #expect(second.sourceItemID == camera.itemID && second.photoID == camera.photoID)
    #expect(
      try await storage.hasLiveRecordPhoto(
        itemID: second.itemID, photoID: second.photoID, sourceItemID: second.sourceItemID))
    let confirmation = try #require(
      try await storage.removalConfirmation(for: .meal(written.mealID)))
    #expect(confirmation.photos.map(\.isInCameraRoll) == [true, false])
  }

  @Test func aDifferentAccountCannotMatchRecordsOnTheSameInstallation() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 478)
    let first = database.recordStorage(ticket: ticket, build: build)
    let local = try #require(try await first.recordInstallID())
    let pick = try picked(install: local, asset: "same installation")
    try await project([pick], into: first)
    let inputs = [
      RecordedPhotoLookup(id: UUID(), libraryID: pick.source.localId),
      RecordedPhotoLookup(id: UUID(), libraryID: nil, originalSHA256: pick.photo.sha256),
      RecordedPhotoLookup(id: UUID(), libraryID: nil, originalSHA256: pick.source.originalSha256),
    ]
    #expect(try await first.recordedPhotos(matching: inputs).count == inputs.count)

    let secondTicket = SessionTicket(
      accountId: UUID().recordKey, sessionId: "second", generation: 2)
    try database.saveSignIn(
      .init(ticket: secondTicket, subject: "second", email: "", signedInAt: .now))
    let second = database.recordStorage(ticket: secondTicket, build: build)
    #expect(try await second.recordInstallID() == local)
    #expect(try await second.recordedPhotos(matching: inputs).isEmpty)
  }

  @Test func oneLookupMatchesOneHundredSelectionsAcrossBothPasses() async throws {
    let storage = try openStorage()
    let local = try #require(try await storage.recordInstallID())
    var batch: [PickRecordBody] = []
    var inputs: [RecordedPhotoLookup] = []
    var expected: [UUID: RecordedPhotoMatch] = [:]
    for index in 0..<100 {
      let asset = "asset-\(index)"
      let id = UUID()
      let photo = try picked(install: local, asset: asset, storedSHA: digest(asset))
      switch index % 3 {
      case 0: inputs.append(.init(id: id, libraryID: asset))
      case 1:
        inputs.append(.init(id: id, libraryID: "copy-\(index)", originalSHA256: photo.photo.sha256))
      default:
        inputs.append(.init(id: id, libraryID: asset, originalSHA256: digest("absent-\(index)")))
        continue
      }
      batch.append(photo)
      expected[id] = try target(photo)
    }
    try await project(batch, into: storage)
    let selections = Array(inputs.reversed())
    let result = try await storage.access { store in
      try store.read { db, _ in
        var queries = 0
        db.trace { _ in queries += 1 }
        defer { db.trace(options: []) }
        let matches = try store.recordedPhotos(db, matching: selections)
        #expect(queries == 2)
        return matches
      }
    }
    #expect(result == expected)
  }

  private func picked(
    install: UUID, asset: String, storedSHA: String? = nil
  ) throws -> PickRecordBody {
    let op = try rid().recordKey
    let item = try rid().recordKey
    let at = recordDate(fixtureTime)
    return try .init(
      owner: ticket.accountId, op: op, changedAt: at,
      item: .init(
        at: at, offsetMin: 540, zone: nil, clockSource: .opened, wallTime: nil,
        itemId: item, saveId: op, savedAt: at, appVersion: "1", build: 478,
        installId: install.recordKey),
      name: nil,
      photo: .init(
        at: nil, offsetMin: nil, zone: nil, clockSource: .unknown, wallTime: nil,
        photoId: rid().recordKey, sha256: storedSHA ?? digest("stored"), byteCount: 16,
        mediaType: .imagePng, pixelW: 8, pixelH: 6, orientation: 1, saveId: op),
      source: .init(
        installId: install.recordKey, localId: asset,
        originalSha256: digest("before-\(asset)"), originalType: "public.tiff"),
      pairedPlaceId: nil,
      location: .init(
        state: .unavailable, position: nil, region: nil, resolvedAt: nil,
        itemId: item, op: op, saveId: op),
      membership: .init(
        itemId: item, op: op, mealId: rid().recordKey, saveId: op,
        action: .new, basis: .automatic, rule: 4, dayKey: nil, shownDecisionId: nil,
        choice: .automatic, decidedAt: at, countsAsLatest: true))
  }

  private func project(_ picks: [PickRecordBody], into storage: RecordStorage) async throws {
    try await storage.access { store in
      try store.write { db, _ in
        var removals = SyncRemovals()
        for (index, pick) in picks.enumerated() {
          try store.materializeSyncRecord(
            db, body: .pick(pick), seq: index + 1, removals: &removals)
        }
      }
    }
  }

  private func target(_ pick: PickRecordBody) throws -> RecordedPhotoMatch {
    let item = try #require(UUID(uuidString: pick.item.itemId))
    return .init(
      mealID: try #require(UUID(uuidString: pick.membership.mealId)),
      itemID: item, sourceItemID: item, photoID: try #require(UUID(uuidString: pick.photo.photoId)))
  }

  private func digest(_ contents: String) -> String {
    OriginalPhoto.digest(Data(contents.utf8))
  }
}
