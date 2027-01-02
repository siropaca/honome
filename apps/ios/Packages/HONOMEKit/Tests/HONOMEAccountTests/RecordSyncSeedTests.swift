#if os(macOS) && DEBUG
  import CryptoKit
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEDomain
  import HONOMELocation
  import Synchronization
  import Testing

  @testable import HONOMEAccount
  @testable import HONOMEStore

  struct SeedRandom {
    var state: UInt64

    /// Uses the prototype's fixed sequence of choices, independent of UUIDs and wall time.
    mutating func pick(_ count: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((state >> 32) % UInt64(count))
    }
  }

  final class SeedClock: AccountClock {
    let value: Mutex<Date>

    /// Starts the test's network retry clock independently of the authentication clock.
    init(_ start: Date) { value = Mutex(start) }

    /// Reads the current synchronization time.
    func now() -> Date { value.withLock { $0 } }

    /// Moves past the retry horizon without sleeping.
    func advance(_ seconds: Double) { value.withLock { $0 = $0.addingTimeInterval(seconds) } }
  }

  actor SeedFaults: RecordWriteAPI, RecordQuestionAPI {
    enum Fault {
      case head
      case commit(Int)
      case editNotFound(Int)
      case editMismatch
      case put(Int)
      case lostCommit, lostPut, badPage, expiredAccess
      case prepareOutOfSpace, lostOriginalCommit, expiredPhotoAccess
      case lostQuestionReply
      case questionFailure(HTTPFailure)
      case expiredQuestionAccess
      case waitForQuestion(ReplyGate<RecordsQuestionsResponse>)
      case waitForHead(ReplyGate<RecordsHeadResponse>)
      case waitForPut(ReplyGate<Bool>)
    }
    let client: HTTPClient
    var fault: Fault?
    private(set) var questionExchanges = 0
    private(set) var questionBatchSizes: [Int] = []

    /// Wraps only the record calls of the real local HTTP client.
    init(_ client: HTTPClient) { self.client = client }

    /// Makes the next matching call fail exactly once.
    func inject(_ fault: Fault?) { self.fault = fault }

    func exchangeRecordQuestions(
      _ input: RecordsQuestionsRequest, accessToken: String
    ) async throws -> RecordsQuestionsResponse {
      questionExchanges += 1
      questionBatchSizes.append(input.meals.count)
      if case .waitForQuestion(let gate) = fault {
        fault = nil
        return try await gate.request()
      }
      if case .questionFailure(let failure) = fault {
        fault = nil
        throw failure
      }
      if case .expiredQuestionAccess = fault {
        fault = nil
        return try await client.exchangeRecordQuestions(input, accessToken: "expired")
      }
      let reply = try await client.exchangeRecordQuestions(input, accessToken: accessToken)
      if case .lostQuestionReply = fault {
        fault = nil
        throw URLError(.networkConnectionLost)
      }
      return reply
    }

    /// Can interrupt the read or exercise the account refresh using a rejected access token.
    func recordsHead(_ input: RecordsHeadRequest, accessToken: String) async throws
      -> RecordsHeadResponse
    {
      if case .head = fault {
        fault = nil
        throw HTTPFailure(status: 503)
      }
      if case .expiredAccess = fault {
        fault = nil
        return try await client.recordsHead(input, accessToken: "expired")
      }
      if case .waitForHead(let gate) = fault {
        fault = nil
        return try await gate.request()
      }
      return try await client.recordsHead(input, accessToken: accessToken)
    }

    /// Can replace a page with a gap after the real server responds.
    func recordsChanges(
      _ input: RecordsChangesRequest, accessToken: String
    ) async throws -> RecordsChangesResponse {
      let result = try await client.recordsChanges(input, accessToken: accessToken)
      if case .badPage = fault, !result.entries.isEmpty {
        fault = nil
        return .init(
          owner: result.owner, epoch: result.epoch, high: result.high,
          entries: Array(result.entries.dropFirst()), more: result.more)
      }
      return result
    }

    /// Uses the real binary download.
    func readRecordPhoto(
      _ input: PhotosReadRequest, accessToken: String
    ) async throws -> DownloadedRecordPhoto {
      try await client.readRecordPhoto(input, accessToken: accessToken)
    }

    /// Reserves the original through the real server.
    func prepareRecordPhoto(
      _ input: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose
    ) async throws -> PhotosPrepareResponse {
      if case .prepareOutOfSpace = fault {
        fault = nil
        throw CocoaError(.fileWriteOutOfSpace)
      }
      if case .expiredPhotoAccess = fault {
        fault = nil
        return try await client.prepareRecordPhoto(input, accessToken: "expired", purpose: purpose)
      }
      return try await client.prepareRecordPhoto(input, accessToken: accessToken, purpose: purpose)
    }

    /// Simulates both a rejected PUT and a response lost after the original was stored.
    func putRecordPhoto(
      _ input: PhotosPrepareRequest, file: URL, accessToken: String
    ) async throws {
      if case .put(let status) = fault {
        fault = nil
        throw HTTPFailure(status: status, retryAfter: status == 429 ? "1" : nil)
      }
      if case .waitForPut(let gate) = fault {
        fault = nil
        _ = try await gate.request()
      }
      try await client.putRecordPhoto(
        input, file: file, accessToken: accessToken)
      if case .lostPut = fault {
        fault = nil
        throw URLError(.networkConnectionLost)
      }
    }

    /// Simulates an explicit commit rejection or a response lost after commitment.
    func commitRecords(
      _ input: RecordsCommitRequest, accessToken: String
    ) async throws -> RecordsCommitResponse {
      if case .commit(let status) = fault {
        fault = nil
        throw HTTPFailure(status: status, retryAfter: status == 429 ? "1" : nil)
      }
      if let edit = input.operations.first, edit.kind == .edit {
        let fixtureTitle = "fixture"
        if case .editNotFound(let remaining) = fault {
          fault = remaining > 1 ? .editNotFound(remaining - 1) : nil
          throw HTTPFailure(
            status: 404,
            problem: .init(
              type: "fixture", title: fixtureTitle, status: 404, code: .recordNotFound))
        }
        if case .editMismatch = fault {
          fault = nil
          throw HTTPFailure(
            status: 409,
            recordOperation: .init(
              type: "fixture", title: fixtureTitle, status: 409, code: .requestMismatch, op: edit.op
            ))
        }
      }
      let response = try await client.commitRecords(input, accessToken: accessToken)
      if case .lostCommit = fault {
        fault = nil
        throw URLError(.networkConnectionLost)
      }
      if case .lostOriginalCommit = fault, input.recordFirst != true {
        fault = nil
        throw URLError(.networkConnectionLost)
      }
      return response
    }
  }

  extension RecordSyncLocalTests {
    private static var seedBatch: [UInt64] {
      let env = ProcessInfo.processInfo.environment
      let start = UInt64(env["HONOME_SYNC_FIRST_SEED"] ?? "0") ?? 0
      let end = UInt64(env["HONOME_SYNC_LAST_SEED"] ?? "0") ?? 0
      guard start >= 1, end >= start, end <= 128 else { return [] }
      return Array(start...end)
    }

    /// Drops an old reply after sign-out and a different account signs in on the same database.
    @Test func syncDiscardsHeadAfterAccountSwitch() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: Self.fixtureEndpoint, build: 478))
      let unique = UUID().uuidString.lowercased()
      let root = Self.repository.appending(path: "scratchpad").appending(path: "switch-" + unique)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let remote = SeedFaults(client)
      let original = try await device(
        root: root, subject: "sync-fixture-" + unique, api: client,
        transport: remote)
      let gate = ReplyGate<RecordsHeadResponse>()
      await remote.inject(.waitForHead(gate))
      let delayed = Task { try await original.sync.settleFixtureUploads() }
      await gate.waitForRequest()
      try await original.manager.signOut()
      let next = try await device(root: root, subject: "sync-fixture-other-" + unique, api: client)
      await gate.reply(
        .success(
          .init(
            owner: original.ticket.accountId, epoch: UUID().uuidString.lowercased(),
            high: 0, needPhotoIds: [], more: false)))
      await #expect(throws: AccountOperationError.self) {
        try await delayed.value
      }
      #expect(next.ticket.accountId != original.ticket.accountId)
      #expect(try await next.storage.syncPosition().cursor == 0)
      #expect(try await next.storage.syncPosition().epoch == nil)
    }

    /// Repairs a missing original and then restores the save when only the server still has its bytes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HONOME_SYNC_LOSS_TEST"] == "1"))
    func repairsMissingOriginalWithoutANewRecord() async throws {
      let url = Self.fixtureEndpoint.appending(path: "loss")
      let client = try #require(HTTPClient(testLoopback: url, build: 478))
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = Self.repository.appending(path: "scratchpad").appending(path: subject)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let local = try await device(
        root: root.appending(path: "source"), subject: subject, api: client)
      let now = Int64(Date.now.timeIntervalSince1970 * 1000)
      let capture = try CaptureContext(
        itemID: id(now), photoID: id(now), atMs: now, offsetMinutes: 0, timeZone: nil,
        position: nil, appVersion: "1", build: 478, installID: UUID())
      let bytes = try jpeg(tone: 117)
      _ = try await local.storage.protect(bytes, capture: capture)
      let request = try RecordReadRequest(
        nowMs: now, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: id(now)))
      let shown = try #require(try await local.storage.recordSnapshot(request).preview)
      _ = try await local.storage.save(capture: capture, shown: shown, atMs: now)
      try await local.sync.settleFixtureUploads()
      let before = try await local.storage.syncPosition()
      let owner = local.ticket.accountId
      let photoId = capture.photoID.uuidString.lowercased()
      let photo = PhotosReadRequest(
        owner: owner, epoch: try #require(before.epoch), photoId: photoId)
      _ = try await control(
        "losePhoto", owner: owner, subject: subject, lane: "loss", photoId: photoId)
      do {
        _ = try await local.manager.authorized(ticket: local.ticket) {
          try await client.readRecordPhoto(photo, accessToken: $0)
        }
        Issue.record("The missing original was returned")
      } catch let failure as HTTPFailure {
        #expect(failure.problem?.code == .photoMissing)
      }
      try await local.sync.settleFixtureUploads()
      #expect(try await local.storage.syncPosition() == before)
      #expect(try await local.storage.syncStatus().unsentCount == 0)
      let downloaded = try await local.manager.authorized(ticket: local.ticket) {
        try await client.readRecordPhoto(photo, accessToken: $0)
      }
      #expect(downloaded.bytes == bytes)
      let file = try await local.storage.syncOriginalURL(photoID: capture.photoID)
      try FileManager.default.removeItem(at: file)
      _ = try await control("rewind", owner: owner, subject: subject, lane: "loss", through: 0)
      try await local.sync.settleFixtureUploads()
      let restored = try await local.storage.syncPosition()
      #expect(restored.cursor == 1)
      if (try? await local.storage.syncOriginalURL(photoID: capture.photoID)) == nil {
        try await local.sync.settleFixtureUploads(preferredPhotos: [capture.photoID])
      }
      let received = try await local.storage.syncOriginalURL(photoID: capture.photoID)
      #expect(try Data(contentsOf: received) == bytes)
      #expect(try await local.storage.syncStatus().unsentCount == 0)
      _ = try await control("finished", owner: owner, subject: subject, lane: "loss")
    }

    /// A valid reservation cannot publish a save after another session removes its item.
    @Test func latePutCannotResurrectRemovedCapture() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: Self.fixtureEndpoint, build: 478))
      let subject = "late-put-" + UUID().uuidString.lowercased()
      let root = Self.repository.appending(path: "scratchpad").appending(path: subject)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let transport = SeedFaults(client)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client,
        transport: transport)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client)
      let now = Int64(Date.now.timeIntervalSince1970 * 1000)
      let capture = try CaptureContext(
        itemID: id(now), photoID: id(now), atMs: now, offsetMinutes: 0, timeZone: nil,
        position: nil, appVersion: "1", build: 478, installID: UUID())
      _ = try await left.storage.protect(jpeg(), capture: capture)
      let input = try RecordReadRequest(
        nowMs: now, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: id(now)))
      let preview = try #require(try await left.storage.recordSnapshot(input).preview)
      _ = try await left.storage.save(capture: capture, shown: preview, atMs: now)
      let file = try await left.storage.syncOriginalURL(photoID: capture.photoID)
      let gate = ReplyGate<Bool>()
      await transport.inject(.waitForPut(gate))
      let delayed = Task { try await left.sync.settleFixtureUploads() }
      await gate.waitForRequest()
      do {
        let owner = right.ticket.accountId
        let head: RecordsHeadResponse = try await right.manager.authorized(ticket: right.ticket) {
          try await client.recordsHead(.init(owner: owner, cursor: 0, anchor: nil), accessToken: $0)
        }
        let date = Date(timeIntervalSince1970: Double(now) / 1000)
        let op = try id(now).uuidString.lowercased()
        let deletion = RemoveRecordBody(
          owner: owner, op: op, changedAt: date,
          itemId: capture.itemID.uuidString.lowercased(), removedAt: date,
          photoId: capture.photoID.uuidString.lowercased())
        let raw = try APICodec.encoder().encode(deletion)
        let digest = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        let removal = RecordsCommitRequest(
          owner: owner, epoch: head.epoch,
          operations: [
            .init(op: op, kind: .remove, body: String(decoding: raw, as: UTF8.self), digest: digest)
          ])
        let accepted = try await right.manager.authorized(ticket: right.ticket) {
          try await client.commitRecords(removal, accessToken: $0)
        }
        #expect(accepted.results.first?.result == .committed)
      } catch {
        await gate.reply(.failure(error))
        _ = try? await delayed.value
        throw error
      }
      await gate.reply(.success(true))
      try await delayed.value
      try await right.sync.settleFixtureUploads()
      #expect(try await left.storage.recordSnapshot(input).band == .empty)
      #expect(try await left.storage.syncStatus().unsentCount == 0)
      #expect(try await right.storage.syncStatus().removedItemIDs == [capture.itemID])
      #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Exercises the five mandatory interactions, even when the seed's random choices omit them.
    private func exerciseSeedRequirements(
      seed: UInt64, left: FixtureDevice, right: FixtureDevice, fault: SeedFaults,
      client: HTTPClient, clock: SeedClock, owner: String, subject: String, lane: String, at: Int64
    ) async throws -> [UUID: (UUID, Data)] {
      let fixtureName = "Fixture"
      let region = Region(
        datasetYear: 2025, areaCode: "00000", level: .municipality, originalName: fixtureName,
        label: fixtureName, dictionaryVersion: "fixture")
      let capture = try CaptureContext(
        itemID: id(at), photoID: id(at), atMs: at, offsetMinutes: 0, timeZone: nil, position: nil,
        appVersion: "1", build: 478, installID: UUID())
      let bytes = try jpeg(tone: Int(seed) * 256 + 170)
      let leftMeal = try id(at)
      let leftSave = try await seedCapture(left.storage, capture, bytes, leftMeal, region: region)
      let rightSave = try await seedCapture(right.storage, capture, bytes, id(at), region: nil)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      let adopted = try await right.storage.read { db, owner in
        try String.fetchOne(
          db, sql: "SELECT save_id FROM items WHERE account_id = ? AND item_id = ?",
          arguments: [owner, capture.itemID.uuidString.lowercased()])
      }
      let first = try await control("projection", owner: owner, subject: subject, lane: lane)
      let competingSaves =
        leftSave != rightSave && adopted == leftSave.uuidString.lowercased() ? 1 : 0
      let autoRegions = first.decisions.filter {
        $0.meal == leftMeal.uuidString.lowercased() && $0.kind == "region"
          && $0.origin == "auto" && $0.depth == 0
      }.count

      let choiceAt = at + 5_000
      let original = try #require(
        first.decisions.first { $0.meal == leftMeal.uuidString.lowercased() })
      let parent = UUID(uuidString: original.id)
      let home = try await left.storage.changeMealPlace(
        mealID: leftMeal, shownDecisionID: parent, place: .home, atMs: choiceAt)
      let none = try await right.storage.changeMealPlace(
        mealID: leftMeal, shownDecisionID: parent, place: .noPlace, atMs: choiceAt)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      let choices = try await control("projection", owner: owner, subject: subject, lane: lane)
      let homeKey = home.uuidString.lowercased()
      let noneKey = none.uuidString.lowercased()
      let competingPlaces = choices.decisions.filter { $0.id == homeKey || $0.id == noneKey }.count

      let isolatedAt = at + 10_800_001
      let extra = try CaptureContext(
        itemID: id(isolatedAt), photoID: id(isolatedAt), atMs: isolatedAt, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      let extraBytes = try jpeg(tone: Int(seed) * 256 + 171)
      let meal = try id(isolatedAt)
      _ = try await seedCapture(left.storage, extra, extraBytes, meal, region: nil)
      try await left.sync.settleFixtureUploads()
      let beforePlace = try await left.storage.syncPosition().cursor
      let redacted = try await left.storage.changeMealPlace(
        mealID: meal, shownDecisionID: nil, place: .home, atMs: isolatedAt + 1)
      try await left.sync.settleFixtureUploads()
      let redactedKey = redacted.uuidString.lowercased()
      try await left.storage.write { db, owner in
        try db.execute(
          sql: "UPDATE inbox SET raw = NULL WHERE account_id = ? AND op = ?",
          arguments: [owner, redactedKey])
      }
      _ = try await control(
        "rewind", owner: owner, subject: subject, lane: lane, through: beforePlace)
      try await left.sync.settleFixtureUploads()
      try await left.sync.settleFixtureUploads()
      let repaired = try await control("projection", owner: owner, subject: subject, lane: lane)
      let restoredPlaces = repaired.decisions.filter {
        $0.meal == meal.uuidString.lowercased() && $0.kind == "home" && $0.id != redactedKey
      }.count

      let photoKey = capture.photoID.uuidString.lowercased()
      _ = try await control(
        "losePhoto", owner: owner, subject: subject, lane: lane, photoId: photoKey)
      let epoch = try #require(try await left.storage.syncPosition().epoch)
      do {
        _ = try await left.manager.authorized(ticket: left.ticket) {
          try await client.readRecordPhoto(
            .init(owner: owner, epoch: epoch, photoId: photoKey), accessToken: $0)
        }
      } catch let failure as HTTPFailure {
        try #require(failure.problem?.code == .photoMissing)
      }
      await fault.inject(.put(500))
      try await left.sync.settleFixtureUploads()
      await fault.inject(nil)
      let repairs = try await left.storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM outbox WHERE account_id = ? AND repair = 1",
          arguments: [owner]) ?? 0
      }
      _ = try await control("rewind", owner: owner, subject: subject, lane: lane, through: 0)
      clock.advance(1_000)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      let restored = try await control("projection", owner: owner, subject: subject, lane: lane)
      let rebuilt = restored.items.contains { $0.photo == photoKey } ? 1 : 0
      let counts = [
        competingSaves, repairs * rebuilt, restoredPlaces, competingPlaces, autoRegions,
      ]
      let report =
        "seed=\(seed) competingSaves=\(counts[0]) repairRestore=\(counts[1]) restoredPlaces=\(counts[2]) competingPlaces=\(counts[3]) autoRegions=\(counts[4])"
      print(report)
      #expect(counts.allSatisfy { $0 > 0 }, Comment(rawValue: report))
      #expect(competingPlaces == 2)
      return [capture.itemID: (capture.photoID, bytes), extra.itemID: (extra.photoID, extraBytes)]
    }

    /// Recovers a locally deleted item from an isolated database with its first deletion rejected.
    private func exerciseIsolatedRemoval(
      seed: UInt64, root: URL, subject: String, client: HTTPClient, clock: SeedClock, at: Int64
    ) async throws -> UUID {
      let first = try await device(root: root, subject: subject, api: client, syncClock: clock)
      let capture = try CaptureContext(
        itemID: id(at), photoID: id(at), atMs: at, offsetMinutes: 0, timeZone: nil,
        position: nil, appVersion: "1", build: 478, installID: UUID())
      _ = try await seedCapture(
        first.storage, capture, jpeg(tone: Int(seed) * 256 + 172), id(at), region: nil)
      try await first.sync.settleFixtureUploads()
      _ = try await first.storage.removeItem(
        capture.itemID, request: .init(nowMs: at + 1, offsetMinutes: 0, online: false))
      await first.sync.stop()
      await first.storage.stopPreviewWork()
      let database = try #require(await first.manager.database as? SQLiteAccountDatabase)
      try database.queue.close()
      try SQLiteAccountFiles(folder: root).quarantine(at: .now)
      let hooks = Hooked(client)
      let recovered = try await device(
        root: root, subject: subject, api: client, syncClock: clock, transport: hooks)
      let failure = seed.isMultiple(of: 2) ? 500 : 422
      await hooks.set { _, call, after in
        if call == "commit:remove", !after { throw HTTPFailure(status: failure) }
      }
      try await recovered.sync.settleFixtureUploads()
      try #require(await hooks.log.contains("commit:remove"))
      try #require(try await recovered.storage.syncStatus().removedItemIDs.contains(capture.itemID))
      try #require(try await recovered.storage.recoveryBatches().count == 1)
      let revived = try await recovered.storage.read { db, owner in
        try Bool.fetchOne(
          db, sql: "SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ?)",
          arguments: [owner, capture.itemID.uuidString.lowercased()])
      }
      try #require(revived == false)
      await hooks.set(nil)
      clock.advance(1_000)
      try await recovered.sync.settleFixtureUploads()
      try #require(try await recovered.storage.recoveryBatches().isEmpty)
      try #require(try await recovered.storage.syncStatus().unsentCount == 0)
      print("seed=\(seed) isolatedRemoval=1 refusal=\(failure)")
      return capture.itemID
    }

    /// Creates a fresh save without changing the capture identity or original bytes.
    private func seedCapture(
      _ storage: RecordStorage, _ capture: CaptureContext, _ bytes: Data, _ meal: UUID,
      region: Region?
    ) async throws -> UUID {
      _ = try await storage.protect(
        bytes, capture: capture, intent: .init(mode: .new, selectedPlace: nil), finderRegion: region
      )
      if let region {
        let timestamp = Date(timeIntervalSince1970: Double(capture.atMs) / 1000)
        let location = try #require(
          CaptureLocation(
            latitude: 0, longitude: 0, accuracy: 5, measuredAt: timestamp))
        var window = FixWindow(capturedAt: timestamp, recent: [])
        window.resume(at: timestamp)
        window.offer(location, receivedAt: timestamp)
        window.beginResolving(at: timestamp)
        try #require(
          try await storage.checkpointLocation(itemID: capture.itemID, window: window) == .applied)
        try #require(
          try await storage.finishLocation(
            itemID: capture.itemID, status: .located(location, region), atMs: capture.atMs + 1)
            == .applied)
      }
      let request = RecordReadRequest(
        nowMs: capture.atMs, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: meal))
      let shown = try #require(try await storage.recordSnapshot(request).preview)
      return try await storage.save(capture: capture, shown: shown, atMs: capture.atMs)
    }

    /// Replays 60 actions with two independent databases and the real development server.
    @Test(arguments: seedBatch)
    func seededRecordRecovery(_ seed: UInt64) async throws {
      try #require(Self.seedBatch.count <= 4)
      let lane = "seed\(seed % 4)"
      let endpoint = Self.fixtureEndpoint.appending(path: lane)
      let client = try #require(HTTPClient(testLoopback: endpoint, build: 478))
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = Self.repository.appending(path: "scratchpad").appending(path: subject)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let faults = [SeedFaults(client), SeedFaults(client)]
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client,
        syncClock: clock, transport: faults[0])
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client,
        syncClock: clock, transport: faults[1])
      let devices = [left, right]
      let owner = left.ticket.accountId
      #expect(right.ticket.accountId == owner)
      let base = Int64(Date.now.timeIntervalSince1970 * 1000) - 30_000_000
      var choices = SeedRandom(state: seed)
      var expected = try await exerciseSeedRequirements(
        seed: seed, left: left, right: right, fault: faults[0], client: client, clock: clock,
        owner: owner, subject: subject, lane: lane, at: base - 22_000_000)
      let archivedRemoval = try await exerciseIsolatedRemoval(
        seed: seed, root: root.appending(path: "isolated"), subject: subject, client: client,
        clock: clock, at: base - 40_000_000)
      for device in devices {
        try await device.sync.settleFixtureUploads()
        try #require(try await device.storage.syncStatus().removedItemIDs.contains(archivedRemoval))
      }
      var removed: Set<UUID> = [archivedRemoval]
      var changed = false
      let failureCodes = [400, 403, 404, 409, 413, 422, 429, 500, 503]
      for step in 0..<60 {
        let side = choices.pick(2)
        let action = choices.pick(12)
        let storage = devices[side].storage
        let at = base + Int64(step) * 200_000
        let shifted = at + (seed.isMultiple(of: 2) && side == 0 && step < 30 ? 14_400_000 : 0)
        let request = RecordReadRequest(nowMs: at + 1, offsetMinutes: 0, online: false)
        clock.advance(1_000)
        switch action {
        case 0...2:
          _ = choices.pick(6)
          let place = choices.pick(5)
          let capture = try CaptureContext(
            itemID: id(at), photoID: id(at), atMs: at, offsetMinutes: 0, timeZone: nil,
            position: nil, appVersion: "1", build: 478, installID: UUID())
          let bytes = try jpeg(tone: Int(seed) * 256 + step * 2 + side)
          let draft = try await storage.protect(bytes, capture: capture)
          if place != 0 {
            _ = try await storage.selectPreviewPlace(
              itemID: capture.itemID, revision: draft.revision,
              place: makePlace(place, at: at), surface: .preview)
          }
          let input = try RecordReadRequest(
            nowMs: at + 1, offsetMinutes: 0, online: false,
            preview: .init(capture: capture, newMealID: id(at)))
          let preview = try #require(try await storage.recordSnapshot(input).preview)
          _ = try await storage.save(capture: capture, shown: preview, atMs: shifted)
          expected[capture.itemID] = (capture.photoID, bytes)
        case 3, 4, 10:
          guard let meal = try await storage.recordSnapshot(request).meal,
            let item = meal.items.first
          else {
            continue
          }
          if action == 3 {
            _ = try await storage.removeItem(item.id, request: request)
            expected[item.id] = nil
            removed.insert(item.id)
          } else if action == 4 {
            let place = try makePlace(choices.pick(4) + 1, at: at)
            _ = try await storage.changeMealPlace(shown: meal, place: place, atMs: shifted)
          } else {
            _ = try await storage.finishLocation(
              itemID: item.id, status: .unavailable, atMs: shifted)
          }
        case 5:
          let known = try await storage.syncPosition()
          let through = choices.pick(known.cursor + 1)
          _ = try await control(
            "rewind", owner: owner, subject: subject, lane: lane, through: through)
          changed = true
        default:
          if action == 11, let item = try await storage.recordSnapshot(request).meal?.items.first {
            let context = try await storage.itemEditContext(item.id)
            let revision = try await storage.itemEditDraftRevision(item.id)
            var draft = RecordEditDraftPayload(start: context)
            if step.isMultiple(of: 2) {
              draft.name = "fixture \(step)"
            } else {
              draft.memo = "fixture \(step)"
              draft.setFeelingAnswer(.like, answeredAt: shifted)
            }
            _ = try await storage.completeItemEdit(
              draft, expectedRevision: revision, unnamedLabel: "fixture unnamed",
              atMs: shifted, offsetMinutes: 0)
          }
          let status = failureCodes[choices.pick(failureCodes.count)]
          let failure: SeedFaults.Fault?
          switch action {
          case 6: failure = .commit(status)
          case 7: failure = step.isMultiple(of: 2) ? .put(status) : .lostPut
          case 8: failure = .lostCommit
          case 9:
            _ = choices.pick(5)
            failure = .badPage
          default: failure = .expiredAccess
          }
          _ = action == 8 || choices.pick(5) == 0
          await faults[side].inject(failure)
          do { try await devices[side].sync.settleFixtureUploads() } catch is HTTPFailure {
          } catch is URLError {} catch is RecordSyncError {}
          await faults[side].inject(nil)
        }
      }
      for _ in 0..<3 {
        clock.advance(1_000)
        for device in devices { try await device.sync.settleFixtureUploads() }
      }
      let survivor = choices.pick(2)
      _ = try await control("rewind", owner: owner, subject: subject, lane: lane, through: 0)
      clock.advance(1_000)
      try await devices[survivor].sync.settleFixtureUploads()
      for _ in 0..<3 {
        clock.advance(1_000)
        for device in devices { try await device.sync.settleFixtureUploads() }
      }
      let server = try await control("projection", owner: owner, subject: subject, lane: lane)
      let expectedIDs = Set(expected.keys.map { $0.uuidString.lowercased() })
      let serverIDs = Set(server.items.map(\.item))
      if serverIDs != expectedIDs {
        for device in devices {
          let debug = try await device.storage.read { db, owner in
            try String.fetchAll(
              db,
              sql: """
                SELECT kind || ':' || op || ':' || coalesce(last_code,'-') || ':' || attempts ||
                  ':' || coalesce(json_extract(CAST(body AS TEXT),'$.item.itemId'),'-') ||
                  ':' || coalesce(json_extract(CAST(body AS TEXT),'$.pairedPlaceId'),'-')
                FROM outbox WHERE account_id = ? UNION ALL
                SELECT 'held:' || kind || ':' || op || ':' || coalesce(reason, '-')
                FROM inbox WHERE account_id = ? AND applied = 0
                """, arguments: [owner, owner])
          }
          Issue.record("seed=\(seed) pending=\(debug)")
        }
      }
      #expect(serverIDs == expectedIDs, "seed=\(seed), earlier reset=\(changed)")
      #expect(server.items.count == expected.count)
      #expect(Set(server.removed) == Set(removed.map { $0.uuidString.lowercased() }))
      let position = try await left.storage.syncPosition()
      let epoch = try #require(position.epoch)
      for (item, content) in expected {
        let (photo, bytes) = content
        for device in devices {
          let file = try await device.storage.syncOriginalURL(photoID: photo)
          #expect(try Data(contentsOf: file) == bytes, "seed=\(seed), item=\(item)")
        }
        let request = PhotosReadRequest(
          owner: owner, epoch: epoch, photoId: photo.uuidString.lowercased())
        let downloaded = try await left.manager.authorized(ticket: left.ticket) {
          try await client.readRecordPhoto(request, accessToken: $0)
        }
        #expect(downloaded.bytes == bytes)
      }
      let leftEdits = try await editProjection(left.storage)
      let rightEdits = try await editProjection(right.storage)
      #expect(leftEdits == rightEdits, "seed=\(seed)")
      for device in devices {
        let actual = try await projection(device.storage)
        #expect(actual.items == server.items, "seed=\(seed)")
        #expect(actual.decisions.map(\.content) == server.decisions.map(\.content), "seed=\(seed)")
        #expect(actual.shops == server.shops, "seed=\(seed)")
        #expect(actual.removed == server.removed, "seed=\(seed)")
        let remote = server.decisions.compactMap(\.order)
        for meal in Set(server.items.map(\.meal)) {
          let mealID = try #require(UUID(uuidString: meal))
          let snapshot = try await device.storage.recordSnapshot(
            .init(nowMs: base + 32_000_000, offsetMinutes: 0, online: false, mealID: mealID))
          let sheet = try #require(snapshot.sheet)
          let current = winningPlace(mealID: meal, decisions: remote)
          let serverDecision = server.decisions.first { $0.id == current }
          let serverShop = server.shops.first { $0.id == serverDecision?.shop }
          if case .decided(let stored, let shop) = sheet.place {
            #expect(stored.kind.rawValue == serverDecision?.kind, "seed=\(seed), meal=\(meal)")
            #expect(stored.shopId == serverDecision?.shop, "seed=\(seed), meal=\(meal)")
            #expect(shop?.name == serverShop?.name, "seed=\(seed), meal=\(meal)")
          } else {
            #expect(serverDecision == nil, "seed=\(seed), meal=\(meal)")
          }
        }
        let status = try await device.storage.syncStatus()
        if status.unsentCount != 0 {
          let diagnostics = try await device.storage.read { db, owner in
            try String.fetchAll(
              db,
              sql: """
                SELECT kind || ':' || coalesce(last_code, '-') || ':' || attempts ||
                  ':' || coalesce(CAST(accepted_seq AS TEXT),'-')
                FROM outbox WHERE account_id = ?
                UNION ALL SELECT 'upload:' || state FROM local_photos
                WHERE account_id = ? AND needs_upload = 1
                """, arguments: [owner, owner])
          }
          Issue.record("seed=\(seed) pending=\(diagnostics)")
        }
        #expect(status.unsentCount == 0, "seed=\(seed)")
        #expect(status.heldCount == 0, "seed=\(seed)")
      }
      _ = try await control("finished", owner: owner, subject: subject, lane: lane)
    }

    /// Chooses sample places with stable registration keys and no production location data.
    private func makePlace(_ choice: Int, at: Int64) throws -> RecordPlace {
      switch choice {
      case 1: .home
      case 2: .noPlace
      default: .newShop(id: try id(at), name: "Fixture \(choice)")
      }
    }

    struct Projection: Codable, Equatable {
      struct Item: Codable, Equatable { let item, photo, meal: String }
      struct Decision: Codable, Equatable {
        let id, meal, kind, origin: String
        let depth: Int
        let previous, shop: String?
        let seq: Int64?

        /// Compares the immutable decision apart from its ordering in one database generation.
        var content: Self {
          .init(
            id: id, meal: meal, kind: kind, origin: origin, depth: depth, previous: previous,
            shop: shop, seq: nil)
        }

        /// Projects the server-confirmed order for comparison with the device's full decision history.
        var order: RecordPlaceDecision? {
          guard let value = RecordPlaceDecision.Origin(rawValue: origin) else { return nil }
          return .init(
            id: id, mealId: meal, origin: value, depth: depth, previousId: previous,
            seq: seq, localOrder: nil)
        }
      }

      struct Shop: Codable, Equatable { let id, name: String }
      let items: [Item]
      let decisions: [Decision]
      let shops: [Shop]
      let removed: [String]
    }

    private func editProjection(_ storage: RecordStorage) async throws -> [ItemEditProjection] {
      try await storage.read { db, account in
        try Self.dbRows(
          db,
          """
          SELECT item_id, op, field, value, changed_at, answered_at FROM item_edits
          WHERE account_id = ? ORDER BY item_id, op, field
          """, account
        ).map {
          .init(
            item: $0["item_id"], op: $0["op"], field: $0["field"], value: $0["value"],
            changedAt: $0["changed_at"], answeredAt: $0["answered_at"])
        }
      }
    }

    private struct ItemEditProjection: Equatable, Sendable {
      let item, op, field: String
      let value: String?
      let changedAt: Int64
      let answeredAt: Int64?
    }

    /// Projects live associations, confirmed decisions and tombstones from one device transaction.
    private func projection(_ storage: RecordStorage) async throws -> Projection {
      try await storage.read { db, owner in
        let items: [Projection.Item] = try Self.dbRows(
          db,
          """
          SELECT p.item_id, p.photo_id, m.meal_id FROM item_photos p JOIN memberships m
          USING (account_id, item_id) WHERE p.account_id = ? ORDER BY p.item_id
          """, owner
        ).map { .init(item: $0["item_id"], photo: $0["photo_id"], meal: $0["meal_id"]) }
        let decisions = try Self.dbRows(
          db,
          """
          SELECT d.* FROM place_decisions d WHERE d.account_id = ?
          AND EXISTS (SELECT 1 FROM memberships m WHERE m.account_id = d.account_id AND m.meal_id = d.meal_id)
          AND (d.seq IS NOT NULL OR EXISTS (
            SELECT 1 FROM inbox i WHERE i.account_id = d.account_id AND i.kind = 'save' AND i.applied = 1
            AND CASE WHEN json_valid(CAST(i.raw AS TEXT)) THEN
              json_extract(CAST(i.raw AS TEXT), '$.shownDecision.decisionId') = d.decision_id
            ELSE 0 END))
          ORDER BY d.decision_id
          """, owner
        ).map(Self.decision)
        let shopIDs = Set(decisions.compactMap(\.shop))
        let shops: [Projection.Shop] = try Self.dbRows(
          db, "SELECT shop_id, name FROM shops WHERE account_id = ? ORDER BY shop_id", owner
        ).compactMap { row in
          let id: String = row["shop_id"]
          return shopIDs.contains(id) ? .init(id: id, name: row["name"]) : nil
        }
        let removed: [String] = try Self.dbRows(
          db,
          """
          SELECT item_id FROM removed_items WHERE account_id = ? ORDER BY item_id
          """, owner
        ).map { $0["item_id"] }
        return .init(items: items, decisions: decisions, shops: shops, removed: removed)
      }
    }

    /// Reads comparable decision values directly from the local SQLite row.
    private static func decision(_ row: Row) -> Projection.Decision {
      let id: String = row["decision_id"]
      let meal: String = row["meal_id"]
      let kind: String = row["kind"]
      let origin: String = row["origin"]
      let depth: Int = row["depth"]
      let previous: String? = row["previous_id"]
      let shop: String? = row["shop_id"]
      let seq: Int64? = row["seq"]
      return .init(
        id: id, meal: meal, kind: kind, origin: origin, depth: depth, previous: previous,
        shop: shop, seq: seq)
    }

    /// Queries rows scoped to the authenticated device owner.
    private static func dbRows(_ db: Database, _ sql: String, _ owner: String) throws -> [Row] {
      try Row.fetchAll(db, sql: sql, arguments: [owner])
    }

    /// Requests a fixture-only operation for the exact synthetic account.
    func control(
      _ action: String, owner: String, subject: String, lane: String = "", through: Int = 0,
      photoId: String? = nil, itemId: String? = nil, operationId: String? = nil
    ) async throws -> Projection {
      struct Request: Encodable {
        let action: String
        let owner: String
        let subject: String
        let through: Int
        let photoId: String?
        let itemId: String?
        let operationId: String?
      }
      let endpoint = Self.fixtureEndpoint
      let url = (lane.isEmpty ? endpoint : endpoint.appending(path: lane))
        .appending(path: "__record_sync_fixture")
      var request = URLRequest(url: url)
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONEncoder().encode(
        Request(
          action: action, owner: owner, subject: subject, through: through,
          photoId: photoId, itemId: itemId, operationId: operationId))
      let (data, response) = try await URLSession.shared.data(for: request)
      try #require(
        (response as? HTTPURLResponse)?.statusCode == 200, "action=\(action), lane=\(lane)")
      return try JSONDecoder().decode(Projection.self, from: data)
    }

    static var repository: URL {
      (0..<7).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    }
  }
#endif
