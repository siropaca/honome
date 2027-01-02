#if os(macOS) && DEBUG
  import Foundation
  import GRDB
  import HONOMEAPI
  import ImageIO
  import Testing

  @testable import HONOMEAccount
  @testable import HONOMEStore

  extension RecordSyncLocalTests {
    @Test func pickedPageRoundTripsGroupNamesAndPlace() async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "selected-" + UUID().recordKey
      let left = try await device(root: root.appending(path: "left"), subject: subject, api: client)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client)
      let originals = try [41, 53].map { try selectedPNG(tone: $0) }
      let at = recordMilliseconds(.now)
      let names = ["First dish", "Second dish"]
      let saved = try await saveSelectedPage(
        left.storage, originals: originals, names: names, at: at, grouped: true, place: .home)
      let lead = try #require(saved.items.first)
      let wires = try await left.storage.access { store in
        try RecordSaveFiles(root: store.root, owner: store.owner).read(saved.saveGroup.recordKey)
          .operations
      }
      #expect(wires.count == 5)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      let received = try await right.storage.read { db, owner in
        try Data.fetchAll(db, sql: "SELECT raw FROM inbox WHERE account_id = ?", arguments: [owner])
      }
      #expect(Set(wires).isSubset(of: Set(received)))
      #expect(try await left.storage.syncStatus().unsentCount == 0)
      let meal = try #require(try await right.storage.mealSnapshot(id: lead.mealID))
      #expect(meal.place.selection == .home)
      #expect(meal.items.count == 1)
      let dish = try #require(meal.items.first)
      #expect(dish.name == "Renamed dish")
      #expect(dish.photos.map(\.photoID) == saved.items.map(\.photoID))
      for (photo, bytes) in zip(dish.photos, originals) {
        let file = try await right.storage.syncOriginalURL(photoID: photo.photoID)
        #expect(try Data(contentsOf: file) == bytes)
      }
      let apart = try await right.storage.commitArrangement(
        from: .init(meal), action: .apart(itemID: dish.id), atMs: recordMilliseconds(.now))
      guard case .saved = apart else {
        Issue.record("Expected to separate the received dish, got \(apart)")
        return
      }
      try await right.sync.settleFixtureUploads()
      try await left.sync.settleFixtureUploads()
      let separated = try #require(try await left.storage.mealSnapshot(id: meal.id))
      #expect(separated.items.map(\.id) == saved.items.map(\.itemID))
      #expect(separated.items.map(\.name) == ["Renamed dish", names[1]])
    }

    @Test(arguments: [true, false])
    func pickedPageRoundTripsRemovalBeforeSync(wholeMeal: Bool) async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "selected-" + UUID().recordKey
      let left = try await device(root: root.appending(path: "left"), subject: subject, api: client)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client)
      let at = recordMilliseconds(.now)
      let originals = try [25, 55, 75].map { try selectedPNG(tone: $0) }
      let shop = try id(at)
      let saved = try await saveSelectedPage(
        left.storage, originals: originals, names: ["First dish", "Second dish", "Third dish"],
        at: at, grouped: false, place: .newShop(id: shop, name: "Fixture shop"))
      let first = try #require(saved.items.first)
      let request = RecordReadRequest(nowMs: at + 1, offsetMinutes: 0, online: false)
      if wholeMeal {
        let shown = try #require(
          try await left.storage.removalConfirmation(for: .meal(first.mealID)))
        guard case .removed = try await left.storage.remove(shown, request: request) else {
          throw RecordStoreError.notFound
        }
      } else {
        _ = try await left.storage.removeItem(first.itemID, request: request)
      }
      let removed = wholeMeal ? saved.items : [first]
      let survivors = wholeMeal ? [] : Array(saved.items.dropFirst())
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      #expect(try await left.storage.syncStatus().unsentCount == 0)
      #expect(try await right.storage.syncStatus().removedItemIDs == Set(removed.map(\.itemID)))
      let meal = try await right.storage.mealSnapshot(id: first.mealID)
      if wholeMeal {
        #expect(meal == nil)
      } else {
        let meal = try #require(meal)
        #expect(Set(meal.items.map(\.id)) == Set(survivors.map(\.itemID)))
        #expect(meal.place.selection == .shop(shop))
        for (item, bytes) in zip(survivors, originals.dropFirst()) {
          let file = try await right.storage.syncOriginalURL(photoID: item.photoID)
          #expect(try Data(contentsOf: file) == bytes)
        }
      }
      try await left.storage.access { store in
        let files = RecordSaveFiles(root: store.root, owner: store.owner)
        #expect(!FileManager.default.fileExists(atPath: files.file(saved.saveGroup.recordKey).path))
        let copies = PickedPhotoFiles(root: store.root, owner: store.ownerID)
        for item in removed {
          #expect(!FileManager.default.fileExists(atPath: copies.original(item.copyID).path))
        }
      }
    }

    private enum SaveFileSyncStage: CaseIterable {
      case unsent, partiallyReceived, originalsOnly
    }

    @Test(arguments: SaveFileSyncStage.allCases)
    private func pickedSaveFileRecoversThroughServer(stage: SaveFileSyncStage) async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-recovery-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "selected-recovery-" + UUID().recordKey
      let transport = Hooked(client)
      let clock = SeedClock(.now)
      let source = try await device(
        root: root.appending(path: "source"), subject: subject, api: client,
        syncClock: clock, transport: transport)
      let at = recordMilliseconds(clock.now())
      let originals = try [67, 92].map { try selectedPNG(tone: $0) }
      let shop = try id(at)
      let saved = try await saveSelectedPage(
        source.storage, originals: originals, names: ["First dish", "Second dish"], at: at,
        grouped: true, place: .newShop(id: shop, name: "Fixture shop"))
      let original = try await savedPhotoFile(source.storage, group: saved.saveGroup)
      #expect(original.operations.count == 5)
      let mealID = try #require(saved.items.first?.mealID)
      switch stage {
      case .unsent:
        break
      case .partiallyReceived:
        let owner = source.ticket.accountId
        let head = try await source.manager.authorized(ticket: source.ticket) {
          try await client.recordsHead(
            .init(owner: owner, cursor: 0, anchor: nil), accessToken: $0)
        }
        try await source.storage.acceptSyncHead(head)
        let batch = try #require(
          try await source.storage.syncOutbound(atMs: at, excluding: []).first)
        #expect(batch.operations.map(\.kind) == [.pick, .place])
        let request = try await source.storage.beginSyncCommit(batch, epoch: head.epoch, atMs: at)
        let reply = try await source.manager.authorized(ticket: source.ticket) {
          try await client.commitRecords(request, accessToken: $0)
        }
        try await source.storage.acceptSyncCommit(reply, request: request, atMs: at)
        let page = try await source.manager.authorized(ticket: source.ticket) {
          try await client.recordsChanges(
            .init(owner: owner, epoch: head.epoch, after: 0, anchor: nil, through: 2),
            accessToken: $0)
        }
        try await source.storage.receiveSyncPage(page, through: 2, atMs: at)
        #expect(try await source.storage.syncPosition().cursor == 2)
      case .originalsOnly:
        await transport.setBeforePrepare { _ in throw HTTPFailure(status: 503) }
        try await source.sync.settleFixtureUploads()
        try await source.storage.access { store in
          try store.write { db, _ in try store.reconcileSaveFiles(db) }
        }
        let pending = try await savedPhotoFile(source.storage, group: saved.saveGroup)
        #expect(pending.operations.isEmpty)
        #expect(pending.photos == original.photos)
      }

      let recovered = try await reopenCorruptedSelection(
        source, root: root.appending(path: "source"), subject: subject, api: client)
      let receiver = try await device(
        root: root.appending(path: "receiver"), subject: subject, api: client)
      try await recovered.sync.settleFixtureUploads()
      try await receiver.sync.settleFixtureUploads()
      let stream = try await receiver.storage.read { db, owner in
        try Data.fetchAll(
          db, sql: "SELECT raw FROM inbox WHERE account_id = ? AND applied = 1", arguments: [owner])
      }
      #expect(stream.count == original.operations.count)
      #expect(Set(stream) == Set(original.operations))
      for device in [recovered, receiver] {
        let meal = try #require(try await device.storage.mealSnapshot(id: mealID))
        #expect(meal.place.selection == .shop(shop))
        let dish = try #require(meal.items.first)
        #expect(meal.items.count == 1)
        #expect(dish.name == "Renamed dish")
        #expect(dish.photos.map(\.photoID) == saved.items.map(\.photoID))
        for (photo, bytes) in zip(dish.photos, originals) {
          let file = try await device.storage.syncOriginalURL(photoID: photo.photoID)
          #expect(try Data(contentsOf: file) == bytes)
        }
        #expect(try await device.storage.syncStatus().unsentCount == 0)
      }
      try await expectSavedCopiesSettled(recovered.storage, group: saved.saveGroup)
    }

    @Test(arguments: [0, 1])
    func pickedSaveFileSendsRemovalBeforeRestoringSurvivors(removedIndex: Int) async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-recovery-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "selected-recovery-" + UUID().recordKey
      let source = try await device(
        root: root.appending(path: "source"), subject: subject, api: client)
      let at = recordMilliseconds(.now)
      let shop = try id(at)
      let originals = try (1...24).map { try selectedPNG(tone: $0) }
      let saved = try await saveSelectedPage(
        source.storage, originals: originals, names: (1...24).map { "Dish \($0)" }, at: at,
        grouped: false, place: .newShop(id: shop, name: "Fixture shop"))
      let removed = saved.items[removedIndex]
      let before = try await savedPhotoFile(source.storage, group: saved.saveGroup)
      let paired = before.operations.compactMap {
        try? APICodec.decoder().decode(PickRecordBody.self, from: $0)
      }.first { $0.pairedPlaceId != nil }
      #expect((paired?.item.itemId == removed.itemID.recordKey) == (removedIndex == 0))
      _ = try await source.storage.removeItem(
        removed.itemID, request: .init(nowMs: at + 1, offsetMinutes: 0, online: false))
      let updated = try await savedPhotoFile(source.storage, group: saved.saveGroup)
      let removal = try #require(
        try updated.operations.map {
          try APICodec.decoder().decode(SyncRecordBody.Header.self, from: $0)
        }.first { $0.kind == "remove" })

      let recovered = try await reopenCorruptedSelection(
        source, root: root.appending(path: "source"), subject: subject, api: client)
      try await recovered.sync.settleFixtureUploads()
      let receiver = try await device(
        root: root.appending(path: "receiver"), subject: subject, api: client)
      try await receiver.sync.settleFixtureUploads()
      for device in [recovered, receiver] {
        let meal = try #require(try await device.storage.mealSnapshot(id: removed.mealID))
        #expect(meal.place.selection == .shop(shop))
        #expect(meal.items.count == 23)
        #expect(
          Set(meal.items.map(\.id)) == Set(saved.items.map(\.itemID)).subtracting([removed.itemID]))
        #expect(try await device.storage.syncStatus().removedItemIDs == [removed.itemID])
        #expect(try await device.storage.syncStatus().unsentCount == 0)
      }
      let firstOp = try await receiver.storage.read { db, _ in
        try String.fetchOne(db, sql: "SELECT op FROM inbox ORDER BY seq LIMIT 1")
      }
      #expect(firstOp == removal.op)
      for (index, item) in saved.items.enumerated() where index != removedIndex {
        let file = try await receiver.storage.syncOriginalURL(photoID: item.photoID)
        #expect(try Data(contentsOf: file) == originals[index])
      }
      try await expectSavedCopiesSettled(recovered.storage, group: saved.saveGroup)
    }

    @Test func pickedSaveFileRecoversAnAttachmentAndItsUnsentWrittenItem() async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-recovery-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "selected-recovery-" + UUID().recordKey
      let sourceRoot = root.appending(path: "source")
      let source = try await device(root: sourceRoot, subject: subject, api: client)
      let at = Date.now
      let written = try await queueWrittenForAttachment(source.storage, at: at)
      let attachment = try await queueSelectedPhoto(
        source.storage, at: at, tone: 87, attachment: written)
      let group = try id(recordMilliseconds(at))
      try await source.storage.access { store in
        try store.writeWithSaveFiles { db, owner, groups in
          try db.execute(
            sql: """
              UPDATE outbox SET save_group = ? WHERE account_id = ? AND kind IN ('write', 'attach')
              """, arguments: [group.recordKey, owner])
          try store.trackPickedOriginal(
            db, photo: attachment.photo.recordKey, file: attachment.file,
            saveGroup: group.recordKey,
            atMs: recordMilliseconds(at))
          groups.insert(group.recordKey)
        }
      }
      let recovered = try await reopenCorruptedSelection(
        source, root: sourceRoot, subject: subject, api: client)
      try await recovered.sync.settleFixtureUploads()
      let receiver = try await device(
        root: root.appending(path: "receiver"), subject: subject, api: client)
      try await receiver.sync.settleFixtureUploads()
      try await assertSelectedPhoto(attachment, on: receiver.storage)
      let meal = try #require(try await receiver.storage.mealSnapshot(id: written.meal))
      #expect(meal.items.map(\.name) == ["Written dish"])
      try await expectSavedCopiesSettled(recovered.storage, group: group)
    }

    private func savedPhotoFile(_ storage: RecordStorage, group: UUID) async throws
      -> RecordSaveFile
    {
      try await storage.access { store in
        try RecordSaveFiles(root: store.root, owner: store.owner).read(group.recordKey)
      }
    }

    private func expectSavedCopiesSettled(_ storage: RecordStorage, group: UUID) async throws {
      #expect(try await storage.recoveryBatches().isEmpty)
      try await storage.access { store in
        #expect(try RecordSaveFiles(root: store.root, owner: store.owner).groups().isEmpty)
        for tree in try store.isolatedTrees() {
          let files = RecordSaveFiles(root: tree, owner: store.owner)
          #expect(!FileManager.default.fileExists(atPath: files.file(group.recordKey).path))
          let copies = PickedPhotoFiles(root: tree, owner: store.ownerID)
          #expect(try DurableRecordFiles.contents(copies.directory).isEmpty)
        }
      }
    }

    private func reopenCorruptedSelection(
      _ source: FixtureDevice, root: URL, subject: String, api: HTTPClient
    ) async throws -> FixtureDevice {
      await source.sync.stop()
      await source.storage.stopPreviewWork()
      let database = try #require(await source.manager.database as? SQLiteAccountDatabase)
      try database.queue.close()
      let files = SQLiteAccountFiles(folder: root)
      try Data("unreadable SQLite".utf8).write(to: files.file)
      let recovered = try await device(root: root, subject: subject, api: api)
      #expect(try await recovered.storage.recoveryBatches().count == 1)
      return recovered
    }

    private func saveSelectedPage(
      _ storage: RecordStorage, originals: [Data], names: [String], at: Int64, grouped: Bool,
      place: RecordPlace
    ) async throws -> RecordPickCompletion {
      let photos = try await storage.access { store in
        let files = PickedPhotoFiles(root: store.root, owner: store.ownerID)
        try DurableRecordFiles.directory(files.directory)
        return try originals.enumerated().map { index, bytes in
          let copy = UUID()
          let image = try #require(RecordImageFile(bytes))
          try bytes.write(to: files.original(copy))
          let hash = OriginalPhoto.digest(bytes)
          return RecordPickedPhoto(
            copyID: copy, libraryID: nil, selectionNumber: index, selectedTimeZone: "GMT",
            name: names[index],
            state: .ready(
              .init(
                original: .init(
                  sha256: hash, byteCount: bytes.count, mediaType: "image/png",
                  pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight,
                  orientation: image.orientation),
                originalSHA256: hash, originalType: "image/png", atMs: nil, offsetMinutes: nil,
                wallTime: nil, position: nil)))
        }
      }
      let copies = photos.map(\.copyID)
      let draft = RecordPickDraftPayload(
        openedAt: at, offsetMinutes: 0, entry: .plus, photos: photos,
        meals: [
          .init(
            destination: .new(draftID: UUID()), assignments: copies.map { .init(copyID: $0) },
            selectedPlace: place)
        ],
        groups: grouped
          ? [
            .init(
              copyIDs: copies, nameSourceCopyID: copies[1], selectedName: names[1],
              editedName: "Renamed dish")
          ] : [])
      let revision = try await storage.updatePickDraft(
        draft, expectedRevision: 0, updatedAt: at)
      let result = try await storage.completePickDraft(
        expectedRevision: revision, atMs: at, offsetMinutes: 0)
      guard case .saved(let saved) = result else {
        Issue.record("Expected to save the selected page")
        throw RecordStoreError.invalidSave
      }
      return saved
    }

    private enum SelectedKind: CaseIterable {
      case pick, attach
    }

    private struct SelectedFixture {
      let op: String
      let item: UUID
      let meal: UUID
      let photo: UUID
      let file: URL
      let bytes: Data
    }

    @Test(arguments: SelectedKind.allCases)
    private func selectedPhotoSyncRetriesAndKeepsTheOriginal(kind: SelectedKind) async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "selected-" + UUID().recordKey
      let clock = SeedClock(.now)
      let transport = SeedFaults(client)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock,
        transport: transport)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client)
      let written =
        kind == .attach ? try await queueWrittenForAttachment(left.storage, at: clock.now()) : nil
      try await left.sync.settleFixtureUploads()

      let failures: [SeedFaults.Fault] = [
        .commit(422), .lostCommit, .prepareOutOfSpace, .put(503), .lostPut, .lostOriginalCommit,
        .expiredPhotoAccess,
      ]
      for (index, failure) in failures.enumerated() {
        let selected = try await queueSelectedPhoto(
          left.storage, at: clock.now(), tone: index + 1, attachment: written)
        await transport.inject(failure)
        try await left.sync.settleFixtureUploads()
        #expect(await transport.fault == nil)
        if case .commit = failure {
          let pending = try await left.storage.read { db, _ in
            try String.fetchOne(
              db, sql: "SELECT last_code FROM outbox WHERE op = ?", arguments: [selected.op])
          }
          #expect(pending == "http422")
        }
        switch failure {
        case .put, .lostOriginalCommit:
          try await left.storage.pruneUnreferencedPickedPhotos()
          _ = try await left.storage.trimConfirmedOriginals(budget: 0, reserve: 0)
          #expect(try Data(contentsOf: selected.file) == selected.bytes)
        default: break
        }
        clock.advance(3_600)
        try await left.sync.settleFixtureUploads()
        try await right.sync.settleFixtureUploads(preferredPhotos: [selected.photo])
        try await assertSelectedPhoto(selected, on: right.storage)
        #expect(try await left.storage.syncStatus().unsentCount == 0)
      }
    }

    @Test func selectedPhotoSyncRestoresPairsAndAttachmentsAcrossGenerations() async throws {
      let lane = "selected"
      let client = try #require(
        HTTPClient(testLoopback: Self.fixtureEndpoint.appending(path: lane), build: 1178))
      let root = Self.repository.appending(path: "scratchpad/selected-" + UUID().recordKey)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "sync-fixture-" + UUID().recordKey
      let clock = SeedClock(.now)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client)
      try await left.sync.settleFixtureUploads()
      let at = clock.now()
      let now = recordMilliseconds(at)
      let epoch = try #require(try await left.storage.syncPosition().epoch)
      let meal = try id(now)
      let group = try id(now)
      let sibling = try await queueSelectedPhoto(
        left.storage, at: at, tone: 11, meal: meal, group: group)
      let paired = try await queueSelectedPhoto(
        left.storage, at: at.addingTimeInterval(1), tone: 22, meal: meal, group: group,
        withPlace: true)
      clock.advance(2)
      let batch = try #require(
        try await left.storage.syncOutbound(atMs: now + 2_000, excluding: []).first)
      #expect(batch.operations.map(\.kind) == [.pick, .place])
      #expect(batch.operations.first?.op == paired.op)
      let wire = try await left.storage.beginSyncCommit(batch, epoch: epoch, atMs: now + 2_000)
      #expect(wire.recordFirst == true)
      let receipt = try await left.manager.authorized(ticket: left.ticket) {
        try await client.commitRecords(wire, accessToken: $0)
      }
      try await left.storage.acceptSyncCommit(receipt, request: wire, atMs: now + 2_000)
      #expect(try await left.storage.syncPosition().cursor == 0)
      try await right.sync.synchronize()
      let first = try #require(try await right.storage.mealSnapshot(id: meal))
      #expect(first.place.selection == .home)
      #expect(first.items.map(\.id) == [paired.item])
      try await left.storage.pruneUnreferencedPickedPhotos()
      _ = try await left.storage.trimConfirmedOriginals(budget: 0, reserve: 0)
      #expect(try Data(contentsOf: paired.file) == paired.bytes)

      let written = try await queueWrittenForAttachment(left.storage, at: at)
      let attached = try await queueSelectedPhoto(
        left.storage, at: at, tone: 33, attachment: written)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      for photo in [paired, sibling, attached] {
        try await assertSelectedPhoto(photo, on: right.storage)
      }
      let owner = left.ticket.accountId
      let originalWires = try await selectedWires(left.storage)
      for photo in [paired, attached] {
        _ = try await control(
          "losePhoto", owner: owner, subject: subject, lane: lane, photoId: photo.photo.recordKey)
        await #expect(throws: HTTPFailure.self) {
          try await right.manager.authorized(ticket: right.ticket) {
            try await client.readRecordPhoto(
              .init(owner: owner, epoch: epoch, photoId: photo.photo.recordKey), accessToken: $0)
          }
        }
      }
      try await left.sync.settleFixtureUploads()
      for photo in [paired, attached] {
        let downloaded = try await right.manager.authorized(ticket: right.ticket) {
          try await client.readRecordPhoto(
            .init(owner: owner, epoch: epoch, photoId: photo.photo.recordKey), accessToken: $0)
        }
        #expect(downloaded.bytes == photo.bytes)
      }

      try FileManager.default.removeItem(at: attached.file)
      await #expect(throws: RecordStoreError.invalidOriginal) {
        try await left.storage.syncOriginalURL(photoID: attached.photo)
      }
      _ = try await control(
        "losePhoto", owner: owner, subject: subject, lane: lane, photoId: paired.photo.recordKey)
      _ = try await control("rewind", owner: owner, subject: subject, lane: lane, through: 0)
      try await left.sync.settleFixtureUploads(preferredPhotos: [attached.photo])
      try await right.sync.settleFixtureUploads()
      #expect(try await left.storage.syncPosition().epoch != epoch)
      #expect(try await selectedWires(left.storage) == originalWires)
      #expect(try await left.storage.syncStatus().unsentCount == 0)
      for photo in [paired, sibling, attached] {
        try await assertSelectedPhoto(photo, on: right.storage)
      }
      try await assertSelectedPhoto(attached, on: left.storage)
      #expect(try await right.storage.mealSnapshot(id: meal)?.place.selection == .home)

      let removedPick = try await queueSelectedPhoto(left.storage, at: at, tone: 44)
      let removedBase = try await queueWrittenForAttachment(left.storage, at: at)
      let removedAttach = try await queueSelectedPhoto(
        left.storage, at: at, tone: 55, attachment: removedBase)
      for photo in [removedPick, removedAttach] {
        _ = try await left.storage.removeItem(
          photo.item, request: .init(nowMs: now + 2_000, offsetMinutes: 0, online: false))
        #expect(!FileManager.default.fileExists(atPath: photo.file.path))
        let pending = try await left.storage.read { db, owner in
          try Int.fetchOne(
            db, sql: "SELECT count(*) FROM outbox WHERE account_id = ? AND op = ?",
            arguments: [owner, photo.op])
        }
        #expect(pending == 0)
      }
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      let currentWires = try await selectedWires(right.storage)
      #expect(currentWires[removedPick.op] == nil && currentWires[removedAttach.op] == nil)
      _ = try await control("finished", owner: owner, subject: subject, lane: lane)
    }

    private func queueWrittenForAttachment(_ storage: RecordStorage, at: Date) async throws
      -> (item: UUID, meal: UUID)
    {
      let time = recordMilliseconds(at)
      let item = try id(time)
      let meal = try id(time)
      let op = try id(time)
      try await storage.access { store in
        try store.write { db, owner in
          let install = try #require(try String.fetchOne(db, sql: "SELECT install_id FROM install"))
          let name = "Written dish"
          let write = WriteRecordBody(
            owner: owner, op: op.recordKey, changedAt: at, saveId: op.recordKey,
            item: .init(
              at: at, offsetMin: 0, zone: nil, clockSource: .opened, wallTime: nil,
              itemId: item.recordKey, saveId: op.recordKey, savedAt: at, appVersion: "1",
              build: 1178, installId: install),
            name: .init(value: name),
            membership: .init(
              itemId: item.recordKey, op: op.recordKey, mealId: meal.recordKey,
              saveId: op.recordKey,
              action: .new, basis: .automatic, rule: 3, dayKey: nil, shownDecisionId: nil,
              choice: .automatic, decidedAt: at),
            location: .init(
              itemId: item.recordKey, op: op.recordKey, saveId: op.recordKey, state: .unavailable,
              position: nil, region: nil, resolvedAt: at),
            pairedPlaceId: nil, shownDecision: nil, shownShop: nil)
          try store.receiveSyncWrite(db, write, name: name, atMs: time)
          try store.enqueue(
            db, body: write, op: op.recordKey, kind: write.kind, save: op.recordKey,
            meal: meal.recordKey, atMs: time, items: [item.recordKey])
        }
      }
      return (item, meal)
    }

    private func queueSelectedPhoto(
      _ storage: RecordStorage, at: Date, tone: Int, meal: UUID? = nil, group: UUID? = nil,
      withPlace: Bool = false, attachment: (item: UUID, meal: UUID)? = nil
    ) async throws -> SelectedFixture {
      let bytes = try selectedPNG(tone: tone)
      let metadata = try #require(RecordImageFile(bytes))
      let width = metadata.pixelWidth
      let height = metadata.pixelHeight
      let time = recordMilliseconds(at)
      let photo = try id(time)
      let item = try attachment?.item ?? id(time)
      let destination = try attachment?.meal ?? meal ?? id(time)
      let op = try id(time).recordKey
      let pair = withPlace ? try id(time).recordKey : nil
      let file = try await storage.access { store in
        let path = "picked/\(store.owner)/\(photo.recordKey).original"
        let file = store.root.appending(path: path)
        try DurableRecordFiles.directory(file.deletingLastPathComponent())
        try bytes.write(to: file)
        try store.write { db, owner in
          let install = try #require(try String.fetchOne(db, sql: "SELECT install_id FROM install"))
          let hash = OriginalPhoto.digest(bytes)
          if let attachment {
            let value = AttachRecordBody(
              owner: owner, op: op, changedAt: at, itemId: attachment.item.recordKey,
              photo: .init(
                at: nil, offsetMin: nil, zone: nil, clockSource: .unknown, wallTime: nil,
                photoId: photo.recordKey, sha256: hash, byteCount: bytes.count,
                mediaType: .imagePng,
                pixelW: width, pixelH: height, orientation: 1, saveId: op),
              source: .init(installId: install, localId: nil),
              photoLocation: .init(state: .unavailable, position: nil, region: nil, resolvedAt: at))
            try store.receiveSyncAttach(db, value, seq: nil)
            try store.enqueue(
              db, body: value, op: op, kind: value.kind, save: op, meal: destination.recordKey,
              atMs: time, items: [item.recordKey])
          } else {
            let value = PickRecordBody(
              owner: owner, op: op, changedAt: at,
              item: .init(
                at: at, offsetMin: 0, zone: nil, clockSource: .opened, wallTime: nil,
                itemId: item.recordKey, saveId: op, savedAt: at, appVersion: "1",
                build: 1178, installId: install),
              name: .init(value: "Picked dish"),
              photo: .init(
                at: nil, offsetMin: nil, zone: nil, clockSource: .unknown, wallTime: nil,
                photoId: photo.recordKey, sha256: hash, byteCount: bytes.count,
                mediaType: .imagePng,
                pixelW: width, pixelH: height, orientation: 1, saveId: op),
              source: .init(installId: install, localId: nil), pairedPlaceId: pair,
              location: .init(
                state: .unavailable, position: nil, region: nil, resolvedAt: at,
                itemId: item.recordKey, op: op, saveId: op),
              membership: .init(
                itemId: item.recordKey, op: op, mealId: destination.recordKey, saveId: op,
                action: group != nil && pair == nil ? .add : .new, basis: .automatic, rule: 4,
                dayKey: nil, shownDecisionId: pair, choice: pair == nil ? .automatic : .selected,
                decidedAt: at, countsAsLatest: true))
            if let pair {
              let place = PlaceRecordBody(
                owner: owner, op: pair, changedAt: at, saveId: op,
                decision: .init(
                  decisionId: pair, mealId: destination.recordKey, saveId: op, kind: .home,
                  shopId: nil, region: nil, origin: .user, surface: .preview, selectedAt: at,
                  previousId: nil, depth: 1),
                shop: nil)
              var removals = SyncRemovals()
              try store.materializeSyncRecord(db, body: .place(place), seq: 1, removals: &removals)
              try db.execute(
                sql: "UPDATE place_decisions SET seq = NULL WHERE decision_id = ?",
                arguments: [pair])
              try store.enqueue(
                db, body: place, op: pair, kind: place.kind, save: op, meal: destination.recordKey,
                atMs: time, items: [item.recordKey])
            }
            try store.receiveSyncPick(db, value, atMs: time)
            try store.enqueue(
              db, body: value, op: op, kind: value.kind, save: op, meal: destination.recordKey,
              atMs: time, items: [item.recordKey])
          }
          try db.execute(
            sql: "UPDATE outbox SET save_group = ? WHERE account_id = ? AND save_id = ?",
            arguments: [group?.recordKey, owner, op])
          try db.execute(
            sql: """
              UPDATE local_photos SET state = 'available', path = ?, needs_upload = 1
              WHERE account_id = ? AND photo_id = ?
              """, arguments: [path, owner, photo.recordKey])
        }
        return file
      }
      return .init(op: op, item: item, meal: destination, photo: photo, file: file, bytes: bytes)
    }

    private func selectedPNG(tone: Int) throws -> Data {
      let image = try #require(RecordImageFile(jpeg(tone: tone))?.thumbnail(.longEdge(32)))
      let result = NSMutableData()
      let writer = try #require(
        CGImageDestinationCreateWithData(result, "public.png" as CFString, 1, nil))
      CGImageDestinationAddImage(writer, image, nil)
      try #require(CGImageDestinationFinalize(writer))
      return result as Data
    }

    private func selectedWires(_ storage: RecordStorage) async throws -> [String: Data] {
      try await storage.read { db, owner in
        let rows = try Row.fetchAll(
          db,
          sql:
            "SELECT op, raw FROM inbox WHERE account_id = ? AND kind IN ('pick', 'attach', 'place') AND raw IS NOT NULL",
          arguments: [owner])
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["op"], $0["raw"]) })
      }
    }

    private func assertSelectedPhoto(_ selected: SelectedFixture, on storage: RecordStorage)
      async throws
    {
      let meal = try #require(try await storage.mealSnapshot(id: selected.meal))
      let item = try #require(meal.items.first { $0.id == selected.item })
      #expect(item.photos.contains { $0.photoID == selected.photo })
      let file = try await storage.syncOriginalURL(photoID: selected.photo)
      #expect(try Data(contentsOf: file) == selected.bytes)
    }
  }
#endif
