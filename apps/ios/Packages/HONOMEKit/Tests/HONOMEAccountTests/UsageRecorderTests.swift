#if os(macOS) && DEBUG
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEStore
  import Synchronization
  import Testing

  @testable import HONOMEAccount

  extension RecordSyncReviewTests {
    /// Restores consent after reconnecting while record saves and synchronization remain independent.
    @Test(.timeLimit(.minutes(1))) func usageConsentFromMeEnablesTheRecordWorker() async throws {
      let root = try folder("usage-me")
      defer { try? FileManager.default.removeItem(at: root) }
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: "review"), build: 478))
      var accountAPI = StubAPI()
      accountAPI.onAttempt = { try await client.startAttempt($0) }
      accountAPI.onSignIn = { try await client.signIn($0) }
      let meStarted = Mutex(false)
      let meReply = ReplyGate<Void>()
      accountAPI.onMe = {
        meStarted.withLock { $0 = true }
        try await meReply.request()
        return try await client.me(accessToken: $0)
      }
      let device = try await RecordSyncLocalTests().device(
        root: root, subject: "sync-fixture-" + UUID().uuidString.lowercased(),
        api: client, accountAPI: accountAPI)
      try await device.sync.settleFixtureUploads()
      let sync = try #require(
        await device.manager.recordSync(
          version: "1", expected: device.ticket, collectDevelopmentUsage: true))
      let usage = try #require(sync.worker.usage)
      await device.manager.updateConnectivity(false)
      await sync.worker.start(online: false)
      defer {
        Task {
          await meReply.reply(.success(()))
          await sync.worker.stop()
        }
      }
      await usage.save()
      #expect(try await usageCount(sync.storage) == 0)

      await device.manager.updateConnectivity(true)
      for _ in 0..<100 {
        if meStarted.withLock({ $0 }) { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      try #require(meStarted.withLock { $0 })
      await meReply.waitForRequest()
      #expect(await device.manager.state.usageConsent == .unknown)

      let at = Int64(Date.now.timeIntervalSince1970 * 1_000) - 1_000
      let saved = try await shoot(sync.storage, at: at, tone: 73)
      try await device.sync.settleFixtureUploads()
      #expect(try await sync.storage.syncStatus().unsentCount == 0)
      #expect(
        try await sync.storage.recordPhotoURL(itemID: saved.item, photoID: saved.photo) != nil)
      #expect(try await usageCount(sync.storage) == 0)

      await meReply.reply(.success(()))
      for _ in 0..<100 {
        if try await usageCount(sync.storage) > 0 { break }
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(try await usageCount(sync.storage) == 1)
      await usage.save()
      #expect(try await usageCount(sync.storage) == 2)
      await device.manager.updateConnectivity(true)
      #expect(try await usageCount(sync.storage) == 2)
      await usage.flush()
      #expect(try await usageCount(sync.storage) == 0)
    }

    /// Unknown and withdrawn consent never collect. Every emitted row has only approved fields.
    @Test func usageUsesAllowlistedFieldsAndConsent() async throws {
      let root = try folder("usage-queue")
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      try await device.sync.settleFixtureUploads()
      let sent = UsageCapture()
      let usage = UsageRecorder(
        storage: device.storage, ticket: device.ticket, clock: clock, build: 478,
        send: { try await sent.send($0) }, isActive: { true })
      await usage.appOpen()
      await usage.setConsent(.confirmed(privacyOrdinal: 1))
      await usage.appOpen()
      await usage.cameraOpen()
      await usage.shutter()
      await usage.save()
      await usage.retake()
      await usage.placeChange(.shop)
      await usage.remove()
      await usage.download()
      await usage.permission(.location(.reduced))
      await usage.flush()
      let requests = await sent.requests
      let request = try #require(requests.first)
      #expect(requests.count == 1)
      #expect(
        request.events.map(\.name) == [
          .appOpen, .cameraOpen, .shutter, .save, .retake, .placeChange, .remove, .download,
          .permission,
        ])
      #expect(request.events.compactMap(\.detail) == [.shop, .location])
      #expect(request.events.compactMap(\.answer) == [.reduced])
      let object = try #require(
        JSONSerialization.jsonObject(with: APICodec.encoder().encode(request)) as? [String: Any])
      #expect(Set(object.keys) == ["owner", "epoch", "events"])
      let events = try #require(object["events"] as? [[String: Any]])
      for event in events {
        #expect(Set(event.keys) == ["eventId", "name", "occurredAt", "detail", "answer", "build"])
      }
      await usage.save()
      await usage.setConsent(.denied)
      await usage.shutter()
      await usage.flush()
      #expect(await sent.requests.count == 1)
      #expect(try await usageCount(device.storage) == 0)
    }

    /// Bounded storage preserves IDs across lost replies and ignores out-of-scope acknowledgments.
    @Test func usageBoundsExpiryAndResends() async throws {
      let root = try folder("usage-bounds")
      defer { try? FileManager.default.removeItem(at: root) }
      let device = try await bench(
        root, "sync-fixture-" + UUID().uuidString.lowercased(), SeedClock(.now))
      try await device.sync.settleFixtureUploads()
      let clock = SeedClock(.now)
      let sent = UsageCapture()
      let at = clock.now()
      let uptime = ContinuousClock.now
      let usage = UsageRecorder(
        storage: device.storage, ticket: device.ticket, clock: clock, build: 478,
        uptime: { uptime.advanced(by: .seconds(clock.now().timeIntervalSince(at))) },
        send: { try await sent.send($0) }, isActive: { true })
      await usage.setConsent(.confirmed(privacyOrdinal: 1))
      await usage.appOpen()
      for _ in 0..<500 { await usage.save() }
      #expect(try await usageCount(device.storage) == 500)
      await sent.failNext()
      await usage.flush()
      #expect(try await usageCount(device.storage) == 500)
      clock.advance(60)
      await usage.flush()
      let requests = await sent.requests
      #expect(requests.count == 2)
      #expect(requests.first?.events == requests.last?.events)
      #expect(requests.first?.events.map(\.name) == Array(repeating: .save, count: 50))
      #expect(try await usageCount(device.storage) == 450)
      // A backward wall-clock change cannot make the persisted queue dated in the future.
      clock.advance(-86_400)
      await usage.save()
      #expect(try await usageCount(device.storage) == 451)
      clock.advance(8 * 86_400)
      _ = await usage.editUsageConsent()
      await usage.flush()
      #expect(try await usageCount(device.storage) == 0)
      await usage.save()
      #expect(try await usageCount(device.storage) == 1)
      let restart = UsageRecorder(
        storage: device.storage, ticket: device.ticket, clock: clock, build: 478,
        send: { try await sent.send($0) }, isActive: { true })
      clock.advance(8 * 86_400)
      await restart.setConsent(.confirmed(privacyOrdinal: 1))
      await restart.flush()
      #expect(try await usageCount(device.storage) == 0)
    }

    /// Verifies the actual HTTP route with a signed-in fixture and keeps old work isolated.
    @Test func usageUsesRealRouteAndRejectsOldSession() async throws {
      let root = try folder("usage-http")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, "sync-fixture-" + UUID().uuidString.lowercased(), clock)
      try await device.sync.settleFixtureUploads()
      let usage = UsageRecorder(
        storage: device.storage, ticket: device.ticket, clock: clock, build: 478,
        send: { try await device.manager.sendUsage($0, ticket: device.ticket) },
        isActive: { await device.manager.syncSessionIsActive(device.ticket) })
      await usage.setConsent(.confirmed(privacyOrdinal: 1))
      await usage.appOpen()
      let wall = Int64(clock.now().timeIntervalSince1970 * 1000)
      let request = try #require(
        try await device.storage.read { db, owner in
          try Row.fetchOne(
            db, sql: "SELECT event_id FROM usage_events WHERE account_id = ?",
            arguments: [owner]
          ).map { $0["event_id"] as String }
        })
      await usage.flush()
      #expect(try await usageCount(device.storage) == 0)
      let epoch = try #require(try await device.storage.syncPosition().epoch)
      let event = UsageEventsRequestEventsItem(
        eventId: request, name: .appOpen,
        occurredAt: Date(timeIntervalSince1970: Double(wall) / 1000),
        detail: nil, answer: nil, build: 478)
      let replay = try await device.manager.sendUsage(
        .init(owner: device.ticket.accountId, epoch: epoch, events: [event]), ticket: device.ticket)
      #expect(replay.accepted == [request])
      try await device.manager.signOut()
      await usage.save()
      let other = try await bench(root, "sync-fixture-" + UUID().uuidString.lowercased(), clock)
      try await other.sync.settleFixtureUploads()
      #expect(try await usageCount(other.storage) == 0)
      await #expect(throws: AccountOperationError.stale) {
        try await device.manager.sendUsage(
          .init(owner: device.ticket.accountId, epoch: epoch, events: [event]),
          ticket: device.ticket)
      }
    }

    /// A stalled usage reply does not occupy record transport or retain rows after withdrawal.
    @Test func usageDoesNotBlockCaptureOrSync() async throws {
      let root = try folder("usage-stalled")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, "sync-fixture-" + UUID().uuidString.lowercased(), clock)
      try await device.sync.settleFixtureUploads()
      let hold = UsageReplyHold()
      let usage = UsageRecorder(
        storage: device.storage, ticket: device.ticket, clock: clock, build: 478,
        send: { await hold.send($0) }, isActive: { true })
      await usage.setConsent(.confirmed(privacyOrdinal: 1))
      await usage.save()
      let pending = Task { await usage.flush() }
      defer { Task { await hold.release() } }
      await hold.waitUntilSending()
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 1_000
      let saved = try await shoot(device.storage, at: at, tone: 73)
      try await device.sync.settleFixtureUploads()
      #expect(try await device.storage.syncStatus().unsentCount == 0)
      #expect(
        try await device.storage.recordPhotoURL(itemID: saved.item, photoID: saved.photo) != nil)
      await usage.setConsent(.denied)
      await hold.release()
      await pending.value
      #expect(try await usageCount(device.storage) == 0)
    }

    /// Counts only the current account's locally queued events.
    private func usageCount(_ storage: RecordStorage) async throws -> Int {
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM usage_events WHERE account_id = ?", arguments: [owner])
          ?? 0
      }
    }
  }

  private actor UsageCapture {
    var requests: [UsageEventsRequest] = []
    var failing = false

    /// Drops the next reply after capturing the submitted body.
    func failNext() { failing = true }

    /// Replies as the usage endpoint would, with only submitted event IDs.
    func send(_ request: UsageEventsRequest) throws -> UsageEventsResponse {
      requests.append(request)
      if failing {
        failing = false
        throw URLError(.networkConnectionLost)
      }
      return .init(
        owner: request.owner, epoch: request.epoch, high: 0,
        accepted: request.events.map(\.eventId), rejected: [])
    }
  }
  private actor UsageReplyHold {
    private var sending = false
    private var released = false
    private var observed: CheckedContinuation<Void, Never>?
    private var continuation: CheckedContinuation<Void, Never>?

    /// Waits for the usage request to reach its transport.
    func waitUntilSending() async {
      if !sending { await withCheckedContinuation { observed = $0 } }
    }

    /// Releases a pending HTTP response.
    func release() {
      released = true
      continuation?.resume()
      continuation = nil
    }

    /// Suspends only usage network work, then acknowledges the originally submitted rows.
    func send(_ request: UsageEventsRequest) async -> UsageEventsResponse {
      sending = true
      observed?.resume()
      observed = nil
      if !released { await withCheckedContinuation { continuation = $0 } }
      return .init(
        owner: request.owner, epoch: request.epoch, high: 0,
        accepted: request.events.map(\.eventId), rejected: [])
    }
  }
#endif
