#if os(macOS) && DEBUG
  import CoreGraphics
  import Foundation
  import HONOMEAPI
  import HONOMEDomain
  import HONOMEStore
  import ImageIO
  import Testing

  @testable import HONOMEAccount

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
      #expect(!FileManager.default.fileExists(atPath: file.path))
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
    func jpeg(tone: Int = 0) throws -> Data {
      let bitmap = try #require(
        CGContext(
          data: nil, width: 12, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      bitmap.setFillColor(
        red: CGFloat(tone % 256) / 255, green: CGFloat(tone / 256 % 256) / 255,
        blue: CGFloat(tone / 65_536 % 256) / 255, alpha: 1)
      bitmap.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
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
