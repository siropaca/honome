import CoreGraphics
import Darwin
import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import ImageIO
import Testing

@testable import HONOMEStore

#if os(iOS)
  import Photos
#endif

@Suite("Record storage")
struct RecordStorageTests {
  private static let owner = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))
  private static let ticket = SessionTicket(
    accountId: owner.uuidString.lowercased(), sessionId: "fixture-session", generation: 1)

  /// Saves the displayed meal exactly once and queues an unchanged wire body.
  @Test func savesDisplayedMealAndFreezesTheWireBody() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    let draft = try await storage.protect(Self.jpeg(), capture: capture)
    let meal = try Self.recordID()
    let shown = RecordSaveView(
      itemID: capture.itemID, revision: draft.revision, mealID: meal, action: .new,
      basis: .switchNew, count: 1, place: .home, shownDecisionID: nil, choice: .selected)
    let first = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs + 1)
    let second = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs + 2)
    #expect(first == second)
    let bodies = try await storage.read { db, owner in
      try Row.fetchAll(
        db, sql: "SELECT kind, body FROM outbox WHERE account_id = ?", arguments: [owner]
      )
      .reduce(into: [String: Data]()) { $0[$1["kind"]] = $1["body"] }
    }
    let body = try APICodec.decoder().decode(SaveRecordBody.self, from: #require(bodies["save"]))
    let place = try APICodec.decoder().decode(PlaceRecordBody.self, from: #require(bodies["place"]))
    #expect(body.membership.mealId == meal.uuidString.lowercased())
    #expect(body.membership.basis == .switchNew)
    #expect(body.pairedPlaceId == place.op)
    #expect(place.decision.kind == .home)
    #expect(body.changedAt.timeIntervalSince1970 == Double(capture.atMs + 1) / 1000)
    #expect(try await storage.recoverOnLaunch().drafts.isEmpty)
    for (kind, bytes) in bodies { try Self.exportWire(bytes, fixture: kind) }
  }

  /// Exposes exact queued bytes for the TypeScript contract verifier when requested.
  private static func exportWire(_ bytes: Data, fixture: String) throws {
    guard let directory = ProcessInfo.processInfo.environment["HONOME_WIRE_TEST_OUTPUT"] else {
      return
    }
    try bytes.write(to: URL(filePath: directory).appending(path: fixture + ".json"))
  }

  /// Projects a draft and its updates using capture day, the latest meal and one database snapshot.
  @Test func observesDisplayedMealAndUnsentCountsTogether() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    let meal = try Self.recordID()
    let input = RecordReadRequest(
      nowMs: capture.atMs + 1, offsetMinutes: capture.offsetMinutes, online: false,
      preview: .init(capture: capture, newMealID: meal))
    let stream = try await storage.observeRecords(input, nowMs: { input.nowMs })
    var changes = stream.makeAsyncIterator()
    let initial = try #require(try await changes.next())
    #expect(initial.band == .empty)
    let view = try #require(initial.preview)
    #expect(view.action == .new)
    #expect(view.mealID == meal)
    _ = try await storage.save(capture: capture, shown: view, atMs: capture.atMs)
    let committed = try #require(try await changes.next())
    #expect(committed.band == .current)
    #expect(committed.meal?.id == meal)
    #expect(committed.meal?.unsentCount == 1)
    #expect(committed.accountUnsentCount == 1)
    #expect(committed.preview == nil)
    let past = try await storage.recordSnapshot(
      .init(nowMs: capture.atMs + 10_800_001, offsetMinutes: capture.offsetMinutes, online: true))
    #expect(past.band == .previous)
  }

  /// Measures the ordinary band read and durable save with 400 existing meals and 1,000 items.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_RECORD_BENCHMARK"] == "1"))
  func bandAndSaveWithThousandItems() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    try await storage.write { db, owner in
      let meals = try (0..<400).map { _ in try Self.recordID().recordKey }
      for meal in meals {
        try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      }
      for index in 0..<1000 {
        let item = try Self.recordID().recordKey
        let save = try Self.recordID().recordKey
        let time = capture.atMs - 1000 + Int64(index)
        try db.execute(
          sql: """
            INSERT INTO items VALUES (?, ?, ?, ?, 540, NULL, 'capture', NULL, ?, 'camera', 'ios', '1', 478, ?)
            """, arguments: [owner, item, save, time, time, capture.installID?.recordKey])
        try db.execute(
          sql: """
            INSERT INTO memberships VALUES (?, ?, ?, ?, ?, 'add', 'automatic', 2, NULL, NULL, 'automatic', ?)
            """, arguments: [owner, item, save, meals[index % meals.count], save, time])
      }
      let plan = try Row.fetchAll(
        db,
        sql: """
          EXPLAIN QUERY PLAN SELECT m.meal_id FROM items i CROSS JOIN memberships m USING (account_id, item_id)
          WHERE i.account_id = ? AND i.at <= ? AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
          ) ORDER BY i.at DESC, i.item_id DESC LIMIT 1
          """, arguments: [owner, capture.atMs])
      print("Record band query plan: \(plan.map { $0["detail"] as String })")
    }
    let input = RecordReadRequest(
      nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes, online: true)
    var reads: [Double] = []
    for _ in 0..<30 {
      let start = ContinuousClock.now
      let result = try await storage.recordSnapshot(input)
      reads.append(Self.milliseconds(since: start))
      #expect(result.band == .current)
    }
    var saves: [Double] = []
    let bytes = try Self.image(type: "public.jpeg", width: 1920, height: 1440, patterned: true)
    for index in 0..<10 {
      let time = capture.atMs + Int64(index)
      let next = try CaptureContext(
        itemID: Self.recordID(), photoID: Self.recordID(), atMs: time,
        offsetMinutes: capture.offsetMinutes,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: capture.installID)
      _ = try await storage.protect(bytes, capture: next)
      let view = try #require(
        try await storage.recordSnapshot(
          .init(
            nowMs: time, offsetMinutes: next.offsetMinutes, online: true,
            preview: .init(capture: next, newMealID: Self.recordID()))
        ).preview)
      let start = ContinuousClock.now
      _ = try await storage.save(capture: next, shown: view, atMs: time)
      saves.append(Self.milliseconds(since: start))
    }
    print(
      "Record benchmark Mac, JPEG \(bytes.count) bytes, band ms \(reads.sorted()), save ms \(saves.sorted())"
    )
  }

  /// Measures elapsed whole and fractional milliseconds for the record benchmark.
  private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
    let time = start.duration(to: .now).components
    return Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15
  }

  /// Finishes a saved pending fix, applies a region only once, and preserves the meal membership.
  @Test func lateFixPairsAnAutomaticPlaceWithoutMovingTheItem() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    let meal = try Self.recordID()
    let shown = RecordSaveView(
      itemID: capture.itemID, revision: 0, mealID: meal, action: .new,
      basis: .automatic, count: 1, place: nil, shownDecisionID: nil, choice: .automatic)
    _ = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs)
    let measured = try #require(
      CaptureLocation(
        latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(capture.atMs + 1000)))
    var window = FixWindow(capturedAt: recordDate(capture.atMs), recent: [])
    window.resume(at: recordDate(capture.atMs))
    window.offer(measured, receivedAt: measured.measuredAt)
    window.beginResolving(at: measured.measuredAt)
    try await storage.checkpointLocation(itemID: capture.itemID, window: window)
    let fixtureName = "Fixture"
    let region = Region(
      datasetYear: 2025, areaCode: "0001", level: .groupedTown,
      originalName: fixtureName, label: fixtureName, dictionaryVersion: "1")
    try await storage.finishLocation(
      itemID: capture.itemID, status: .located(measured, region),
      atMs: capture.atMs + 121_000)
    try await storage.finishLocation(
      itemID: capture.itemID, status: .located(measured, region),
      atMs: capture.atMs + 122_000)
    let snapshot = try await storage.recordSnapshot(
      .init(nowMs: capture.atMs + 121_000, offsetMinutes: 540, online: true))
    #expect(snapshot.meal?.id == meal)
    #expect(snapshot.meal?.items.first?.position?.point.lat == 1)
    guard case .decided(let decision, _) = snapshot.meal?.place else {
      Issue.record("Expected the automatic region")
      return
    }
    #expect(decision.origin == .auto)
    #expect(decision.region?.level == .group)
    let kinds = try await storage.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT kind FROM outbox WHERE account_id = ? ORDER BY kind", arguments: [owner])
    }
    #expect(kinds == ["locate", "place", "save"])
    let paired = try await storage.read { db, owner in
      try Row.fetchAll(
        db,
        sql: "SELECT kind, body FROM outbox WHERE account_id = ? AND kind IN ('locate', 'place')",
        arguments: [owner]
      ).reduce(into: [String: Data]()) { $0[$1["kind"]] = $1["body"] }
    }
    for (kind, bytes) in paired { try Self.exportWire(bytes, fixture: "late-" + kind) }

  }

  /// Keeps an earlier meal's place when the same draft's competing save chose another shop.
  @Test func competingSaveInAnotherMealOnlyKeepsTheLaterShopAsAnArchivedOperation() async throws {
    let firstFolder = try Self.folder()
    let secondFolder = try Self.folder()
    defer {
      try? FileManager.default.removeItem(at: firstFolder)
      try? FileManager.default.removeItem(at: secondFolder)
    }
    let (_, firstDB) = try Self.create(firstFolder)
    let (_, secondDB) = try Self.create(secondFolder)
    let build = RecordBuild(version: "1", number: 478)
    let first = firstDB.recordStorage(ticket: Self.ticket, build: build)
    let second = secondDB.recordStorage(ticket: Self.ticket, build: build)
    let capture = try Self.capture()
    let firstMeal = try Self.recordID()
    let secondMeal = try Self.recordID()
    let bytes = try Self.jpeg()
    _ = try await first.protect(bytes, capture: capture)
    _ = try await second.protect(bytes, capture: capture)
    _ = try await first.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID,
        revision: 0, mealID: firstMeal, action: .new, basis: .automatic, count: 1,
        place: .home, shownDecisionID: nil, choice: .selected), atMs: capture.atMs)
    _ = try await second.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID,
        revision: 0, mealID: secondMeal, action: .new, basis: .switchNew, count: 1,
        place: .newShop(id: Self.recordID(), name: "Fixture Shop"), shownDecisionID: nil,
        choice: .selected), atMs: capture.atMs + 1)
    let acceptedBytes = try await first.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'save'",
        arguments: [owner])
    }
    let accepted = try APICodec.decoder().decode(SaveRecordBody.self, from: #require(acceptedBytes))
    try await second.adoptCompetingSave(accepted, atMs: capture.atMs + 2)
    let latest = try await second.recordSnapshot(
      .init(nowMs: capture.atMs + 2, offsetMinutes: 540, online: false))
    #expect(latest.meal?.id == firstMeal)
    #expect(
      try await second.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM superseded WHERE account_id = ?", arguments: [owner])
      } == 2)
    let offers = try await second.previousShops(search: .sheet(firstMeal), query: "Fixture")
    #expect(offers.shops.isEmpty)
  }

  /// Both outbound orders keep the exact choice referenced by the next saved item.
  @Test(arguments: [true, false])
  func competingSaveKeepsTheViewedPlaceBytes(placeFirst: Bool) async throws {
    let firstFolder = try Self.folder()
    let secondFolder = try Self.folder()
    defer {
      try? FileManager.default.removeItem(at: firstFolder)
      try? FileManager.default.removeItem(at: secondFolder)
    }
    let (_, firstDB) = try Self.create(firstFolder)
    let (_, secondDB) = try Self.create(secondFolder)
    let build = RecordBuild(version: "1", number: 478)
    let first = firstDB.recordStorage(ticket: Self.ticket, build: build)
    let second = secondDB.recordStorage(ticket: Self.ticket, build: build)
    let capture = try Self.capture()
    let next = try Self.capture()
    let meal = try Self.recordID()
    let bytes = try Self.jpeg()
    _ = try await first.protect(bytes, capture: capture)
    _ = try await second.protect(bytes, capture: capture)
    _ = try await first.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID, revision: 0, mealID: meal, action: .new, basis: .automatic,
        count: 1, place: .home, shownDecisionID: nil, choice: .selected),
      atMs: capture.atMs)
    _ = try await second.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID, revision: 0, mealID: meal, action: .new, basis: .automatic,
        count: 1, place: .home, shownDecisionID: nil, choice: .selected),
      atMs: capture.atMs + 1)
    let original = try #require(
      try await second.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'place'",
          arguments: [owner])
      })
    let choice = try APICodec.decoder().decode(PlaceRecordBody.self, from: original)
    let acceptedBytes = try #require(
      try await first.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'save'",
          arguments: [owner])
      })
    let accepted = try APICodec.decoder().decode(SaveRecordBody.self, from: acceptedBytes)
    _ = try await second.protect(bytes, capture: next)
    let nextTime = capture.atMs + (placeFirst ? 3 : 2)
    _ = try await second.save(
      capture: next,
      shown: .init(
        itemID: next.itemID, revision: 0, mealID: meal, action: .add, basis: .automatic,
        count: 2, place: .home, shownDecisionID: UUID(uuidString: choice.op), choice: .kept),
      atMs: nextTime)
    try await second.adoptCompetingSave(accepted, atMs: capture.atMs + (placeFirst ? 2 : 3))
    let queue = try await second.read { db, owner in
      try Data.fetchAll(
        db,
        sql:
          "SELECT body FROM outbox WHERE account_id = ? AND kind IN ('place','save') ORDER BY enqueued_at",
        arguments: [owner])
    }
    try #require(queue.count == 2)
    #expect(queue[placeFirst ? 0 : 1] == original)
    let kept = try APICodec.decoder().decode(SaveRecordBody.self, from: queue[placeFirst ? 1 : 0])
    #expect(kept.shownDecision?.decisionId == choice.op)
    #expect(kept.shownDecision?.saveId == choice.saveId)
  }

  /// Charges only active time before restart and rejects a position acquired outside the shutter deadline.
  @Test func locationRestartKeepsRemainingTimeAndRejectsExpiredMeasurement() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    let start = recordDate(capture.atMs)
    var window = FixWindow(capturedAt: start, recent: [])
    window.resume(at: start)
    try await storage.checkpointLocation(itemID: capture.itemID, window: window)
    let resumed = try #require(try await storage.locationJobs(atMs: capture.atMs + 7000).first)
    #expect(resumed.window.remaining(at: start.addingTimeInterval(7)) == 8)
    let late = try #require(
      CaptureLocation(
        latitude: 1, longitude: 2, accuracy: 5,
        measuredAt: start.addingTimeInterval(121)))
    try await storage.finishLocation(
      itemID: capture.itemID, status: .located(late, nil),
      atMs: capture.atMs + 121_000)
    #expect(try await storage.locationJobs(atMs: capture.atMs + 121_000).count == 1)
    try await storage.finishLocation(
      itemID: capture.itemID, status: .unavailable,
      atMs: capture.atMs + 121_000)
    #expect(try await storage.locationJobs(atMs: capture.atMs + 121_000).isEmpty)
  }

  /// Removes only the requested item while canceling dependent pending work and keeping the meal place.
  @Test func removingTheLastItemPreservesPlaceAndRejectsLateWork() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    let meal = try Self.recordID()
    _ = try await storage.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID, revision: 0,
        mealID: meal, action: .new, basis: .automatic, count: 1, place: .home,
        shownDecisionID: nil, choice: .selected), atMs: capture.atMs)
    let transfer = try Self.recordID()
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO transfers VALUES (?, ?, 'upload', ?, 1, ?)",
        arguments: [owner, capture.photoID.recordKey, transfer.recordKey, capture.atMs])
    }
    let result = try await storage.removeItem(
      capture.itemID,
      request: .init(nowMs: capture.atMs + 1, offsetMinutes: 540, online: false, mealID: meal))
    #expect(result.closedMeal)
    #expect(result.snapshot.band == .empty)
    #expect(result.snapshot.accountUnsentCount == 1)
    #expect(result.cancelledTransfers == [transfer])
    try await storage.finishLocation(
      itemID: capture.itemID, status: .unavailable, atMs: capture.atMs + 2)
    let bodies = try await storage.read { db, owner in
      try Row.fetchAll(
        db, sql: "SELECT kind, body FROM outbox WHERE account_id = ?", arguments: [owner]
      )
      .reduce(into: [String: Data]()) { $0[$1["kind"]] = $1["body"] }
    }
    #expect(Set(bodies.keys) == ["remove", "place"])
    let remove = try APICodec.decoder().decode(
      RemoveRecordBody.self, from: #require(bodies["remove"]))
    let place = try APICodec.decoder().decode(PlaceRecordBody.self, from: #require(bodies["place"]))
    #expect(remove.photoId == capture.photoID.recordKey)
    #expect(place.saveId != nil)
    #expect(place.decision.kind == .home)
    for (kind, bytes) in bodies { try Self.exportWire(bytes, fixture: "removal-" + kind) }
    await #expect(throws: RecordStoreError.notFound) { try await storage.originalURL(for: capture) }
  }

  /// Keeps an explicit preview download and the automatic addition in the same installation job.
  @Test func downloadedDraftIsNotAddedAgainAndSendsRollOnlyAfterSave() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    let library = TestRollLibrary()
    let roll = RecordCameraRoll(
      storage: storage, installID: try #require(capture.installID),
      library: library, nowMs: { capture.atMs + 1 })
    let first = try await roll.add(photoID: capture.photoID, intent: .download)
    #expect(first == .written(localID: "fixture-photo"))
    #expect(
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM outbox WHERE account_id = ?", arguments: [owner])
      } == 0)
    _ = try await storage.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID, revision: 0,
        mealID: Self.recordID(), action: .new, basis: .automatic, count: 1,
        place: nil, shownDecisionID: nil, choice: .automatic), atMs: capture.atMs + 2)
    let second = try await roll.add(photoID: capture.photoID, intent: .automatic)
    #expect(second == first)
    #expect(await library.additions == 1)
    let payload = try await storage.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'roll'",
        arguments: [owner])
    }
    #expect(
      try APICodec.decoder().decode(RollRecordBody.self, from: #require(payload)).localId
        == "fixture-photo")
    try Self.exportWire(#require(payload), fixture: "roll")
  }

  /// Immediate fake uses the same change-block placeholder callback as PhotoKit.
  private actor TestRollLibrary: RecordPhotoLibrary {
    var additions = 0

    /// Reports preauthorized additions.
    func authorization() async -> RecordRollAuthorization { .allowed }
    /// Grants an explicit simulated authorization request.
    func requestAuthorization() async -> RecordRollAuthorization { .allowed }
    /// Returns a successful mock addition after delivering its placeholder.
    func add(_ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void)
      async throws -> String
    {
      additions += 1
      placeholder("fixture-photo")
      return "fixture-photo"
    }
  }

  #if targetEnvironment(simulator)
    /// Reads the real simulator asset back after a write through the add-only adapter.
    /// Run in a hosted XCTest process with the add and read permissions granted by simctl.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_REAL_PHOTO_TEST"] == "1"))
    func photoKitWritesTheCaptureDateAndPosition() async throws {
      let folder = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let (_, database) = try Self.create(folder)
      let storage = database.recordStorage(
        ticket: Self.ticket, build: .init(version: "1", number: 478))
      let base = try Self.capture()
      let capture = CaptureContext(
        itemID: base.itemID, photoID: base.photoID, atMs: base.atMs,
        offsetMinutes: 540, timeZone: "Asia/Tokyo",
        position: .init(
          point: .init(lat: 1.25, lon: 2.5, accuracyM: 5), measuredAtMs: base.atMs,
          source: .device, reduced: false), appVersion: base.appVersion, build: base.build,
        installID: base.installID)
      _ = try await storage.protect(Self.jpeg(), capture: capture)
      let library = PhotoKitRecordLibrary()
      print("PhotoKit host: \(Bundle.main.bundleIdentifier ?? "unknown")")
      #expect(await library.authorization() == .allowed)
      let coordinator = RecordCameraRoll(
        storage: storage, installID: try #require(capture.installID),
        library: library, nowMs: { capture.atMs + 1 })
      guard
        case .written(let identifier) = try await coordinator.add(
          photoID: capture.photoID, intent: .download)
      else {
        Issue.record("The simulator must grant Photos add access before running this test")
        return
      }
      #expect(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized)
      let assets = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
      let asset = try #require(assets.firstObject)
      #expect(asset.creationDate == recordDate(capture.atMs))
      #expect(asset.location?.coordinate.latitude == 1.25)
      #expect(asset.location?.coordinate.longitude == 2.5)
    }
  #endif

  /// Leaves both records and Photos results alone if a removal wins while the OS write completes.
  @Test func cameraRollCompletionAfterRemovalDoesNotRequeueThePhoto() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    let install = try #require(capture.installID)
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    _ = try await storage.save(
      capture: capture,
      shown: .init(
        itemID: capture.itemID, revision: 0,
        mealID: Self.recordID(), action: .new, basis: .automatic, count: 1,
        place: nil, shownDecisionID: nil, choice: .automatic), atMs: capture.atMs)
    let submission = try #require(
      try await storage.submitRoll(photo: capture.photoID.recordKey, install: install.recordKey))
    submission.placeholder("fixture-placeholder")
    _ = try await storage.removeItem(
      capture.itemID,
      request: .init(nowMs: capture.atMs + 1, offsetMinutes: 540, online: false))
    #expect(
      try await storage.completeRoll(
        photo: capture.photoID.recordKey, install: install.recordKey,
        state: .written, localID: "fixture-placeholder", uncertain: false, atMs: capture.atMs + 2,
        submitted: true) == .unavailable)
    #expect(
      try await storage.read { db, owner in
        try String.fetchAll(
          db, sql: "SELECT kind FROM outbox WHERE account_id = ?", arguments: [owner])
      } == ["remove"])
  }

  /// Splits for a different place, still offers joining, and restores the decided home on join.
  @Test func previewSwitchKeepsTheJoinOptionAndRestoresTheMealsChosenPlace() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let first = try Self.capture()
    let meal = try Self.recordID()
    _ = try await storage.protect(Self.jpeg(), capture: first)
    _ = try await storage.save(
      capture: first,
      shown: .init(
        itemID: first.itemID, revision: 0,
        mealID: meal, action: .new, basis: .automatic, count: 1, place: .home,
        shownDecisionID: nil, choice: .selected), atMs: first.atMs)
    let next = try CaptureContext(
      itemID: Self.recordID(), photoID: Self.recordID(), atMs: first.atMs + 1000,
      offsetMinutes: first.offsetMinutes, timeZone: nil, position: nil, appVersion: "1", build: 478,
      installID: first.installID)
    let newMeal = try Self.recordID()
    let newPlace = try RecordPlace.newShop(id: Self.recordID(), name: "Fixture")
    let split = try await storage.recordSnapshot(
      .init(
        nowMs: next.atMs, offsetMinutes: 540, online: true,
        preview: .init(
          capture: next, newMealID: newMeal, cameraIntent: .init(selectedPlace: newPlace))))
    #expect(split.preview?.mealID == newMeal)
    #expect(split.preview?.basis == .otherPlace)
    #expect(split.joinOption?.mealID == meal)
    #expect(split.joinOption?.count == 2)
    let kept = try await storage.recordSnapshot(
      .init(
        nowMs: next.atMs, offsetMinutes: 540, online: true,
        preview: .init(
          capture: next, newMealID: newMeal,
          cameraIntent: .init(mode: .join, selectedPlace: newPlace))))
    #expect(kept.preview?.mealID == meal)
    #expect(kept.preview?.place == .home)
    #expect(kept.preview?.choice == .kept)
    #expect(kept.meal?.unsentCount == 1)
    #expect(kept.meal?.showsUnsent == false)
    let waiting = try await storage.recordSnapshot(
      .init(nowMs: first.atMs + 8000, offsetMinutes: 540, online: true))
    #expect(waiting.meal?.showsUnsent == true)
  }

  /// Verifies per-connection durability, foreign keys, and the released schema.
  @Test func databaseSettings() throws {
    let database = try SQLiteAccountDatabase.inMemory()
    try database.queue.read { (db: Database) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "PRAGMA foreign_keys") == 1)
      #expect(try Int.fetchOne(db, sql: "PRAGMA synchronous") == 2)
      #expect(try Int.fetchOne(db, sql: "PRAGMA fullfsync") == 1)
      for table in [
        "items", "photos", "item_photos", "meals", "memberships", "item_locations", "shops",
        "place_decisions", "removed_items", "roll_results", "usage_events", "drafts",
        "pending_fixes", "local_photos", "roll_jobs", "outbox", "outbox_items", "sync_state",
        "inbox", "transfers", "superseded",
      ] {
        #expect(try db.tableExists(table))
      }
    }
  }

  /// Reopens durable files at every interruption point and compares exact original bytes.
  @Test(arguments: [
    CaptureWritePoint.beforeSidecarWrite, .afterSidecarWrite, .beforeOriginalWrite,
    .afterOriginalWrite, .beforeOriginalRename, .afterOriginalRename, .beforeDraftCommit,
    .afterDraftCommit,
  ])
  func interruption(point: CaptureWritePoint) throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let store = try db.records(ticket: Self.ticket) { found in
      if found == point { throw CancellationError() }
    }
    #expect(throws: CancellationError.self) { try store.protect(bytes, capture: capture) }
    try db.queue.close()

    guard case .ready(let account) = try files.openExisting() else {
      Issue.record("Database did not reopen")
      return
    }
    let next = try #require(account as? SQLiteAccountDatabase).records(ticket: Self.ticket)
    let result = try next.recoverOnLaunch()
    switch point {
    case .afterOriginalRename, .beforeDraftCommit, .afterDraftCommit:
      #expect(result.drafts.map(\.capture.context.itemID) == [capture.itemID])
      let draft = try #require(result.drafts.first)
      #expect(draft.capture.context == capture)
      #expect(try Data(contentsOf: next.originalURL(for: draft.capture.context)) == bytes)
    default:
      #expect(result.drafts.isEmpty)
      let retry = try next.protect(bytes, capture: capture)
      #expect(retry.capture.context == capture)
      #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
    }
  }

  /// Retains the original while SQLite is full and restores it after space is available.
  @Test func fullDatabase() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    try db.queue.writeWithoutTransaction { connection in
      let pages = try #require(try Int.fetchOne(connection, sql: "PRAGMA page_count"))
      try connection.execute(sql: "PRAGMA max_page_count = \(pages)")
    }
    #expect(throws: DatabaseError.self) {
      try store.protect(bytes, capture: capture, preview: Data(repeating: 1, count: 50000))
    }
    try db.queue.writeWithoutTransaction { try $0.execute(sql: "PRAGMA max_page_count = 1000000") }
    let rescue = try store.recoverOnLaunch()
    #expect(rescue.drafts.first?.capture.context.itemID == capture.itemID)
    #expect(try Data(contentsOf: store.originalURL(for: capture)) == bytes)
  }

  /// A missing database starts empty and makes old captures available after a full receive.
  @Test func databaseLost() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let old = try db.records(ticket: Self.ticket)
    let oldCapture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try old.protect(bytes, capture: oldCapture)
    try db.queue.close()
    try FileManager.default.removeItem(at: files.file)
    let staleJournal = folder.appending(path: "honome.sqlite-wal")
    try Data("fixture journal".utf8).write(to: staleJournal)
    guard case .missing = try files.openExisting() else {
      Issue.record("A missing database should require sign-in")
      return
    }
    #expect(!FileManager.default.fileExists(atPath: staleJournal.path))
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
    let current = try Self.capture()
    _ = try next.protect(bytes, capture: current)
    guard let batch = try next.recoveryBatches().first else {
      Issue.record("Expected an isolated recovery batch")
      return
    }
    try Self.completeReceive(next)
    let result = try next.reconcile(batch)
    #expect(result.drafts.map(\.capture.context.itemID) == [current.itemID, oldCapture.itemID])
    #expect(try next.reconcile(batch).drafts == result.drafts)
    #expect(try Data(contentsOf: next.originalURL(for: oldCapture)) == bytes)
  }

  /// Requires the initial receive before an isolated original is ever visible.
  @Test func recoveryWaitsForFullReceive() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    _ = try store.protect(Self.jpeg(), capture: Self.capture())
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    #expect(throws: RecordStoreError.recoveryNotReady) { try next.reconcile(batch) }
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
  }

  /// A corrupt database is isolated, the remembered owner can keep recording, and old drafts stay separate.
  @Test func databaseCorrupt() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let old = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try old.protect(bytes, capture: capture)
    try db.queue.close()
    try Data("invalid database".utf8).write(to: files.file)
    guard case .unreadable("corruptDatabase") = try files.openExisting() else {
      Issue.record("The corrupt database should require isolation")
      return
    }
    try files.quarantine(at: .now)
    guard case .unreadable("interruptedRecovery") = try files.openExisting() else {
      Issue.record("The interrupted replacement should continue")
      return
    }
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
    let new = try Self.capture()
    _ = try next.protect(bytes, capture: new)
    #expect(try next.recoverOnLaunch().drafts.first?.capture.context == new)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(
      try next.reconcile(batch).drafts.map(\.capture.context.itemID) == [
        new.itemID, capture.itemID,
      ])
  }

  /// Keeps preview choices and revision in SQLite and rejects stale tickets.
  @Test func editsAndAccountBoundary() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    let before = try Data(contentsOf: capture.name.sidecar(in: store.captures))
    let changed = try store.updateDraft(
      itemID: capture.itemID, expectedRevision: 0, preview: Data([1, 2]))
    #expect(changed.revision == 1)
    #expect(try Data(contentsOf: capture.name.sidecar(in: store.captures)) == before)
    #expect(throws: RecordStoreError.staleRevision) {
      try store.updateDraft(itemID: capture.itemID, expectedRevision: 0, preview: nil)
    }
    #expect(try store.recoverOnLaunch().drafts == [changed])
    try db.saveSignOut(generation: 2, at: .now)
    #expect(throws: RecordStoreError.wrongSession) { try store.recoverOnLaunch() }
    #expect(throws: RecordStoreError.wrongSession) { try store.originalURL(for: capture) }
  }

  /// Recovers the original and the full pending save without changing IDs or outbound bytes.
  @Test(arguments: ["healthy", "badPhoto", "missingMeal"])
  func readableQueueRecovery(oldDatabase: String) throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let saveID = try Self.recordID()
    let save = saveID.uuidString.lowercased()
    let meal = UUID().uuidString.lowercased()
    let original = try store.protect(bytes, capture: capture)
    let raw = Data(
      """
      { "kind":"save", "owner":"\(Self.ticket.accountId)", "op":"\(save)", "saveId":"\(save)",
        "item":{"itemId":"\(capture.name.item)"},
        "photo":{"photoId":"\(capture.name.photo)", "sha256":"\(original.capture.photo.sha256)",
          "byteCount":\(bytes.count)}, "future":true }
      """.utf8)
    _ = try store.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: saveID) {
      db, owner, draft in
      try Self.savedRows(db, owner: owner, draft: draft, saveID: saveID)
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try db.execute(
        sql: """
          INSERT INTO memberships VALUES (?, ?, ?, ?, ?, 'new', 'automatic', 2, NULL, NULL, 'automatic', 1)
          """, arguments: [owner, capture.name.item, save, meal, save])
      try db.execute(
        sql: """
          INSERT INTO item_locations (account_id, item_id, op, save_id, state)
          VALUES (?, ?, ?, ?, 'pending')
          """, arguments: [owner, capture.name.item, save, save])
      try db.execute(
        sql: """
          INSERT INTO outbox (account_id, op, kind, save_id, meal_id, body, enqueued_at,
            attempts, next_at, build, accepted_seq)
          VALUES (?, ?, 'save', ?, ?, ?, 1, 1, 1, 478, 8)
          """, arguments: [owner, save, save, meal, raw])
      try db.execute(
        sql: "INSERT INTO outbox_items VALUES (?, ?, ?)",
        arguments: [owner, save, capture.name.item])
    }
    if oldDatabase == "badPhoto" {
      try db.queue.write {
        try $0.execute(
          sql: "UPDATE photos SET sha256 = ?", arguments: [String(repeating: "b", count: 64)])
      }
    } else if oldDatabase == "missingMeal" {
      try db.queue.writeWithoutTransaction { sql in
        try sql.execute(sql: "PRAGMA foreign_keys=OFF")
        try sql.execute(sql: "DELETE FROM meals")
      }
    }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    if oldDatabase != "healthy" {
      let result = try next.reconcile(batch)
      #expect(result.damagedPhotoIDs.isEmpty)
      #expect(result.drafts.map(\.capture.context.itemID) == [capture.itemID])
      #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
      #expect(
        try next.read { sql, _ in try Int.fetchOne(sql, sql: "SELECT count(*) FROM items") } == 0)
      return
    }
    #expect(try next.reconcile(batch).drafts.isEmpty)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
    let row = try next.read { db, owner in
      try Row.fetchOne(
        db,
        sql: """
          SELECT body, accepted_seq, replay_order FROM outbox WHERE account_id = ? AND op = ?
          """, arguments: [owner, save])
    }
    #expect(row?["body"] as Data? == raw)
    #expect(row?["accepted_seq"] as Int? == nil)
    #expect(row?["replay_order"] as Int? == 8)
  }

  /// Restores an independently queued place change after its meal is received.
  @Test func standalonePlaceRecovery() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let id = try Self.recordID().uuidString.lowercased()
    let meal = try Self.recordID().uuidString.lowercased()
    let capture = try Self.capture()
    let itemID = capture.name.item
    let raw = Data(
      """
      {"kind":"place","owner":"\(Self.ticket.accountId)","op":"\(id)","saveId":null,
       "decision":{"decisionId":"\(id)","mealId":"\(meal)"},"shop":null}
      """.utf8)
    try store.write { db, owner in
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try db.execute(
        sql: """
          INSERT INTO place_decisions (account_id, decision_id, meal_id, kind, origin, surface, selected_at, depth)
          VALUES (?, ?, ?, 'home', 'user', 'sheet', 1, 1)
          """, arguments: [owner, id, meal])
      try db.execute(
        sql: """
          INSERT INTO outbox (account_id, op, kind, meal_id, body, enqueued_at, attempts, next_at, build)
          VALUES (?, ?, 'place', ?, ?, 1, 0, 1, 478)
          """, arguments: [owner, id, meal, raw])
      try db.execute(
        sql: "INSERT INTO outbox_items VALUES (?, ?, ?)", arguments: [owner, id, itemID])
    }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let photo = try CaptureImage(Self.jpeg(), decode: false).photo
    let restored = RecordDraft(
      capture: .init(
        version: 1, ownerID: Self.owner, context: capture, photo: photo, savedID: nil))
    let saveID = try Self.recordID()
    let save = saveID.uuidString.lowercased()
    try next.write { db, owner in
      try Self.savedRows(db, owner: owner, draft: restored, saveID: saveID)
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try db.execute(
        sql: """
          INSERT INTO memberships VALUES (?, ?, ?, ?, ?, 'new', 'automatic', 2, NULL, NULL, 'automatic', 1)
          """, arguments: [owner, itemID, save, meal, save])
    }
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    let queued = try next.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [owner, id])
    }
    #expect(queued == raw)
  }

  /// Ensures deletion records precede recovery and a previously received save is only reattached.
  @Test func oldRemovalsAndExistingItems() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let deleted = try Self.capture()
    let arrived = try Self.capture()
    let saveID = try Self.recordID()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: deleted)
    try store.write { db, owner in
      try db.execute(
        sql: "INSERT INTO removed_items VALUES (?, ?, ?, 1, NULL, ?)",
        arguments: [owner, deleted.name.item, UUID().uuidString.lowercased(), deleted.name.photo])
      try db.execute(
        sql: "DELETE FROM drafts WHERE account_id = ? AND item_id = ?",
        arguments: [owner, deleted.name.item])
    }
    let existing = try store.protect(bytes, capture: arrived)
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    #expect(try next.recoveryRemovals(in: batch).map(\.itemID) == [deleted.name.item])
    try next.write { db, owner in
      try Self.savedRows(db, owner: owner, draft: existing, saveID: saveID)
      try db.execute(
        sql: "INSERT INTO removed_items VALUES (?, ?, ?, 1, 2, ?)",
        arguments: [owner, deleted.name.item, UUID().uuidString.lowercased(), deleted.name.photo])
    }
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    #expect(try Data(contentsOf: next.originalURL(for: arrived)) == bytes)
    #expect(try !FileManager.default.fileExists(atPath: next.originalURL(for: deleted).path))
    #expect(try next.recoveryBatches().isEmpty)
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
  }

  /// Restores a complete isolated draft including remaining measurement and the prior roll job.
  @Test func completeDraftRecovery() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    let revised = try store.updateDraft(
      itemID: capture.itemID, expectedRevision: 0, preview: Data([7, 8]))
    try store.write { db, owner in
      try db.execute(
        sql: """
          UPDATE pending_fixes SET deadline_at = ?, remaining_ms = 8000, started_at = ?, candidate = NULL
          WHERE account_id = ? AND item_id = ?
          """,
        arguments: [capture.atMs + 120000, capture.atMs + 2000, owner, capture.name.item])
      try db.execute(
        sql: "INSERT INTO roll_jobs VALUES (?, ?, ?, 'download', 'pending', 1, 0, NULL, NULL)",
        arguments: [owner, capture.name.photo, capture.installID?.uuidString.lowercased()])
    }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.first == revised)
    let restored = try next.read { db, owner in
      let remaining = try Int.fetchOne(
        db, sql: "SELECT remaining_ms FROM pending_fixes WHERE account_id = ? AND item_id = ?",
        arguments: [owner, capture.name.item])
      let submitted = try Bool.fetchOne(
        db, sql: "SELECT submitted FROM roll_jobs WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, capture.name.photo])
      return (remaining, submitted)
    }
    #expect(restored.0 == 8000)
    #expect(restored.1 == true)
  }

  /// Restores an orphan with neither a readable database nor a sidecar using file time.
  @Test func originalOnlyAndNoCameraRoll() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    try FileManager.default.removeItem(at: capture.name.sidecar(in: store.captures))
    try db.queue.close()
    try FileManager.default.removeItem(at: files.file)
    guard case .missing = try files.openExisting() else {
      Issue.record("Expected missing database")
      return
    }
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(
      ticket: Self.ticket, build: RecordBuild(version: "2.3", number: 999))
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    let draft = try #require(next.reconcile(batch).drafts.first)
    #expect(draft.capture.context.itemID == capture.itemID)
    #expect(draft.capture.context.photoID == capture.photoID)
    #expect(draft.capture.context.clockSource == .file)
    #expect(draft.capture.context.offsetMinutes == nil)
    #expect(draft.suppressAutomaticRoll)
    #expect(draft.capture.context.recoveredWithoutSidecar == true)
    #expect(draft.capture.context.appVersion == "2.3")
    #expect(draft.capture.context.build == 999)
    #expect(
      draft.capture.context.installID?.uuidString.lowercased()
        == (try replacement.queue.read {
          try String.fetchOne($0, sql: "SELECT install_id FROM install")
        }))
    #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
  }

  /// A damaged original releases the editing slot while keeping any remaining bytes.
  @Test(arguments: [true, false])
  func damagedDraftReleasesEditingSlot(missing: Bool) throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    let url = try store.originalURL(for: capture)
    let damage = Data([0, 1, 2])
    if missing { try FileManager.default.removeItem(at: url) } else { try damage.write(to: url) }
    let result = try store.recoverOnLaunch()
    #expect(result.drafts.isEmpty)
    #expect(result.damagedPhotoIDs == [capture.photoID])
    #expect(
      try store.read { db, _ in try store.draftRow(db, name: capture.name)?.status } == "damaged")
    let replacement = try Self.capture()
    #expect(try store.protect(bytes, capture: replacement).capture.context == replacement)
    if !missing { #expect(try Data(contentsOf: url) == damage) }
    #expect(FileManager.default.fileExists(atPath: capture.name.sidecar(in: store.captures).path))
  }

  /// SQLite knows enough to recreate a missing sidecar without dropping preview choices.
  @Test func missingSidecarUsesDraft() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let draft = try store.protect(bytes, capture: capture, preview: Data([9]))
    let sidecar = capture.name.sidecar(in: store.captures)
    try FileManager.default.removeItem(at: sidecar)
    let result = try store.recoverOnLaunch()
    #expect(result.drafts == [draft])
    #expect(result.damagedPhotoIDs.isEmpty)
    #expect(try store.readSidecar(capture.name, in: store.captures) == draft.capture)
  }

  /// An isolated original is usable even if its old draft metadata cannot decode.
  @Test func unreadableArchivedDraftUsesOriginal() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let old = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try old.protect(bytes, capture: capture)
    try db.queue.write { try $0.execute(sql: "UPDATE drafts SET metadata = X'00'") }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    try Self.completeReceive(next)
    let batch = try #require(next.recoveryBatches().first)
    let result = try next.reconcile(batch)
    #expect(result.damagedPhotoIDs.isEmpty)
    #expect(result.drafts.map(\.capture.context.itemID) == [capture.itemID])
    #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
  }

  /// A malformed live draft does not prevent a healthy recovered draft from opening.
  @Test func unreadableLiveDraftDoesNotBlockOtherDrafts() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    try db.queue.write {
      try $0.execute(sql: "UPDATE drafts SET metadata = X'00', status = 'recovered'")
    }
    let replacement = try Self.capture()
    _ = try store.protect(bytes, capture: replacement)
    let result = try store.recoverOnLaunch()
    #expect(result.drafts.map(\.capture.context.itemID) == [replacement.itemID])
    #expect(result.damagedPhotoIDs == [capture.photoID])
  }

  /// A conflicting saved association releases the old draft's editing slot.
  @Test func savedItemWithAnotherPhotoKeepsOldDraftOutOfEditing() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let old = try Self.capture()
    let bytes = try Self.jpeg()
    let draft = try store.protect(bytes, capture: old)
    let another = CaptureContext(
      itemID: old.itemID, photoID: try Self.recordID(), atMs: old.atMs,
      offsetMinutes: old.offsetMinutes, timeZone: old.timeZone, position: old.position,
      appVersion: old.appVersion, build: old.build, installID: old.installID)
    let save = try Self.recordID()
    try store.write { sql, owner in
      let saved = RecordDraft(
        capture: .init(
          version: 1, ownerID: Self.owner, context: another, photo: draft.capture.photo,
          savedID: save))
      try Self.savedRows(sql, owner: owner, draft: saved, saveID: save)
    }
    #expect(try store.recoverOnLaunch().damagedPhotoIDs == [old.photoID])
    #expect(try store.read { db, _ in try store.draftRow(db, name: old.name)?.status } == "damaged")
    let next = try Self.capture()
    #expect(try store.protect(bytes, capture: next).capture.context.itemID == next.itemID)
  }

  /// Retaking after an interrupted draft commit discards both durable files.
  @Test(arguments: [false, true])
  func discardBeforeDraftIsCommitted(noSpaceForDiscard: Bool) throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let capture = try Self.capture()
    let store = try db.records(ticket: Self.ticket) { point in
      if point == .beforeDraftCommit { throw POSIXError(.ENOSPC) }
    }
    #expect(throws: POSIXError(.ENOSPC)) {
      try store.protect(Self.jpeg(), capture: capture)
    }
    let restarted = try db.records(ticket: Self.ticket) { point in
      if noSpaceForDiscard && point == .beforeDiscardCommit { throw POSIXError(.ENOSPC) }
    }
    try restarted.discard(capture: capture, expectedRevision: 0)
    #expect(try restarted.recoverOnLaunch().drafts.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: capture.name.sidecar(in: store.captures).path))
  }

  /// Corrupt only the drafts root page so the account tables can still be read.
  @Test func damagedRecordTableIsDetectedAtOpen() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let start = try db.queue.read { sql -> UInt64 in
      let page = try #require(
        try Int.fetchOne(sql, sql: "SELECT rootpage FROM sqlite_schema WHERE name = 'drafts'"))
      let size = try #require(try Int.fetchOne(sql, sql: "PRAGMA page_size"))
      return UInt64((page - 1) * size)
    }
    try db.queue.close()
    let handle = try FileHandle(forWritingTo: files.file)
    try handle.seek(toOffset: start)
    try handle.write(contentsOf: Data([0]))
    try handle.close()
    guard case .unreadable("corruptDatabase") = try files.openExisting() else {
      Issue.record("A corrupt records page must enter quarantine")
      return
    }
  }

  /// Startup does not decode saved originals, which will be checked on demand.
  @Test func startupDefersSavedOriginalVerification() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let save = try Self.recordID()
    _ = try store.protect(Self.jpeg(), capture: capture)
    _ = try store.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: save) {
      try Self.savedRows($0, owner: $1, draft: $2, saveID: save)
    }
    try Data([0]).write(to: store.originalURL(for: capture))
    #expect(try store.recoverOnLaunch().damagedPhotoIDs.isEmpty)
  }

  /// Reopened, zero-length SQLite files are recoverable as corrupted databases.
  @Test func emptyDatabaseIsRecoverable() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = SQLiteAccountFiles(folder: folder)
    try Data().write(to: files.file)
    guard case .unreadable("corruptDatabase") = try files.openExisting() else {
      Issue.record("A zero-length database must enter quarantine")
      return
    }
  }

  /// An unowned sidecar left before the original rename is cleaned up by startup.
  @Test func interruptedSidecarDoesNotRemain() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let store = try db.records(ticket: Self.ticket) { point in
      if point == .beforeOriginalWrite { throw POSIXError(.ENOSPC) }
    }
    #expect(throws: POSIXError(.ENOSPC)) { try store.protect(bytes, capture: capture) }
    let sidecar = capture.name.sidecar(in: store.captures)
    #expect(FileManager.default.fileExists(atPath: sidecar.path))
    #expect(try store.recoverOnLaunch().drafts.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: sidecar.path))
  }

  /// Discarding a recovered photo also removes a duplicate left by an interrupted reconciliation.
  @Test func discardRemovesIsolatedDuplicate() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let capture = try Self.capture()
    let old = try db.records(ticket: Self.ticket)
    let bytes = try Self.jpeg()
    let draft = try old.protect(bytes, capture: capture)
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let store = try replacement.records(ticket: Self.ticket)
    try Self.completeReceive(store)
    let batch = try #require(store.recoveryBatches().first)
    // The new copy was published before the app was killed, but the old copy remains.
    try store.publishCapture(draft.capture, bytes: bytes, in: store.captures)
    let reopened = try #require(store.recoverOnLaunch().drafts.first)
    try store.discard(capture: capture, expectedRevision: reopened.revision)
    #expect(try store.reconcile(batch).drafts.isEmpty)
    #expect(
      !FileManager.default.fileExists(
        atPath: capture.name.original(in: store.captureFolder(in: batch.tree)).path))
  }

  /// Optional metadata failures do not reject good image bytes.
  @Test func invalidOptionalCaptureMetadata() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let base = try Self.capture()
    let invalid = CaptureContext(
      itemID: base.itemID, photoID: base.photoID, atMs: base.atMs, offsetMinutes: -841,
      timeZone: "Invalid/Zone",
      position: .init(
        point: .init(lat: 91, lon: 0, accuracyM: nil), measuredAtMs: nil,
        source: .device, reduced: false),
      appVersion: base.appVersion, build: base.build, installID: base.installID)
    let draft = try store.protect(Self.jpeg(), capture: invalid)
    #expect(draft.capture.context.offsetMinutes == nil)
    #expect(draft.capture.context.timeZone == nil)
    #expect(draft.capture.context.position == nil)
  }

  /// JPEG and HEIC with intact headers can still be missing the end of their data.
  @Test(arguments: ["public.jpeg", "public.heic"])
  func truncatedContainer(type: String) throws {
    let data = try Self.image(type: type)
    #expect(throws: Never.self) { try CaptureImage(data, decode: true) }
    #expect(throws: RecordStoreError.invalidOriginal) {
      try CaptureImage(Data(data.dropLast(8)), decode: true)
    }
  }

  /// Operations use the background actor and isolate a database found corrupt in use.
  @MainActor
  @Test func runtimeCorruptionQuarantinesTheDatabase() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let storage = db.recordStorage(ticket: Self.ticket, build: .init(version: "1", number: 478))
    let onMain = try await storage.read { _, _ in Thread.isMainThread }
    #expect(!onMain)
    let capture = try Self.capture()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    await #expect(throws: RecordStoreError.databaseQuarantined) {
      try await storage.write { _, _ -> Void in
        throw DatabaseError(resultCode: .SQLITE_CORRUPT)
      }
    }
    guard case .unreadable("interruptedRecovery") = try files.openExisting() else {
      Issue.record("The runtime failure must leave an isolated database for account launch")
      return
    }
    let (_, replacement) = try Self.create(folder)
    let new = try replacement.records(ticket: Self.ticket)
    #expect(try new.recoveryBatches().count == 1)
  }

  /// The newest orphan receives the single editing slot, independent of filename order.
  @Test func orphanEditingSlotUsesCaptureOrder() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let bytes = try Self.jpeg()
    let photo = try CaptureImage(bytes, decode: false).photo
    let ids = try [Self.recordID(), Self.recordID()].sorted { $0.uuidString < $1.uuidString }
    let earlier = CaptureContext(
      itemID: ids[0], photoID: try Self.recordID(), atMs: 1000,
      offsetMinutes: nil, timeZone: nil, position: nil, appVersion: "1", build: 478,
      installID: UUID())
    let later = CaptureContext(
      itemID: ids[1], photoID: try Self.recordID(), atMs: 2000,
      offsetMinutes: nil, timeZone: nil, position: nil, appVersion: "1", build: 478,
      installID: UUID())
    for capture in [earlier, later] {
      try store.publishCapture(
        .init(version: 1, ownerID: Self.owner, context: capture, photo: photo, savedID: nil),
        bytes: bytes, in: store.captures)
    }
    #expect(
      try store.recoverOnLaunch().drafts.map(\.capture.context.itemID) == [
        later.itemID, earlier.itemID,
      ])
    #expect(
      try store.read { db, _ in try store.draftRow(db, name: later.name)?.status } == "editing")
  }

  /// One save can own several items, while received enums stay out of the SQLite schema.
  @Test func sharedSaveAndEvolvingReceivedValues() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let save = try Self.recordID()
    let draft = try store.protect(Self.jpeg(), capture: capture)
    let item = try Self.recordID().uuidString.lowercased()
    let meal = try Self.recordID().uuidString.lowercased()
    try store.write { sql, owner in
      try Self.savedRows(sql, owner: owner, draft: draft, saveID: save)
      try sql.execute(
        sql: """
          INSERT INTO items SELECT account_id, ?, save_id, at, offset_min, zone, 'user', wall_time,
            saved_at, method, platform, app_version, build, install_id FROM items
          WHERE account_id = ? AND item_id = ?
          """, arguments: [item, owner, capture.name.item])
      try sql.execute(
        sql: "INSERT INTO item_photos VALUES (?, ?, ?, 0, ?)",
        arguments: [owner, item, capture.name.photo, save.uuidString.lowercased()])
      try sql.execute(sql: "UPDATE photos SET clock_source = 'user'")
      try sql.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try sql.execute(
        sql: """
          INSERT INTO place_decisions (account_id, decision_id, meal_id, kind, origin, surface, selected_at, depth, area_code)
          VALUES (?, ?, ?, 'futureKind', 'user', 'sheet', 0, 0, '012')
          """, arguments: [owner, item, meal])
    }
    #expect(
      try store.read { sql, _ in try Int.fetchOne(sql, sql: "SELECT count(*) FROM item_photos") }
        == 2)
  }

  /// Rendering or transferring a saved original checks the stored digest after the fast startup.
  @Test func verifiesSavedOriginalOnDemand() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let raw = try db.records(ticket: Self.ticket)
    let storage = db.recordStorage(ticket: Self.ticket, build: .init(version: "1", number: 478))
    let capture = try Self.capture()
    let save = try Self.recordID()
    _ = try await storage.protect(Self.jpeg(), capture: capture)
    _ = try await storage.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: save)
    {
      try Self.savedRows($0, owner: $1, draft: $2, saveID: save)
    }
    #expect(try await storage.originalURL(for: capture) == raw.originalURL(for: capture))
    try Data([0]).write(to: raw.originalURL(for: capture))
    #expect(try await storage.recoverOnLaunch().damagedPhotoIDs.isEmpty)
    await #expect(throws: RecordStoreError.invalidOriginal) {
      try await storage.originalURL(for: capture)
    }
  }

  /// A tombstone also clears a sidecar left after the original was already unlinked.
  @Test func startupFinishesTombstoneCleanupWithoutOriginal() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let save = try Self.recordID()
    _ = try store.protect(Self.jpeg(), capture: capture)
    _ = try store.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: save) {
      try Self.savedRows($0, owner: $1, draft: $2, saveID: save)
    }
    try store.write { sql, owner in
      try sql.execute(
        sql: "INSERT INTO removed_items VALUES (?, ?, ?, 1, NULL, ?)",
        arguments: [owner, capture.name.item, save.uuidString.lowercased(), capture.name.photo])
    }
    try FileManager.default.removeItem(at: store.originalURL(for: capture))
    #expect(try store.recoverOnLaunch().drafts.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: capture.name.sidecar(in: store.captures).path))
    #expect(
      try store.read { sql, _ in try Int.fetchOne(sql, sql: "SELECT count(*) FROM local_photos") }
        == 0)
  }

  /// Measures whether a full decode exposes interior damage and verifies the digest rejects it.
  @Test(arguments: ["public.jpeg", "public.heic"])
  func interiorImageDamage(type: String) throws {
    let bytes = try Self.image(type: type, width: 512, height: 384, patterned: true)
    let manifest = try CaptureImage(bytes, decode: true).photo
    var modified = bytes
    let start = bytes.count / 2
    modified.replaceSubrange(
      start..<(start + bytes.count / 20), with: Data(count: bytes.count / 20))
    #expect(!manifest.matches(modified))
    let detected = (try? CaptureImage(modified, decode: true)) == nil
    print(
      "Interior damage, \(type): \(detected ? "detected by decode" : "detected by digest only")")
  }

  #if os(macOS)
    /// Times account database opening and startup reconciliation with 300 originals on disk.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_STORE_BENCHMARK"] == "1"))
    func startupWith300Originals() throws {
      let folder = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let (files, db) = try Self.create(folder)
      let store = try db.records(ticket: Self.ticket)
      let bytes = try Self.image(type: "public.jpeg", width: 1920, height: 1440, patterned: true)
      let knownPhoto = try CaptureImage(bytes, decode: false).photo
      let exemplar = folder.appending(path: "fixture.jpeg")
      try bytes.write(to: exemplar)
      let editing = try Self.capture()
      _ = try store.protect(bytes, capture: editing)
      for _ in 0..<299 {
        let capture = try Self.capture()
        let save = try Self.recordID()
        let manifest = ProtectedCapture(
          version: 1, ownerID: Self.owner, context: capture, photo: knownPhoto, savedID: save)
        try FileManager.default.copyItem(
          at: exemplar, to: capture.name.original(in: store.captures))
        try JSONEncoder().encode(manifest).write(to: capture.name.sidecar(in: store.captures))
        try store.write { sql, owner in
          try Self.savedRows(sql, owner: owner, draft: .init(capture: manifest), saveID: save)
        }
      }
      try db.queue.close()

      var scans: [Double] = []
      var totals: [Double] = []
      for _ in 0..<5 {
        let start = DispatchTime.now().uptimeNanoseconds
        guard case .ready(let account) = try files.openExisting() else {
          Issue.record("Expected a readable benchmark database")
          return
        }
        let reopened = try #require(account as? SQLiteAccountDatabase)
        let active = try reopened.records(ticket: Self.ticket)
        let scan = DispatchTime.now().uptimeNanoseconds
        let result = try active.recoverOnLaunch()
        let end = DispatchTime.now().uptimeNanoseconds
        #expect(result.drafts.map(\.capture.context.itemID) == [editing.itemID])
        #expect(result.damagedPhotoIDs.isEmpty)
        scans.append(Double(end - scan) / 1_000_000)
        totals.append(Double(end - start) / 1_000_000)
        try reopened.queue.close()
      }
      print(
        "Mac capture benchmark: 300 × \(bytes.count) bytes; scan ms \(scans); open and scan ms \(totals)"
      )
    }
  #endif

  /// Verifies a file-system space failure leaves the original retryable in memory.
  @Test func fullFileSystem() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let failing = try db.records(ticket: Self.ticket) { reached in
      if reached == .beforeOriginalWrite { throw POSIXError(.ENOSPC) }
    }
    #expect(throws: POSIXError(.ENOSPC)) { try failing.protect(bytes, capture: capture) }
    #expect(try failing.recoverOnLaunch().drafts.isEmpty)
    let healthy = try db.records(ticket: Self.ticket)
    #expect(try healthy.protect(bytes, capture: capture).capture.context == capture)
    #expect(try Data(contentsOf: healthy.originalURL(for: capture)) == bytes)
    #expect(RecordStore.requiredCaptureCapacity(recentOriginalSizes: []) == 80 * 1024 * 1024)
  }

  #if os(macOS)
    /// Verifies that process death on either side of removal never revives a committed tombstone.
    @Test(arguments: RecordMutationBoundary.allCases)
    func removalProcessDeath(point: RecordMutationBoundary) async throws {
      let folder: URL = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let capture: CaptureContext = try Self.capture()
      let bytes: Data = try Self.jpeg()
      let meal: UUID = try Self.recordID()
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [
          folder = folder as URL, bytes = bytes as Data, capture = capture as CaptureContext,
          meal = meal as UUID, point
        ] in
        let (_, database) = try RecordStorageTests.create(folder)
        let store = try database.records(
          ticket: RecordStorageTests.ticket, build: .init(version: "1", number: 478))
        _ = try store.protect(bytes, capture: capture)
        _ = try store.save(
          capture: capture,
          shown: .init(
            itemID: capture.itemID, revision: 0,
            mealID: meal, action: .new, basis: .automatic, count: 1, place: nil,
            shownDecisionID: nil,
            choice: .automatic), atMs: capture.atMs)
        _ = try store.removeItem(
          capture.itemID,
          request: .init(nowMs: capture.atMs + 1, offsetMinutes: 540, online: false)
        ) { reached in
          if reached == point {
            kill(getpid(), SIGKILL)
            while true { pause() }
          }
        }
      }
      guard case .ready(let account) = try SQLiteAccountFiles(folder: folder).openExisting() else {
        Issue.record("Expected a readable database after SIGKILL")
        return
      }
      let store = try #require(account as? SQLiteAccountDatabase).records(ticket: Self.ticket)
      #expect(try store.recoverOnLaunch().drafts.isEmpty)
      let tombstone = try store.read { db, _ in try store.removed(db, name: capture.name) }
      #expect(tombstone == (point == .afterCommit))
      let original = try store.originalURL(for: capture)
      #expect(FileManager.default.fileExists(atPath: original.path) == (point == .beforeCommit))
    }

    /// Crashing at the place transaction boundary keeps the old place or the complete new decision.
    @Test(arguments: RecordMutationBoundary.allCases)
    func placeChangeProcessDeath(point: RecordMutationBoundary) async throws {
      let folder: URL = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let capture: CaptureContext = try Self.capture()
      let bytes: Data = try Self.jpeg()
      let meal: UUID = try Self.recordID()
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [
          folder = folder as URL, bytes = bytes as Data, capture = capture as CaptureContext,
          meal = meal as UUID, point
        ] in
        let (_, database) = try RecordStorageTests.create(folder)
        let store = try database.records(
          ticket: RecordStorageTests.ticket, build: .init(version: "1", number: 478))
        _ = try store.protect(bytes, capture: capture)
        _ = try store.save(
          capture: capture,
          shown: .init(
            itemID: capture.itemID, revision: 0,
            mealID: meal, action: .new, basis: .automatic, count: 1, place: .home,
            shownDecisionID: nil, choice: .selected), atMs: capture.atMs)
        let parent = try store.read { db, _ in try store.decisionWinner(db, meal: meal.recordKey) }
        _ = try store.changeMealPlace(
          mealID: meal,
          shownDecisionID: parent.flatMap { UUID(uuidString: $0.op) }, place: .noPlace,
          atMs: capture.atMs + 1
        ) {
          if $0 == point {
            kill(getpid(), SIGKILL)
            while true { pause() }
          }
        }
      }
      guard case .ready(let account) = try SQLiteAccountFiles(folder: folder).openExisting() else {
        Issue.record("Expected a readable database after SIGKILL")
        return
      }
      let store = try #require(account as? SQLiteAccountDatabase).records(ticket: Self.ticket)
      let choice = try store.read { db, _ in try store.decisionWinner(db, meal: meal.recordKey) }
      #expect(
        choice?.decision.kind == (point == .afterCommit ? PlaceRecordBodyDecisionKind.none : .home))
      #expect(choice?.decision.depth == (point == .afterCommit ? 2 : 1))
      #expect(
        try store.read { db, owner in
          try Int.fetchOne(
            db, sql: "SELECT count(*) FROM outbox WHERE account_id = ? AND kind = 'place'",
            arguments: [owner])
        } == (point == .afterCommit ? 2 : 1))
    }

    /// A process loss before asking leaves the download pending; after Photos it is uncertain.
    @Test(arguments: [false, true])
    func cameraRollProcessDeath(afterAdding: Bool) async throws {
      let folder: URL = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let capture: CaptureContext = try Self.capture()
      let bytes: Data = try Self.jpeg()
      let install: UUID = try #require(capture.installID)
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [
          folder = folder as URL, bytes = bytes as Data, capture = capture as CaptureContext,
          install = install as UUID, afterAdding
        ] in
        let (_, database) = try RecordStorageTests.create(folder)
        let storage = database.recordStorage(
          ticket: RecordStorageTests.ticket, build: .init(version: "1", number: 478))
        _ = try await storage.protect(bytes, capture: capture)
        let library = InterruptedRollLibrary(afterAdding: afterAdding)
        let roll = RecordCameraRoll(storage: storage, installID: install, library: library)
        _ = try await roll.add(photoID: capture.photoID, intent: .download)
        if !afterAdding { _ = await roll.requestPermission() }
      }
      guard case .ready(let account) = try SQLiteAccountFiles(folder: folder).openExisting() else {
        Issue.record("Expected a readable database after SIGKILL")
        return
      }
      let db = try #require(account as? SQLiteAccountDatabase)
      let storage = db.recordStorage(ticket: Self.ticket, build: .init(version: "1", number: 478))
      let library = TestRollLibrary()
      let roll = RecordCameraRoll(storage: storage, installID: install, library: library)
      _ = try await roll.resume()
      let status = try await storage.read { db, owner in
        try String.fetchOne(
          db, sql: "SELECT state FROM roll_jobs WHERE account_id = ?", arguments: [owner])
      }
      #expect(status == (afterAdding ? "failed" : "written"))
      #expect(await library.additions == (afterAdding ? 0 : 1))
      if afterAdding {
        let local = try await storage.read { db, owner in
          try Row.fetchOne(
            db, sql: "SELECT uncertain, local_id FROM roll_jobs WHERE account_id = ?",
            arguments: [owner]
          ).map { ($0["uncertain"] as Bool, $0["local_id"] as String?) }
        }
        #expect(local?.0 == true)
        #expect(local?.1 == "interrupted-asset")
      }
    }

    /// Simulates termination inside either the authorization prompt or a completed Photos change.
    private struct InterruptedRollLibrary: RecordPhotoLibrary {
      let afterAdding: Bool

      /// Enters the correct interruption phase.
      func authorization() async -> RecordRollAuthorization {
        afterAdding ? .allowed : .notDetermined
      }

      /// Stops before any authorization decision can be returned.
      func requestAuthorization() async -> RecordRollAuthorization {
        stopProcess()
      }

      /// Records an OS placeholder and stops before the database can record success.
      func add(_ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void)
        async throws -> String
      {
        placeholder("interrupted-asset")
        stopProcess()
      }

      /// Waits for signal delivery instead of returning a fake completion.
      private func stopProcess() -> Never {
        kill(getpid(), SIGKILL)
        while true { pause() }
      }
    }

    /// Stops a separate test process without running any defer, closing, or rollback handlers.
    @Test(arguments: CaptureWritePoint.allCases)
    func processDeath(point: CaptureWritePoint) async throws {
      let folder: URL = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let capture: CaptureContext = try Self.capture()
      let bytes: Data = try Self.jpeg()
      let saveID: UUID = try Self.recordID()
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [
          folder = folder as URL, capture = capture as CaptureContext, bytes = bytes as Data, point,
          saveID = saveID as UUID
        ] in
        let (_, database) = try RecordStorageTests.create(folder)
        let store = try database.records(ticket: RecordStorageTests.ticket) { reached in
          if point == reached {
            kill(getpid(), SIGKILL)
            while true { pause() }
          }
        }
        _ = try store.protect(bytes, capture: capture)
        switch point {
        case .beforeDiscardCommit, .afterDiscardCommit, .beforeDiscardFiles, .afterDiscardOriginal,
          .afterDiscardFiles, .beforeDiscardCleanupCommit, .afterDiscardCleanupCommit:
          try store.discard(capture: capture, expectedRevision: 0)
        default:
          _ = try store.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: saveID)
          {
            try RecordStorageTests.savedRows($0, owner: $1, draft: $2, saveID: saveID)
          }
        }
      }
      let files = SQLiteAccountFiles(folder: folder)
      guard case .ready(let account) = try files.openExisting() else {
        Issue.record("Expected a readable database after SIGKILL")
        return
      }
      let store = try #require(account as? SQLiteAccountDatabase).records(ticket: Self.ticket)
      let result = try store.recoverOnLaunch()
      let saved = try store.read { db, _ in try store.savedID(db, name: capture.name) }
      switch point {
      case .beforeSidecarWrite, .beforeSidecarRename, .afterSidecarWrite, .beforeOriginalWrite,
        .afterOriginalWrite, .beforeOriginalRename, .afterDiscardCommit, .beforeDiscardFiles,
        .afterDiscardOriginal, .beforeDiscardCleanupCommit, .afterDiscardCleanupCommit,
        .afterDiscardFiles:
        #expect(result.drafts.isEmpty)
        #expect(saved == nil)
        #expect(try !FileManager.default.fileExists(atPath: store.originalURL(for: capture).path))
      case .afterSaveCommit, .beforeSavedSidecar, .afterSavedSidecar:
        #expect(result.drafts.isEmpty)
        #expect(saved == saveID)
        #expect(try store.readSidecar(capture.name, in: store.captures)?.savedID == saveID)
        #expect(try Data(contentsOf: store.originalURL(for: capture)) == bytes)
      case .afterOriginalRename, .beforeDraftCommit, .afterDraftCommit, .beforeSaveCommit,
        .beforeDiscardCommit:
        #expect(result.drafts.map(\.capture.context) == [capture])
        #expect(saved == nil)
        #expect(try Data(contentsOf: store.originalURL(for: capture)) == bytes)
      }
    }
  #endif

  /// Writes the item, photo, and link that the save transaction requires.
  private static func savedRows(
    _ db: Database, owner: String, draft: RecordDraft, saveID: UUID
  ) throws {
    let capture = draft.capture.context
    let photo = draft.capture.photo
    let name = capture.name
    let save = saveID.uuidString.lowercased()
    try db.execute(
      sql: """
        INSERT INTO items (account_id, item_id, save_id, at, offset_min, clock_source,
          saved_at, method, platform, app_version, build, install_id)
        VALUES (?, ?, ?, ?, ?, 'capture', ?, 'camera', 'ios', '1', 478, ?)
        """,
      arguments: [
        owner, name.item, save, capture.atMs, capture.offsetMinutes,
        capture.atMs, capture.installID?.uuidString.lowercased(),
      ])
    try db.execute(
      sql: """
        INSERT INTO photos (account_id, photo_id, at, offset_min, clock_source, sha256,
          byte_count, media_type, pixel_w, pixel_h, orientation)
        VALUES (?, ?, ?, ?, 'capture', ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, name.photo, capture.atMs, capture.offsetMinutes, photo.sha256,
        photo.byteCount, photo.mediaType, photo.pixelWidth, photo.pixelHeight,
        photo.orientation,
      ])
    try db.execute(
      sql: "INSERT INTO item_photos VALUES (?, ?, ?, 0, ?)",
      arguments: [owner, name.item, name.photo, save])
  }

  /// Marks the fixture's complete receive without using a transport.
  private static func completeReceive(_ store: RecordStore) throws {
    try store.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO sync_state (account_id, decoder_version, initial_done) VALUES (?, 1, 1)
          ON CONFLICT (account_id) DO UPDATE SET initial_done = 1
          """, arguments: [owner])
    }
  }

  /// Creates a remembered account and opens its ordinary application database.
  private static func create(_ folder: URL) throws -> (SQLiteAccountFiles, SQLiteAccountDatabase) {
    let files = SQLiteAccountFiles(folder: folder)
    let db = try files.create(
      build: 478, at: .now,
      restoring: .init(
        ticket: ticket, subject: "fixture-subject", email: "fixture@example.invalid",
        signedInAt: .now))
    return (files, try #require(db as? SQLiteAccountDatabase))
  }

  /// Allocates an isolated fixture directory.
  private static func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// Creates a capture input without reading device state.
  private static func capture() throws -> CaptureContext {
    try CaptureContext(
      itemID: recordID(), photoID: recordID(), atMs: 1_800_000_000_000, offsetMinutes: 540,
      timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
  }

  /// Generates a valid record identifier for the fixtures.
  private static func recordID() throws -> UUID {
    let random = withUnsafeBytes(of: UUID().uuid) { Array($0.prefix(10)) }
    return try uuidV7(timestampMs: 1_800_000_000_000, randomBytes: random)
  }

  /// Encodes a real JPEG for decoding, hashing and byte comparison.
  private static func jpeg() throws -> Data { try image(type: "public.jpeg") }

  /// Encodes an image in either supported original format.
  private static func image(
    type: String, width: Int = 8, height: Int = 6, patterned: Bool = false
  ) throws -> Data {
    let image: CGImage
    let colors = CGColorSpaceCreateDeviceRGB()
    if patterned {
      var pixels = Data(count: width * height * 4)
      pixels.withUnsafeMutableBytes { raw in
        let values = raw.bindMemory(to: UInt32.self)
        var state: UInt32 = 7
        for i in values.indices {
          state = state &* 1_664_525 &+ 1_013_904_223
          values[i] = state
        }
      }
      let provider = try #require(CGDataProvider(data: pixels as CFData))
      image = try #require(
        CGImage(
          width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
          bytesPerRow: width * 4,
          space: colors, bitmapInfo: .init(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    } else {
      let context = try #require(
        CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      image = try #require(context.makeImage())
    }
    let bytes = NSMutableData()
    let encoder = try #require(
      CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil))
    CGImageDestinationAddImage(encoder, image, nil)
    #expect(CGImageDestinationFinalize(encoder))
    return bytes as Data
  }
}

extension RecordStorageTests {
  /// Holds unreadable entries, rolls back a gap, and advances with a valid tombstone.
  @Test func receivesContiguousPagesAndPreservesUnreadableBytes() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let owner = Self.ticket.accountId
    let epoch = UUID().recordKey
    let first = try Self.recordID().recordKey
    let second = try Self.recordID().recordKey
    let third = try Self.recordID().recordKey
    let item = try Self.recordID().recordKey
    let now = recordDate(1_800_000_000_000)
    let remove = RemoveRecordBody(
      owner: owner, op: third, changedAt: now, itemId: item, removedAt: now, photoId: nil)
    let raw = String(decoding: try APICodec.encoder().encode(remove), as: UTF8.self)
    let entries = [
      Self.syncEntry(1, first, "future", "{}"),
      Self.syncEntry(2, second, "save", "{"),
      Self.syncEntry(3, third, "remove", raw),
    ]
    try await storage.acceptSyncHead(
      .init(
        owner: owner, epoch: epoch, high: 3, needPhotoIds: [], more: false))
    await #expect(throws: RecordSyncError.invalidPage) {
      try await storage.receiveSyncPage(
        .init(owner: owner, epoch: epoch, high: 3, entries: [entries[0], entries[2]], more: false),
        through: 3)
    }
    #expect(try await storage.syncPosition().cursor == 0)
    try await storage.receiveSyncPage(
      .init(owner: owner, epoch: epoch, high: 3, entries: entries, more: false), through: 3)
    let position = try await storage.syncPosition()
    #expect(position.cursor == 3)
    #expect(position.anchor == third)
    let held = try await storage.read { db, owner in
      try Data.fetchAll(
        db, sql: "SELECT raw FROM inbox WHERE account_id = ? AND applied = 0 ORDER BY seq",
        arguments: [owner])
    }
    #expect(held == [Data("{}".utf8), Data("{".utf8)])
    let removed = try await storage.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT op FROM removed_items WHERE account_id = ?", arguments: [owner])
    }
    #expect(removed == third)
  }

  /// Preserves the prior confirmed operations when consecutive restores interrupt comparison.
  @Test func repeatedlyResetSyncPreservesOriginalOperationAndSequence() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, database) = try Self.create(folder)
    let storage = database.recordStorage(
      ticket: Self.ticket, build: .init(version: "1", number: 478))
    let owner = Self.ticket.accountId
    let epoch = UUID().recordKey
    let removeID = try Self.recordID().recordKey
    let item = try Self.recordID().recordKey
    let now = recordDate(1_800_000_000_000)
    let removal = RemoveRecordBody(
      owner: owner, op: removeID, changedAt: now, itemId: item, removedAt: now, photoId: nil)
    let bytes = try APICodec.encoder().encode(removal)
    try await storage.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await storage.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [Self.syncEntry(1, removeID, "remove", String(decoding: bytes, as: UTF8.self))],
        more: false), through: 1)
    try await storage.resetSync(epoch: epoch)
    let next = UUID().recordKey
    try await storage.resetSync(epoch: next)
    let position = try await storage.syncPosition()
    #expect(position.mode == .compare)
    #expect(position.epoch == next)
    #expect(position.cursor == 0)
    #expect(position.anchor == nil)
    let saved = try await storage.read { db, owner in
      try Row.fetchOne(
        db, sql: "SELECT body, replay_order FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [owner, removeID]
      )
      .map { ($0["body"] as Data, $0["replay_order"] as Int) }
    }
    #expect(saved?.0 == bytes)
    #expect(saved?.1 == 1)
  }

  /// Builds a wire entry without normalizing its JSON body.
  private static func syncEntry(
    _ seq: Int, _ op: String, _ kind: String, _ body: String
  ) -> RecordsChangesResponseEntriesItem {
    .init(seq: seq, op: op, kind: kind, body: body, digest: OriginalPhoto.digest(Data(body.utf8)))
  }
}

