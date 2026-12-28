#if os(macOS) && DEBUG
  import Foundation
  import HONOMEAPI
  import HONOMEStore
  import ImageIO
  import Testing

  @testable import HONOMEAccount

  @Suite(
    "Photo previews over local HTTP", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["HONOME_RECORD_LOCAL"] == "1"))
  struct RecordPreviewLocalTests {
    enum Binding: String, CaseIterable, Sendable {
      case unavailable, ready, unbound
    }

    @Test(arguments: Binding.allCases)
    func visiblePhotoUsesTheConfiguredRecordAPI(binding: Binding) async throws {
      let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      let root = repository.appending(path: "scratchpad")
        .appending(path: "photo-preview-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }

      let fixture = RecordSyncLocalTests()
      let original = try fixture.jpeg(tone: 480, width: 768, height: 1024)
      let preview = root.appending(path: "preview.jpg")
      let originalFile = root.appending(path: "original.jpg")
      try original.write(to: originalFile)
      let converter = Process()
      converter.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
      converter.arguments = [
        "-Z", "512", originalFile.path, "--out", preview.path,
      ]
      converter.standardOutput = FileHandle.nullDevice
      converter.standardError = FileHandle.nullDevice
      try converter.run()
      converter.waitUntilExit()
      try #require(converter.terminationStatus == 0)

      let portFile = root.appending(path: "port")
      let server = Process()
      server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      server.arguments = [
        "node",
        try #require(
          Bundle.module.url(
            forResource: "local-photo-preview", withExtension: "mjs", subdirectory: "Fixtures")
        ).path,
        repository.appending(path: "apps/server/scripts/local.ts").path,
        portFile.path, binding.rawValue, preview.path,
      ]
      var environment = ProcessInfo.processInfo.environment
      environment["GOOGLE_CLIENT_IDS"] = nil
      server.environment = environment
      server.standardOutput = FileHandle.nullDevice
      server.standardError = FileHandle.nullDevice
      try server.run()
      defer { stop(server) }
      let endpoint = try await waitForEndpoint(portFile, server: server)

      let client = try #require(HTTPClient(testLoopback: endpoint, build: 478))
      let subject = "preview-fixture-" + UUID().uuidString.lowercased()
      let source = try await fixture.device(
        root: root.appending(path: "source"), subject: subject, api: client)
      let receiver = try await fixture.device(
        root: root.appending(path: "receiver"), subject: subject, api: client)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000)
      let capture = try CaptureContext(
        itemID: fixture.id(at), photoID: fixture.id(at), atMs: at, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      _ = try await source.storage.protect(original, capture: capture)
      let shown = try #require(
        try await source.storage.recordSnapshot(
          .init(
            nowMs: at, offsetMinutes: 0, online: false,
            preview: .init(capture: capture, newMealID: fixture.id(at)))
        ).preview)
      _ = try await source.storage.save(capture: capture, shown: shown, atMs: at)
      try await source.sync.settleFixtureUploads()
      let position = try await source.storage.syncPosition()
      let input = PhotosReadRequest(
        owner: receiver.ticket.accountId, epoch: try #require(position.epoch),
        photoId: capture.photoID.uuidString.lowercased(), size: 512)
      do {
        let reply = try await receiver.manager.authorized(ticket: receiver.ticket) { token in
          try await client.readRecordPhoto(input, accessToken: token)
        }
        #expect(binding == .ready)
        #expect(reply.previewSize == 512)
        #expect(reply.bytes == (try Data(contentsOf: preview)))
      } catch let failure as HTTPFailure {
        #expect(binding != .ready)
        #expect(failure.status == (binding == .unbound ? 503 : 422))
        #expect(failure.problem?.code == (binding == .unbound ? .unavailable : .previewUnavailable))
      }

      let ports = try #require(await receiver.manager.recordSync(version: "1"))
      let worker = ports.worker
      await worker.setPhotoPriority(.init(visiblePreviews: [capture.photoID]), for: UUID())
      try await worker.synchronize()
      let originalCandidates = try await ports.storage.syncDownloadCandidates(
        preferred: [capture.photoID], requestedOnly: true)
      #expect(originalCandidates.isEmpty == (binding == .unavailable))
      let local = try await ports.storage.recordPreviewURL(photoID: capture.photoID)
      if binding == .unbound {
        let hasPreview = local != nil
        #expect(!hasPreview)
      } else {
        let file = try #require(local)
        let image = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        #expect(decoded.width == 384)
        #expect(decoded.height == 512)
        if binding == .ready { #expect(try Data(contentsOf: file) == Data(contentsOf: preview)) }
        if binding == .unavailable {
          let downloaded = try await ports.storage.syncOriginalURL(photoID: capture.photoID)
          #expect(try Data(contentsOf: downloaded) == original)
        }
      }
      await worker.stop()
    }

    private func waitForEndpoint(_ file: URL, server: Process) async throws -> URL {
      let clock = ContinuousClock()
      let deadline = clock.now + .seconds(120)
      while server.isRunning, clock.now < deadline {
        if let contents = try? String(contentsOf: file, encoding: .utf8),
          let port = UInt16(contents), port > 0,
          let url = URL(string: "http://127.0.0.1:\(port)")
        {
          return url
        }
        try await Task.sleep(for: .milliseconds(50))
      }
      throw URLError(.cannotConnectToHost)
    }

    private func stop(_ server: Process) {
      guard server.isRunning else { return }
      let check = Process()
      check.executableURL = URL(fileURLWithPath: "/bin/ps")
      check.arguments = ["-p", String(server.processIdentifier), "-o", "pid="]
      check.standardOutput = FileHandle.nullDevice
      check.standardError = FileHandle.nullDevice
      guard (try? check.run()) != nil else { return }
      check.waitUntilExit()
      if check.terminationStatus == 0 && server.isRunning { server.terminate() }
      server.waitUntilExit()
    }
  }
#endif
