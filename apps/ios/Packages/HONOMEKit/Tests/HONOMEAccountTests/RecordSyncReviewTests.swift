#if os(macOS) && DEBUG
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEDomain
  import HONOMELocation
  import HONOMEStore
  import Synchronization
  import Testing

  @testable import HONOMEAccount

  /// Hooks every call by index, before and after the real request.
  actor Hooked: RecordWriteAPI {
    typealias Hook = @Sendable (_ index: Int, _ call: String, _ after: Bool) async throws -> Void
    let client: HTTPClient
    var hook: Hook?
    var count = 0
    var log: [String] = []
    /// Stores the real HTTP client behind the test transport.
    init(_ client: HTTPClient) { self.client = client }
    /// Resets the request log and controls the next failures.
    func set(_ hook: Hook?) {
      self.hook = hook
      count = 0
      log = []
    }
    /// Injects a fault before or after the recorded HTTP exchange.
    func run<T: Sendable>(_ name: String, _ body: @Sendable () async throws -> T) async throws -> T
    {
      let index = count
      count += 1
      log.append(name)
      try await hook?(index, name, false)
      let value = try await body()
      try await hook?(index, name, true)
      return value
    }
    /// Loads a real head through the request hook.
    func recordsHead(_ i: RecordsHeadRequest, accessToken: String) async throws
      -> RecordsHeadResponse
    {
      try await run("head") { [client] in try await client.recordsHead(i, accessToken: accessToken)
      }
    }
    /// Loads real change pages through the request hook.
    func recordsChanges(_ i: RecordsChangesRequest, accessToken: String) async throws
      -> RecordsChangesResponse
    {
      try await run("changes") { [client] in
        try await client.recordsChanges(i, accessToken: accessToken)
      }
    }
    /// Retrieves verified bytes through the request hook.
    func readRecordPhoto(_ i: PhotosReadRequest, accessToken: String) async throws
      -> DownloadedRecordPhoto
    {
      try await run("read") { [client] in
        try await client.readRecordPhoto(i, accessToken: accessToken)
      }
    }
    /// Reserves the transfer through the request hook.
    func prepareRecordPhoto(_ i: PhotosPrepareRequest, accessToken: String) async throws
      -> PhotosPrepareResponse
    {
      try await run("prepare") { [client] in
        try await client.prepareRecordPhoto(i, accessToken: accessToken)
      }
    }
    /// Uploads the actual file through the request hook.
    func putRecordPhoto(_ i: PhotosPrepareRequest, file: URL, accessToken: String) async throws {
      try await run("put") { [client] in
        try await client.putRecordPhoto(i, file: file, accessToken: accessToken)
      }
    }
    /// Records the operation kinds making up the real commit.
    func commitRecords(_ i: RecordsCommitRequest, accessToken: String) async throws
      -> RecordsCommitResponse
    {
      try await run("commit:" + i.operations.map(\.kind.rawValue).joined(separator: "+")) {
        [client] in
        try await client.commitRecords(i, accessToken: accessToken)
      }
    }
  }

  struct Bench {
    let storage: RecordStorage
    let sync: RecordSync
    let ticket: SessionTicket
    let manager: SessionManager
    let hooks: Hooked
  }

  private struct RecordedFixturePhoto: RecordPhotoLibrary {
    /// The fixture represents an already-authorized photo library.
    func authorization() async -> RecordRollAuthorization { .allowed }

    /// Returns the same authorization without requiring an OS prompt.
    func requestAuthorization() async -> RecordRollAuthorization { .allowed }

    /// Produces a stable synthetic receipt without modifying the system photo library.
    func add(_ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void)
      async throws -> String
    {
      let receipt = "fixture-photo"
      placeholder(receipt)
      return receipt
    }
  }

  @Suite(
    "Record sync regressions", .serialized,
    .enabled(
      if: ProcessInfo.processInfo.environment["HONOME_RECORD_LOCAL"] == "1"))
  struct RecordSyncReviewTests {
    private let shared = RecordSyncLocalTests()

    /// Creates a private folder for one regression case.
    func folder(_ s: String) throws -> URL {
      let root = FileManager.default.temporaryDirectory.appending(path: s + "-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      return root
    }
    /// Creates a fixture device in its dedicated server lane.
    func bench(
      _ root: URL, _ subject: String, _ clock: any AccountClock,
      capacity: (@Sendable () async throws -> Int64?)? = nil
    ) async throws -> Bench {
      let lane = "review"
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: lane), build: 478))
      let hooks = Hooked(client)
      let d = try await shared.device(
        root: root, subject: subject, api: client, syncClock: clock, transport: hooks,
        downloadCapacity: capacity)
      return .init(
        storage: d.storage, sync: d.sync, ticket: d.ticket, manager: d.manager, hooks: hooks)
    }
    @discardableResult
    /// Protects and saves one identifiable original.
    func shoot(_ s: RecordStorage, at: Int64, place: RecordPlace? = nil, tone: Int) async throws
      -> (item: UUID, photo: UUID, bytes: Data, install: UUID)
    {
      let install = UUID()
      let capture = try CaptureContext(
        itemID: shared.id(at), photoID: shared.id(at), atMs: at, offsetMinutes: 0, timeZone: nil,
        position: nil, appVersion: "1", build: 478, installID: install)
      let bytes = try shared.jpeg(tone: tone)
      let draft = try await s.protect(bytes, capture: capture)
      if let place {
        _ = try await s.selectPreviewPlace(
          itemID: capture.itemID, revision: draft.revision, place: place, surface: .preview)
      }
      let shown = try #require(
        try await s.recordSnapshot(
          .init(
            nowMs: at + 1, offsetMinutes: 0, online: false,
            preview: .init(capture: capture, newMealID: shared.id(at)))
        ).preview)
      _ = try await s.save(capture: capture, shown: shown, atMs: at)
      return (capture.itemID, capture.photoID, bytes, install)
    }
    /// Reads durable send state used by the regression assertions.
    func queue(_ s: RecordStorage) async throws -> [String] {
      try await s.read { db, owner in
        try String.fetchAll(
          db,
          sql: """
            SELECT kind || ' code=' || coalesce(last_code,'-') || ' attempts=' || attempts || ' repair=' || repair
             || ' replay=' || coalesce(replay_order,'-') FROM outbox WHERE account_id = ? ORDER BY kind
            """, arguments: [owner])
      }
    }
    /// A standalone place for a meal whose only save is refused.
    @Test func reviewEmptyMealSpin() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-1")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let a = try await bench(root, subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      try await shoot(a.storage, at: at, tone: 1)
      let req = RecordReadRequest(nowMs: at + 1, offsetMinutes: 0, online: false)
      let meal = try #require(try await a.storage.recordSnapshot(req).meal)
      _ = try await a.storage.changeMealPlace(shown: meal, place: .home, atMs: at + 5)
      await a.hooks.set { _, call, after in
        if call == "put", !after { throw HTTPFailure(status: 500) }
      }
      var elapsed = 0.0
      var passes = 0
      while elapsed < 120 {
        try? await a.sync.synchronize()
        passes += 1
        let now = Int64(clock.now().timeIntervalSince1970 * 1000)
        let next = try await a.storage.nextSyncRetry(after: now) ?? now + 60_000
        let wait = min(Double(next - now) / 1000, 60)
        clock.advance(wait + 0.001)
        elapsed += wait + 0.001
      }
      #expect(passes < 12)
      #expect(await !a.hooks.log.contains("commit:place"))
    }

    /// Dependents sent after their save failed get the 1/5/15 minute schedule.
    @Test func reviewDependentBackoff() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-2")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let a = try await bench(root, subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let shot = try await shoot(a.storage, at: at, tone: 2)
      _ = try await a.storage.finishLocation(itemID: shot.item, status: .unavailable, atMs: at + 5)
      let library = RecordCameraRoll(
        storage: a.storage, installID: shot.install, library: RecordedFixturePhoto())
      try #require(
        try await library.add(photoID: shot.photo, intent: .automatic)
          == .written(localID: "fixture-photo"))
      #expect(try await queue(a.storage).contains { $0.hasPrefix("roll ") })
      await a.hooks.set { _, call, after in
        if call == "put", !after { throw URLError(.timedOut) }
      }
      for _ in 0..<4 {
        try await a.sync.synchronize()
        clock.advance(1_000)
      }
      #expect(await !a.hooks.log.contains("commit:locate"))
      #expect(await !a.hooks.log.contains("commit:roll"))
      await a.hooks.set(nil)
      try? await a.sync.synchronize()
      let log = await a.hooks.log
      let save = try #require(log.firstIndex(of: "commit:save"))
      let locate = try #require(log.firstIndex(of: "commit:locate"))
      let roll = try #require(log.firstIndex(of: "commit:roll"))
      #expect(save < locate && save < roll)
      #expect(try await a.storage.syncStatus().unsentCount == 0)
    }

    /// New saves wait for the whole download backlog.
    @Test func reviewDownloadBlocksSend() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-3")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SystemAccountClock()
      let a = try await bench(root.appending(path: "a"), subject, clock)
      let b = try await bench(root.appending(path: "b"), subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let oldest = try await shoot(a.storage, at: at, tone: 10)
      for i in 1..<8 { try await shoot(a.storage, at: at + Int64(i) * 1000, tone: 10 + i) }
      try await a.sync.synchronize()
      await b.hooks.set { _, call, after in
        if call == "read", !after { try await Task.sleep(for: .seconds(2)) }
      }
      await b.sync.start(online: true)
      let reading = ContinuousClock.now + .seconds(10)
      while await !b.hooks.log.contains("read"), ContinuousClock.now < reading {
        try await Task.sleep(for: .milliseconds(20))
      }
      try #require(await b.hooks.log.contains("read"))
      _ = try await b.storage.removeItem(
        oldest.item, request: .init(nowMs: at + 60_001, offsetMinutes: 0, online: false))
      try await shoot(b.storage, at: at + 60_000, tone: 40)
      let begin = ContinuousClock.now
      await b.sync.wake(.committed)
      while await !b.hooks.log.contains(where: { $0.hasPrefix("commit:save") }) {
        try await Task.sleep(for: .milliseconds(20))
        if begin.duration(to: .now) > .seconds(30) { break }
      }
      let log = await b.hooks.log
      await b.sync.stop()
      let firstCommit = try #require(log.firstIndex(where: { $0.hasPrefix("commit:save") }))
      let removal = try #require(log.firstIndex(of: "commit:remove"))
      #expect(removal < firstCommit)
      #expect(log[..<firstCommit].filter { $0 == "read" }.count <= 2)
    }

    /// A pending repair when the server is rewound.
    @Test func reviewRepairThenRestore() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-4")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let a = try await bench(root, subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let shot = try await shoot(a.storage, at: at, place: .home, tone: 3)
      try await a.sync.synchronize()
      _ = try await shared.control(
        "losePhoto", owner: a.ticket.accountId, subject: subject, lane: "review",
        photoId: shot.photo.uuidString.lowercased())
      do {
        _ = try await a.manager.authorized(ticket: a.ticket) {
          [
            hooks = a.hooks, owner = a.ticket.accountId,
            epoch = try await a.storage.syncPosition().epoch!
          ] in
          try await hooks.client.readRecordPhoto(
            .init(owner: owner, epoch: epoch, photoId: shot.photo.uuidString.lowercased()),
            accessToken: $0)
        }
      } catch {}
      await a.hooks.set { _, call, after in
        if call == "put", !after { throw HTTPFailure(status: 500) }
      }
      try? await a.sync.synchronize()
      #expect(try await queue(a.storage).contains(where: { $0.contains("repair=1") }))
      await a.hooks.set(nil)
      _ = try await shared.control(
        "rewind", owner: a.ticket.accountId, subject: subject, lane: "review", through: 0)
      for _ in 0..<6 {
        clock.advance(1000)
        try? await a.sync.synchronize()
      }
      let server = try await shared.control(
        "projection", owner: a.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.count == 1)
      #expect(server.decisions.count == 1)
      #expect(try await a.storage.syncStatus().unsentCount == 0)
    }

    /// Both devices removed one item; the winner's receipt is lost with the restore.
    @Test func reviewRemovalLostOnRestore() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-5")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let a = try await bench(root.appending(path: "a"), subject, clock)
      let b = try await bench(root.appending(path: "b"), subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let shot = try await shoot(a.storage, at: at, tone: 4)
      try await a.sync.synchronize()
      try await b.sync.synchronize()
      let req = RecordReadRequest(nowMs: at + 1, offsetMinutes: 0, online: false)
      #expect(try await b.storage.recordSnapshot(req).meal?.items.count == 1)
      _ = try await a.storage.removeItem(shot.item, request: req)
      _ = try await b.storage.removeItem(shot.item, request: req)
      // b's removal is accepted between a's read and a's commit; a then loses the connection.
      let bs = b.sync
      let seen = Mutex(false)
      await a.hooks.set { _, call, after in
        if call == "commit:remove", !after { try await bs.synchronize() }
        if call == "commit:remove", after { seen.withLock { $0 = true } }
        if call == "head", !after, seen.withLock({ $0 }) { throw URLError(.networkConnectionLost) }
      }
      try? await a.sync.synchronize()
      await a.hooks.set(nil)
      #expect(seen.withLock { $0 })
      _ = try await shared.control(
        "rewind", owner: a.ticket.accountId, subject: subject, lane: "review", through: 1)
      for _ in 0..<4 {
        clock.advance(1000)
        try? await a.sync.synchronize()
      }
      let server = try await shared.control(
        "projection", owner: a.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.isEmpty)
      #expect(server.removed == [shot.item.uuidString.lowercased()])
      let c = try await bench(root.appending(path: "c"), subject, clock)
      try await c.sync.synchronize()
      #expect(try await c.storage.recordSnapshot(req).meal == nil)
    }

    /// A refused removal in comparison holds everything else.
    @Test func reviewStuckRemovalBlocks() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-6")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let a = try await bench(root, subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let one = try await shoot(a.storage, at: at, tone: 5)
      try await a.sync.synchronize()
      _ = try await a.storage.removeItem(
        one.item, request: .init(nowMs: at + 1, offsetMinutes: 0, online: false))
      _ = try await shared.control(
        "rewind", owner: a.ticket.accountId, subject: subject, lane: "review", through: 1)
      let new = try await shoot(a.storage, at: at + 1000, tone: 6)
      await a.hooks.set { _, call, after in
        if call == "commit:remove", !after { throw HTTPFailure(status: 422) }
      }
      for _ in 0..<10 {
        clock.advance(1000)
        try? await a.sync.synchronize()
      }
      let log = await a.hooks.log
      let removal = try #require(log.firstIndex(of: "commit:remove"))
      let save = try #require(log.firstIndex(of: "commit:save"))
      #expect(removal < save)
      let local = try await a.storage.recordSnapshot(
        .init(nowMs: at + 2_000, offsetMinutes: 0, online: false))
      #expect(local.meal?.items.map(\.id) == [new.item])
      #expect(try await a.storage.syncStatus().removedItemIDs == [one.item])
      #expect(try await a.storage.syncPosition().cursor == 2)
      let remote = try await shared.control(
        "projection", owner: a.ticket.accountId, subject: subject, lane: "review")
      #expect(remote.items.contains { $0.item == one.item.uuidString.lowercased() })
      #expect(remote.items.contains { $0.item == new.item.uuidString.lowercased() })
    }

    /// A Retry-After recorded while the device clock ran ahead.
    @Test func reviewRetryAfterClock() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-7")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(Date.now.addingTimeInterval(86_400 * 30))
      let a = try await bench(root, subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      try await shoot(a.storage, at: at, tone: 5)
      await a.hooks.set { _, call, after in
        if call == "prepare", !after { throw HTTPFailure(status: 429, retryAfter: "60") }
      }
      try? await a.sync.synchronize()
      await a.hooks.set(nil)
      clock.advance(-86_400 * 30)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      try await a.storage.adjustSyncRetry(atMs: now, release: true)
      try? await a.sync.synchronize()
      let next = try await a.storage.nextSyncRetry(after: now) ?? now
      #expect((1...60_001).contains(next - now))
      #expect(await !a.hooks.log.contains("put"))
      clock.advance(61)
      try await a.sync.synchronize()
      #expect(try await a.storage.syncStatus().unsentCount == 0)
    }
    /// A rejection after transient errors still uses the first rejection interval.
    @Test func reviewSeparateRetryCounters() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-8")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let recordAt = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      try await shoot(device.storage, at: recordAt, tone: 8)
      for status in [500, 500, 422, 500] {
        await device.hooks.set { _, call, after in
          if call == "commit:save", !after { throw HTTPFailure(status: status) }
        }
        try await device.sync.synchronize()
        let now = Int64(clock.now().timeIntervalSince1970 * 1000)
        let deadline = try #require(try await device.storage.nextSyncRetry(after: now))
        if status == 422 {
          #expect((59_999...60_001).contains(deadline - now))
        } else {
          #expect(deadline - now <= 18_001)
        }
        clock.advance(1_000)
      }
    }
    /// Low space pauses originals while metadata and newly saved records continue to synchronize.
    @Test func reviewLowSpacePausesOnlyDownloads() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-9")
      defer { try? FileManager.default.removeItem(at: root) }
      let bytes = Mutex<Int64>(511 * 1024 * 1024)
      let source = try await bench(root.appending(path: "source"), subject, SystemAccountClock())
      let target = try await bench(root.appending(path: "target"), subject, SystemAccountClock()) {
        bytes.withLock { $0 }
      }
      let now = Int64(Date.now.timeIntervalSince1970 * 1000)
      let earlier = try await shoot(source.storage, at: now - 100_000, tone: 12)
      try await source.sync.synchronize()
      let outgoing = try await shoot(target.storage, at: now, tone: 19)
      try await target.sync.synchronize()
      #expect(await !target.hooks.log.contains("read"))
      #expect(
        try await target.storage.syncDownloadCandidates().map(\.id) == [
          earlier.photo.uuidString.lowercased()
        ])
      #expect(try await target.storage.syncStatus().unsentCount == 0)
      let server = try await shared.control(
        "projection", owner: target.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.contains(where: { $0.photo == outgoing.photo.uuidString.lowercased() }))
      bytes.withLock { $0 = 520 * 1024 * 1024 }
      try await target.sync.synchronize()
      let received = try await target.storage.syncOriginalURL(photoID: earlier.photo)
      #expect(try Data(contentsOf: received) == earlier.bytes)
    }

    /// An empty meal with no remaining possible save does not leave a periodic place operation.
    @Test func reviewEmptyMealWithoutCaptureIsCleaned() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-10")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      _ = try await shoot(device.storage, at: now - 100_000, tone: 20)
      let meal = try #require(
        try await device.storage.recordSnapshot(.init(nowMs: now, offsetMinutes: 0, online: false))
          .meal)
      let selected = try await device.storage.changeMealPlace(shown: meal, place: .home, atMs: now)
      try await device.storage.write { db, owner in
        // The meal's only record was removed by the other device while its choice was queued.
        try db.execute(
          sql: "DELETE FROM outbox WHERE account_id = ? AND kind = 'save'", arguments: [owner])
        try db.execute(
          sql: "DELETE FROM memberships WHERE account_id = ? AND meal_id = ?",
          arguments: [owner, meal.id.uuidString.lowercased()])
      }
      try await device.sync.synchronize()
      #expect(await device.hooks.log.filter { $0 == "commit:place" }.count == 1)
      let remains = try await device.storage.read { db, owner in
        try Bool.fetchOne(
          db, sql: "SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND op = ?)",
          arguments: [owner, selected.uuidString.lowercased()])
      }
      #expect(remains == false)
    }
    /// A newly queued save cannot bypass a 429 deadline on an earlier request.
    @Test func reviewRateLimitBlocksOtherSavesUntilDeadline() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-11")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      try await shoot(device.storage, at: now - 120_000, tone: 21)
      await device.hooks.set { _, call, after in
        if call == "commit:save", !after { throw HTTPFailure(status: 429, retryAfter: "60") }
      }
      try await device.sync.synchronize()
      await device.hooks.set(nil)
      try await shoot(device.storage, at: now - 100_000, tone: 22)
      clock.advance(59)
      try await device.sync.synchronize()
      #expect(await !device.hooks.log.contains("prepare"))
      clock.advance(2)
      try await device.sync.synchronize()
      #expect(await device.hooks.log.filter { $0 == "commit:save" }.count == 2)
      #expect(try await device.storage.syncStatus().unsentCount == 0)
    }
  }
#endif