extension RecordStorageTests {
  /// Retrieves only a fully matching original and rejects a reply for another epoch.
  @Test func syncOriginalRequiresHeadersAndMatchingBytes() async throws {
    let source = try Self.folder()
    let target = try Self.folder()
    defer {
      try? FileManager.default.removeItem(at: source)
      try? FileManager.default.removeItem(at: target)
    }
    let (_, sourceDB) = try Self.create(source)
    let (_, targetDB) = try Self.create(target)
    let ref = RecordBuild(version: "1", number: 478)
    let local = sourceDB.recordStorage(ticket: Self.ticket, build: ref)
    let incoming = targetDB.recordStorage(ticket: Self.ticket, build: ref)
    let bytes = try Self.jpeg()
    let capture = try Self.capture()
    _ = try await local.protect(bytes, capture: capture)
    let snapshot = try await local.recordSnapshot(
      .init(
        nowMs: capture.atMs, offsetMinutes: capture.offsetMinutes, online: false,
        preview: .init(capture: capture, newMealID: Self.recordID())))
    let shown = try #require(snapshot.preview)
    let save = try await local.save(capture: capture, shown: shown, atMs: capture.atMs)
    let raw = try await local.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'save'",
        arguments: [owner])
    }
    let epoch = UUID().recordKey
    let owner = Self.ticket.accountId
    try await incoming.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
    try await incoming.receiveSyncPage(
      .init(
        owner: owner, epoch: epoch, high: 1,
        entries: [
          Self.syncEntry(
            1, save.recordKey, "save", String(decoding: try #require(raw), as: UTF8.self))
        ],
        more: false), through: 1)
    let original = try #require(try await incoming.syncDownloadCandidates().first)
    let corrupt = Data(repeating: 0, count: bytes.count)
    for (replyEpoch, content) in [(UUID().recordKey, bytes), (epoch, corrupt)] {
      let work = try #require(
        try await incoming.beginSyncDownload(original, epoch: epoch, atMs: capture.atMs))
      await #expect(throws: RecordStoreError.invalidOriginal) {
        try await incoming.finishSyncDownload(
          work,
          photo: .init(
            owner: owner, epoch: replyEpoch, photoID: capture.photoID.recordKey,
            saveID: save.recordKey, mediaType: "image/jpeg", byteCount: bytes.count, bytes: content)
        )
      }
      try await incoming.endSyncPhotoWork(work)
    }
    let work = try #require(
      try await incoming.beginSyncDownload(original, epoch: epoch, atMs: capture.atMs))
    try await incoming.finishSyncDownload(
      work,
      photo: .init(
        owner: owner, epoch: epoch, photoID: capture.photoID.recordKey,
        saveID: save.recordKey, mediaType: "image/jpeg", byteCount: bytes.count, bytes: bytes))
    let url = try await incoming.syncOriginalURL(photoID: capture.photoID)
    #expect(try Data(contentsOf: url) == bytes)
    #expect(try await incoming.syncDownloadCandidates().isEmpty)
  }
}
