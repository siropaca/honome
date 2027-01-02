#if os(macOS) && DEBUG
  import CoreGraphics
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEDomain
  import ImageIO
  import Testing

  @testable import HONOMEAccount
  @testable import HONOMEStore

  /// Exercises the packaged Swift client using the real Node and PGlite contract.
  @Suite(
    "Record sync over local HTTP",
    .enabled(if: ProcessInfo.processInfo.environment["HONOME_RECORD_LOCAL"] == "1"))
  struct RecordSyncLocalTests {
    /// Uses the loopback port assigned to this test process.
    static var fixtureEndpoint: URL {
      let port = ProcessInfo.processInfo.environment["HONOME_RECORD_PORT"] ?? "8795"
      return URL(string: "http://127.0.0.1:\(port)")!
    }

    /// Signs in twice, sends a paired capture, retrieves its bytes and applies a remote removal.
    @Test func transfersAndRemovesAcrossTwoSessions() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: Self.fixtureEndpoint, build: 478))
      let subject = "transfer-" + UUID().uuidString.lowercased()
      let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "scratchpad")
        .appending(path: "wire-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: folder) }
      let left = try await device(
        root: folder.appending(path: "left"), subject: subject, api: client)
      let right = try await device(
        root: folder.appending(path: "right"), subject: subject, api: client)
      let now = Int64((Date.now.timeIntervalSince1970 * 1000).rounded())
      let capture = try CaptureContext(
        itemID: id(now), photoID: id(now), atMs: now, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      let original = try jpeg()
      let draft = try await left.storage.protect(original, capture: capture)
      let meal = try id(now)
      let preview = RecordReadRequest(
        nowMs: now, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: meal))
      _ = try await left.storage.selectPreviewPlace(
        itemID: capture.itemID, revision: draft.revision, place: .home, surface: .preview)
      let seen = try await left.storage.recordSnapshot(preview)
      _ = try await left.storage.save(
        capture: capture, shown: try #require(seen.preview), atMs: now)
      let local = try await left.storage.access { store in
        let current = try store.originalURL(for: capture)
        let path = "picked/\(store.owner)/\(UUID().recordKey).original"
        let destination = store.root.appending(path: path)
        try DurableRecordFiles.directory(destination.deletingLastPathComponent())
        try FileManager.default.moveItem(at: current, to: destination)
        try store.write { db, owner in
          try db.execute(
            sql: """
              UPDATE local_photos SET path = ?, publication_version = publication_version + 1
              WHERE account_id = ? AND photo_id = ?
              """, arguments: [path, owner, capture.photoID.recordKey])
        }
        return destination
      }
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      let request = RecordReadRequest(nowMs: now, offsetMinutes: 0, online: false)
      let received = try await right.storage.recordSnapshot(request)
      #expect(received.meal?.id == meal)
      guard case .decided(let decision, _) = received.meal?.place else {
        Issue.record("Missing received place decision")
        return
      }
      #expect(decision.kind == .home)
      #expect(received.meal?.items.map(\.id) == [capture.itemID])
      #expect(received.accountUnsentCount == 0)
      #expect(try await left.storage.recordSnapshot(request).accountUnsentCount == 0)
      let file = try await right.storage.syncOriginalURL(photoID: capture.photoID)
      #expect(try Data(contentsOf: file) == original)
      _ = try await right.storage.removeItem(capture.itemID, request: request)
      try await right.sync.settleFixtureUploads()
      try await left.sync.settleFixtureUploads()
      #expect(try await left.storage.recordSnapshot(request).band == .empty)
      #expect(try await right.storage.recordSnapshot(request).accountUnsentCount == 0)
      #expect(!FileManager.default.fileExists(atPath: local.path))
      #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func editsConvergeAcrossTwoDevicesAfterALostReply() async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 478))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "edit-fixture-" + UUID().uuidString.lowercased()
      let clock = SeedClock(.now)
      let faults = SeedFaults(client)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client,
        syncClock: clock, transport: faults)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client,
        syncClock: clock)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      let capture = try CaptureContext(
        itemID: id(now), photoID: id(now), atMs: now, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      _ = try await left.storage.protect(jpeg(), capture: capture)
      let meal = try id(now)
      let input = RecordReadRequest(
        nowMs: now, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: meal))
      let preview = try #require(try await left.storage.recordSnapshot(input).preview)
      _ = try await left.storage.save(capture: capture, shown: preview, atMs: now)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      var first = RecordEditDraftPayload(
        start: try await left.storage.itemEditContext(capture.itemID))
      var second = RecordEditDraftPayload(
        start: try await right.storage.itemEditContext(capture.itemID))
      first.name = "first"
      second.memo = "second"
      second.setFeelingAnswer(.love, answeredAt: now + 2)
      _ = try await left.storage.completeItemEdit(
        first, expectedRevision: 0,
        unnamedLabel: "fixture", atMs: now + 1, offsetMinutes: 0)
      _ = try await right.storage.completeItemEdit(
        second, expectedRevision: 0,
        unnamedLabel: "fixture", atMs: now + 2, offsetMinutes: 0)
      await faults.inject(.lostCommit)
      clock.advance(10)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      clock.advance(10)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      for device in [left, right] {
        let fields = try await device.storage.itemEditContext(capture.itemID).fields
        #expect(fields.name.value == "first")
        #expect(fields.memo.value == "second")
        #expect(fields.feeling.value == .love)
        #expect(try await device.storage.syncStatus().unsentCount == 0)
      }

      for (index, fault) in [SeedFaults.Fault.editNotFound(1), .editMismatch].enumerated() {
        let when = now + Int64(20 + index)
        let start = try await left.storage.itemEditContext(capture.itemID)
        let revision = try await left.storage.itemEditDraftRevision(capture.itemID)
        var pending = RecordEditDraftPayload(start: start)
        let text = "retry \(index)"
        pending.memo = text
        _ = try await left.storage.completeItemEdit(
          pending, expectedRevision: revision,
          unnamedLabel: "fixture", atMs: when, offsetMinutes: 0)
        let bytes = try #require(try await editBytes(left.storage))
        for (attempt, delay) in [60.0, 300, 900].enumerated() {
          await faults.inject(fault)
          try await left.sync.settleFixtureUploads()
          #expect(try await editBytes(left.storage) == bytes)
          #expect(try await left.storage.itemEditContext(capture.itemID).fields.memo.value == text)
          if attempt == 2 {
            clock.advance(60)
            await faults.inject(nil)
            try await left.storage.adjustSyncRetry(
              atMs: Int64(clock.now().timeIntervalSince1970 * 1_000), release: false)
            try await left.sync.settleFixtureUploads()
            #expect(try await editBytes(left.storage) == bytes)
            clock.advance(delay - 60)
          } else {
            clock.advance(delay)
          }
        }
        try await left.sync.settleFixtureUploads()
        try await right.sync.settleFixtureUploads()
        #expect(try await editBytes(left.storage) == nil)
        #expect(try await right.storage.itemEditContext(capture.itemID).fields.memo.value == text)
      }

      for index in 0..<5 {
        let start = try await left.storage.itemEditContext(capture.itemID)
        let revision = try await left.storage.itemEditDraftRevision(capture.itemID)
        var pending = RecordEditDraftPayload(start: start)
        pending.memo = "group \(index)"
        _ = try await left.storage.completeItemEdit(
          pending, expectedRevision: revision, unnamedLabel: "fixture",
          atMs: now + 30 + Int64(index), offsetMinutes: 0)
      }
      await faults.inject(.editNotFound(4))
      try await left.sync.synchronize()
      let rejections = try await left.storage.read { db, owner in
        try Int.fetchOne(
          db,
          sql: """
            SELECT count(*) FROM outbox WHERE account_id = ? AND kind = 'edit'
              AND rejection_failures = 1
            """, arguments: [owner])
      }
      #expect(rejections == 4)
      try await right.sync.synchronize()
      #expect(
        try await right.storage.itemEditContext(capture.itemID).fields.memo.value == "group 4")
      try await left.sync.synchronize()
      #expect(try await left.storage.syncPosition().mode == .normal)
    }

    @Test func questionsAndDeclinedConvergeAfterALostReply() async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 478))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "question-fixture-" + UUID().uuidString.lowercased()
      let clock = SeedClock(.now)
      let otherClock = SeedClock(clock.now().addingTimeInterval(-600))
      let faults = SeedFaults(client)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock,
        transport: faults)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client, syncClock: otherClock)
      let now = Int64((clock.now().timeIntervalSince1970 * 1000).rounded())
      let capturedAt = now - 18_000_000
      let capture = try CaptureContext(
        itemID: id(capturedAt), photoID: id(capturedAt), atMs: capturedAt, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      let meal = try id(capturedAt)
      _ = try await left.storage.protect(jpeg(), capture: capture)
      let request = RecordReadRequest(
        nowMs: capturedAt, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: meal))
      let preview = try #require(try await left.storage.recordSnapshot(request).preview)
      _ = try await left.storage.save(capture: capture, shown: preview, atMs: capturedAt)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      await exchangeQuestions(left.sync)
      let unchanged = await faults.questionExchanges
      await exchangeQuestions(left.sync)
      #expect(await faults.questionExchanges == unchanged)

      // Both devices decide without communicating, with the right device's clock behind.
      let context = RecordFeelingQuestionContext(
        foreground: try await left.storage.recordSnapshot(
          .init(nowMs: now, offsetMinutes: 0, online: false)),
        foregroundID: 1, online: false, canShow: true, offsetMinutes: 0)
      #expect(await left.sync.showFeelingQuestion(context)?.display == .start)
      #expect(await right.sync.showFeelingQuestion(context)?.display == .start)
      await faults.inject(.lostQuestionReply)
      await exchangeQuestions(left.sync)
      let epoch = try #require(try await left.storage.syncPosition().epoch)
      #expect(
        try await left.storage.prepareFeelingQuestionSync(
          epoch: epoch, bandMealID: nil, lookupBand: false, atMs: now) != nil)
      let opening = try #require(await right.sync.openFeelingQuestion(context))
      #expect(opening.itemID == capture.itemID)
      var card = RecordEditDraftPayload(
        start: try await right.storage.itemEditContext(capture.itemID))
      card.setFeelingAnswer(.declined, answeredAt: now - 599_000)
      _ = try await right.storage.completeItemEdit(
        card, expectedRevision: 0, unnamedLabel: "fixture", atMs: now - 599_000,
        offsetMinutes: 0, question: opening)
      otherClock.advance(2)
      try await right.sync.settleFixtureUploads()
      #expect(try await right.storage.syncStatus().unsentCount == 0)
      await exchangeQuestions(right.sync)

      clock.advance(90)
      try await left.sync.settleFixtureUploads()
      await exchangeQuestions(left.sync)
      let leftFields = try await left.storage.itemEditContext(capture.itemID).fields
      #expect(leftFields.feeling.answer == .declined)
      #expect(await left.sync.showFeelingQuestion(context) == nil)
      let merged = try await left.storage.read { db, owner in
        try String.fetchOne(
          db, sql: "SELECT reason FROM meal_questions WHERE account_id = ?", arguments: [owner])
      }
      #expect(merged == "opened")
      #expect(
        try await left.storage.prepareFeelingQuestionSync(
          epoch: epoch, bandMealID: nil, lookupBand: false, atMs: now + 90_000) == nil)
    }

    func exchangeQuestions(_ sync: RecordSync) async {
      await sync.startQuestionExchange()
      await sync.questionFlight?.value
    }

    private func editBytes(_ storage: RecordStorage) async throws -> Data? {
      try await storage.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'edit'",
          arguments: [owner])
      }
    }

    typealias FixtureDevice = (
      storage: RecordStorage, sync: RecordSync, ticket: SessionTicket, manager: SessionManager
    )

    /// Builds a test device with the genuine account flow and a separate SQLite store.
    func device(
      root: URL, subject: String, api: HTTPClient, accountAPI: (any AccountAPI)? = nil,
      syncClock: any AccountClock = SystemAccountClock(),
      transport: (any RecordWriteAPI)? = nil,
      downloadCapacity: (@Sendable () async throws -> Int64?)? = nil
    ) async throws -> FixtureDevice {
      let manager = SessionManager(
        files: SQLiteAccountFiles(folder: root), secure: InMemorySecureStore(),
        api: accountAPI ?? api,
        google: LocalGoogle(subject: subject), build: 478, channel: .direct, recordRemote: api)
      try await manager.launch()
      await manager.signIn(connected: true)
      let ticket = try #require(await manager.sessionTicket)
      let database = try #require(await manager.database as? SQLiteAccountDatabase)
      let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
      _ = try await storage.recoverOnLaunch()
      return (
        storage,
        .init(
          storage: storage, ticket: ticket, sessions: manager, remote: transport ?? api,
          clock: syncClock, downloadCapacity: downloadCapacity),
        ticket, manager
      )
    }

    /// Generates a stable-version record ID paired with the fixture's capture time.
    func id(_ now: Int64) throws -> UUID {
      let bytes = withUnsafeBytes(of: UUID().uuid) { Array($0.prefix(10)) }
      return try uuidV7(timestampMs: now, randomBytes: bytes)
    }

    /// Encodes real image bytes to exercise the same decoder as the app.
    func jpeg(tone: Int = 0, width: Int = 12, height: Int = 8) throws -> Data {
      let bitmap = try #require(
        CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      bitmap.setFillColor(
        red: CGFloat(tone % 256) / 255, green: CGFloat(tone / 256 % 256) / 255,
        blue: CGFloat(tone / 65_536 % 256) / 255, alpha: 1)
      bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
      let image = try #require(bitmap.makeImage())
      let result = NSMutableData()
      let writer = try #require(
        CGImageDestinationCreateWithData(
          result, "public.jpeg" as CFString, 1, nil))
      CGImageDestinationAddImage(writer, image, nil)
      try #require(CGImageDestinationFinalize(writer))
      return result as Data
    }

    struct LocalGoogle: GoogleSignIn {
      let subject: String

      /// Mints an ID token from the worktree's test issuer and the server's real attempt nonce.
      func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity {
        let email = "fixture@example.invalid"
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
          .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
          .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", "scripts/token.ts", nonce, subject, email]
        process.currentDirectoryURL = root.appending(path: "apps/server")
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw GoogleSignInError.failed }
        return .init(
          idToken: String(decoding: data, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines),
          subject: subject, email: email, expiresAt: Date.now.addingTimeInterval(600))
      }
    }
  }
#endif
