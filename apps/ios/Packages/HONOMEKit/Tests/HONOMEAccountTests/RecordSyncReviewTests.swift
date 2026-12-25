#if os(macOS) && DEBUG
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEDomain
  import HONOMELocation
  import Synchronization
  import Testing

  @testable import HONOMEAccount
  @testable import HONOMEStore

  /// Hooks every call by index, before and after the real request.
  actor Hooked: RecordWriteAPI {
    typealias Hook = @Sendable (_ index: Int, _ call: String, _ after: Bool) async throws -> Void
    let client: HTTPClient
    var hook: Hook?
    var count = 0
    var log: [String] = []
    var photoReads: [String] = []
    var photoWrites: [String] = []
    var changeReads: [RecordsChangesRequest] = []
    var oneChangePerPage = false
    var omitsLiveProof = false
    var beforePut: (@Sendable (String) async throws -> Void)?

    /// Enables a transport experiment for an exact photo without relying on parallel order.
    func setBeforePut(_ handler: @escaping @Sendable (String) async throws -> Void) {
      beforePut = handler
    }
    /// Stores the real HTTP client behind the test transport.
    init(_ client: HTTPClient) { self.client = client }
    /// Resets the request log and controls the next failures.
    func set(_ hook: Hook?) {
      self.hook = hook
      count = 0
      log = []
      photoReads = []
      photoWrites = []
      changeReads = []
    }
    /// Requests small pages while using the real change endpoint.
    func splitChanges() { oneChangePerPage = true }

    /// Simulates a ready response sent without its full-read attestation.
    func omitLiveProof() { omitsLiveProof = true }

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
      try await run(i.afterPhotoId == nil ? "head" : "head:missing") { [client] in
        try await client.recordsHead(i, accessToken: accessToken)
      }
    }
    /// Loads real change pages through the request hook.
    func recordsChanges(_ i: RecordsChangesRequest, accessToken: String) async throws
      -> RecordsChangesResponse
    {
      changeReads.append(i)
      let input =
        oneChangePerPage && i.through > i.after + 1
        ? RecordsChangesRequest(
          owner: i.owner, epoch: i.epoch, after: i.after, anchor: i.anchor, through: i.after + 1)
        : i
      let page = try await run("changes") { [client] in
        try await client.recordsChanges(input, accessToken: accessToken)
      }
      guard input.through != i.through else { return page }
      return .init(
        owner: page.owner, epoch: page.epoch, high: page.high, entries: page.entries,
        more: (page.entries.last?.seq ?? i.after) < i.through)
    }
    /// Retrieves verified bytes through the request hook.
    func readRecordPhoto(_ i: PhotosReadRequest, accessToken: String) async throws
      -> DownloadedRecordPhoto
    {
      photoReads.append(i.photoId)
      return try await run("read") { [client] in
        try await client.readRecordPhoto(i, accessToken: accessToken)
      }
    }
    /// Reserves the transfer through the request hook.
    func prepareRecordPhoto(
      _ i: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose
    ) async throws
      -> PhotosPrepareResponse
    {
      let reply = try await run("prepare") { [client] in
        try await client.prepareRecordPhoto(i, accessToken: accessToken, purpose: purpose)
      }
      guard omitsLiveProof else { return reply }
      return .init(owner: reply.owner, epoch: reply.epoch, high: reply.high, state: reply.state)
    }
    /// Uploads the actual file through the request hook.
    func putRecordPhoto(
      _ i: PhotosPrepareRequest, file: URL, accessToken: String,
      onProgress: (@Sendable () -> Void)?
    ) async throws {
      photoWrites.append(i.photoId)
      try await beforePut?(i.photoId)
      try await run("put") { [client] in
        try await client.putRecordPhoto(
          i, file: file, accessToken: accessToken, onProgress: onProgress)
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
    func shoot(
      _ s: RecordStorage, at: Int64, place: RecordPlace? = nil,
      position: CapturePosition? = nil, tone: Int
    ) async throws
      -> (item: UUID, photo: UUID, bytes: Data, install: UUID)
    {
      let install = UUID()
      let capture = try CaptureContext(
        itemID: shared.id(at), photoID: shared.id(at), atMs: at, offsetMinutes: 0, timeZone: nil,
        position: position, appVersion: "1", build: 478, installID: install)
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

    /// Sends new work between download batches and keeps the visible photos first.
    @Test func reviewDownloadBlocksSend() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-3")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SystemAccountClock()
      let a = try await bench(root.appending(path: "a"), subject, clock)
      let b = try await bench(root.appending(path: "b"), subject, clock)
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let oldest = try await shoot(a.storage, at: at, tone: 10)
      var visible: Set<UUID> = []
      for i in 1..<8 {
        let shot = try await shoot(a.storage, at: at + Int64(i) * 1000, tone: 10 + i)
        if i <= 3 { visible.insert(shot.photo) }
      }
      try await a.sync.synchronize()
      await b.hooks.set { _, call, after in
        if call == "read", !after { try await Task.sleep(for: .seconds(2)) }
      }
      await b.sync.wake(.sheetOpened, preferredPhotos: visible)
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
      let downloading = ContinuousClock.now + .seconds(10)
      while await b.hooks.photoReads.count < 4, ContinuousClock.now < downloading {
        try await Task.sleep(for: .milliseconds(20))
      }
      // Each pair downloads concurrently, so only the order between pairs is fixed.
      let wanted = Set(visible.map { $0.uuidString.lowercased() })
      let firstPhotos = await b.hooks.photoReads.prefix(4)
      #expect(Set(firstPhotos.prefix(2)).isSubset(of: wanted))
      #expect(wanted.isSubset(of: Set(firstPhotos)))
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
    /// Restages an isolated deletion safely after a failed send without blocking new records.
    @Test(arguments: [500, 422])
    func syncIsolatedRemovalSurvivesRejection(_ status: Int) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("isolated")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let first = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1000) - 100_000
      let removed = try await shoot(first.storage, at: at, tone: 52)
      try await first.sync.synchronize()
      _ = try await first.storage.removeItem(
        removed.item, request: .init(nowMs: at + 1, offsetMinutes: 0, online: false))
      try SQLiteAccountFiles(folder: root).quarantine(at: .now)
      let recovered = try await bench(root, subject, clock)
      let kept = try await shoot(recovered.storage, at: at + 2_000, tone: 53)
      #expect(try await recovered.storage.recoveryBatches().count == 1)
      await recovered.hooks.set { _, call, after in
        if call == "commit:remove", !after { throw HTTPFailure(status: status) }
      }
      for _ in 0..<3 {
        try await recovered.sync.synchronize()
        let revived = try await recovered.storage.read { db, owner in
          try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ?)",
            arguments: [owner, removed.item.uuidString.lowercased()])
        }
        #expect(revived == false)
        #expect(try await recovered.storage.syncStatus().removedItemIDs == [removed.item])
        let pending = try await recovered.storage.read { db, owner in
          try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (SELECT 1 FROM removed_items r JOIN outbox o
                ON o.account_id = r.account_id AND o.op = r.op
                WHERE r.account_id = ? AND r.item_id = ? AND r.accepted_at IS NULL)
              """, arguments: [owner, removed.item.uuidString.lowercased()])
        }
        #expect(pending == true)
        let remote = try await shared.control(
          "projection", owner: recovered.ticket.accountId, subject: subject, lane: "review")
        #expect(remote.items.contains { $0.item == kept.item.uuidString.lowercased() })
        #expect(try await recovered.storage.recoveryBatches().count == 1)
        clock.advance(1_000)
      }
      await recovered.hooks.set(nil)
      for _ in 0..<2 { try await recovered.sync.synchronize() }
      let remote = try await shared.control(
        "projection", owner: recovered.ticket.accountId, subject: subject, lane: "review")
      #expect(remote.removed == [removed.item.uuidString.lowercased()])
      #expect(remote.items.map(\.item) == [kept.item.uuidString.lowercased()])
      #expect(try await recovered.storage.syncStatus().unsentCount == 0)
      #expect(try await recovered.storage.recoveryBatches().isEmpty)
    }
    /// Fetches a suppressed save, shop and roll by sequence after a correction on a later page.
    @Test func syncRefetchesCorrectedFactsFromServer() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("corrected")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1000) - 100_000
      let shop = try shared.id(at)
      let position = CapturePosition(
        point: .init(lat: 12.345, lon: 98.765, accuracyM: 5), measuredAtMs: at,
        source: .photo, reduced: false)
      let shot = try await shoot(
        device.storage, at: at, place: .newShop(id: shop, name: "Fixture Shop"),
        position: position, tone: 45)
      try await device.sync.synchronize()
      let cameraRoll = RecordCameraRoll(
        storage: device.storage, installID: shot.install, library: RecordedFixturePhoto())
      #expect(
        try await cameraRoll.add(photoID: shot.photo, intent: .automatic)
          == .written(localID: "fixture-photo"))
      clock.advance(1_000)
      try await device.sync.synchronize()
      let through = try await device.storage.syncPosition().cursor
      try #require(through == 3)
      let request = RecordReadRequest(nowMs: at + 1, offsetMinutes: 0, online: false)
      _ = try await device.storage.removeItem(shot.item, request: request)
      let removal = try #require(
        try await device.storage.read { db, owner in
          try String.fetchOne(
            db, sql: "SELECT op FROM outbox WHERE account_id = ? AND kind = 'remove'",
            arguments: [owner])
        })
      _ = try await shared.control(
        "rewindVoidRemove", owner: device.ticket.accountId, subject: subject, lane: "review",
        through: through, itemId: shot.item.uuidString.lowercased(), operationId: removal)
      await device.hooks.splitChanges()
      await device.hooks.set { _, call, after in
        if call == "commit:remove", !after { throw HTTPFailure(status: 500) }
      }
      try await device.sync.synchronize()
      let reads = await device.hooks.changeReads
      #expect(reads.map(\.after) == [0, 1, 2, 3, 0, 1, 2])
      #expect(reads.map(\.through) == [4, 4, 4, 4, 1, 2, 3])
      let facts = try await device.storage.read { db, owner in
        let coordinates = try Row.fetchOne(
          db, sql: "SELECT lat, lon FROM shops WHERE account_id = ? AND shop_id = ?",
          arguments: [owner, shop.uuidString.lowercased()])
        let receipts = try String.fetchAll(
          db, sql: "SELECT local_id FROM roll_results WHERE account_id = ?", arguments: [owner])
        return (coordinates?["lat"] as Double?, coordinates?["lon"] as Double?, receipts)
      }
      #expect(facts.0 == position.point.lat)
      #expect(facts.1 == position.point.lon)
      #expect(facts.2 == ["fixture-photo"])
      #expect(try await device.storage.recordSnapshot(request).meal?.items.map(\.id) == [shot.item])
      let file = try await device.storage.syncOriginalURL(photoID: shot.photo)
      #expect(try Data(contentsOf: file) == shot.bytes)
      #expect(try await device.storage.syncStatus().unsentCount == 0)
    }
    /// Exercises the real paginated missing list across a restore and an interrupted pass.
    @Test(arguments: [false, true])
    func retainsRestoredOriginalBeforeLastMissingPage(interrupt: Bool) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("missing-page")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let shot = try await shoot(device.storage, at: at, tone: 64)
      try await device.sync.synchronize()
      let through = try await device.storage.syncPosition().cursor
      let owner = device.ticket.accountId
      _ = try await shared.control(
        "rewind", owner: owner, subject: subject, lane: "review", through: through)
      _ = try await shared.control(
        "losePhotoOnLastPage", owner: owner, subject: subject, lane: "review",
        photoId: shot.photo.uuidString.lowercased())
      let storage = device.storage
      await device.hooks.set { _, call, after in
        if call == "head:missing", !after {
          #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
          #expect(
            try Data(contentsOf: await storage.syncOriginalURL(photoID: shot.photo)) == shot.bytes)
          if interrupt { throw URLError(.networkConnectionLost) }
        }
      }
      if interrupt {
        await #expect(throws: URLError.self) { try await device.sync.synchronize() }
        _ = try await storage.recoverOnLaunch()
        #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
      } else {
        try await device.sync.synchronize()
      }
      #expect(await device.hooks.log.contains("head:missing"))
      await device.hooks.set(nil)
      try await device.sync.synchronize()
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.synchronize()
      #expect(
        try Data(contentsOf: await receiver.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
    }
    /// Dropping or replacing the path interrupts an in-flight PUT without a retry penalty.
    @Test(arguments: [false, true])
    func networkPathChangeRestartsPut(staysOnline: Bool) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("upload-path")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      let shot = try await shoot(device.storage, at: at, tone: 18)
      let entered = AsyncStream.makeStream(of: Void.self)
      let first = Mutex(true)
      let interrupted = Mutex(false)
      await device.hooks.setBeforePut { _ in
        if first.withLock({ first in
          defer { first = false }
          return first
        }) {
          entered.continuation.yield(())
          do { try await Task.sleep(for: .seconds(5)) } catch {
            interrupted.withLock { $0 = true }
            throw error
          }
        }
      }
      await device.sync.start(online: true)
      var starts = entered.stream.makeAsyncIterator()
      _ = await starts.next()
      await device.sync.setOnline(staysOnline)
      for _ in 0..<100 where !interrupted.withLock({ $0 }) {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(interrupted.withLock { $0 })
      let failed = try await device.storage.read { db, owner in
        try Int.fetchOne(
          db,
          sql: """
            SELECT count(*) FROM outbox WHERE account_id = ?
            AND (transient_failures > 0 OR rejection_failures > 0 OR last_code IS NOT NULL)
            """, arguments: [owner])
      }
      #expect(failed == 0)
      if !staysOnline {
        #expect(await device.hooks.photoWrites.count == 1)
        await device.sync.setOnline(true)
      }
      for _ in 0..<150 {
        if try await device.storage.syncStatus().unsentCount == 0 { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      await device.sync.stop()
      #expect(
        await device.hooks.photoWrites
          == Array(repeating: shot.photo.uuidString.lowercased(), count: 2))
      #expect(try await device.storage.syncStatus().unsentCount == 0)
    }

    /// A stalled PUT yields to the visible photo and newer save, then gets an uninterrupted retry.
    @Test func stalledUploadYieldsAndRetryKeepsItsSlot() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("upload-priority")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      let visible = try await shoot(device.storage, at: at, tone: 13)
      let discarded = try await shoot(device.storage, at: at + 1, tone: 12)
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      _ = try await device.storage.trimConfirmedOriginals(budget: 0, reserve: 0)
      let previous = try await shoot(device.storage, at: at + 20_000_000, tone: 14)
      let port = try #require(ProcessInfo.processInfo.environment["HONOME_TRANSFER_PORT"])
      let base = try #require(URL(string: "http://127.0.0.1:\(port)/stall"))
      let peer = try #require(HTTPClient(testLoopback: base, build: 478))
      let buffer = root.appending(path: "stall")
      try Data(repeating: 5, count: 1_000_000).write(to: buffer)
      let id = previous.photo.uuidString.lowercased()
      let firstAttempt = Mutex(true)
      let retryRelease = AsyncStream.makeStream(of: Void.self)
      let firstReply = AsyncStream.makeStream(of: Void.self)
      defer {
        retryRelease.continuation.finish()
        firstReply.continuation.finish()
      }
      let hooks = device.hooks
      await hooks.setBeforePut { photo in
        if photo == id {
          if firstAttempt.withLock({ first in
            defer { first = false }
            return first
          }) {
            firstReply.continuation.yield(())
            try await peer.putRecordPhoto(
              .init(
                owner: id, epoch: id, photoId: id, saveId: id, itemId: id,
                sha256: String(repeating: "a", count: 64), byteCount: 1_000_000,
                mediaType: .imageJpeg),
              file: buffer, accessToken: "fixture")
          } else {
            for await _ in retryRelease.stream { break }
            try Task.checkCancellation()
          }
        }
      }
      await device.sync.useTestUploadYieldDelay()
      await device.sync.start(online: true)
      var begun = firstReply.stream.makeAsyncIterator()
      _ = await begun.next()
      let newer = try await shoot(device.storage, at: at + 40_000_000, tone: 15)
      _ = try await device.storage.removeItem(
        discarded.item, request: .init(nowMs: at + 41_000_000, offsetMinutes: 0, online: true))
      await device.sync.wake(.committed)
      await device.sync.setVisiblePhotos([visible.photo])
      let visibleKey = visible.photo.uuidString.lowercased()
      let newerKey = newer.photo.uuidString.lowercased()
      for _ in 0..<150 {
        if await hooks.photoReads.contains(visibleKey), await hooks.photoWrites.contains(newerKey) {
          break
        }
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(await hooks.log.contains("commit:remove"))
      #expect(await hooks.photoReads.contains(visibleKey))
      #expect(await hooks.photoWrites.contains(newerKey))
      #expect(try await device.storage.syncStatus().unsentCount >= 1)
      let failed = try await device.storage.read { db, owner in
        try Int.fetchOne(
          db,
          sql: """
            SELECT count(*) FROM outbox WHERE account_id = ?
            AND (transient_failures > 0 OR rejection_failures > 0 OR last_code IS NOT NULL)
            """, arguments: [owner])
      }
      #expect(failed == 0)
      for _ in 0..<150 {
        if await hooks.photoWrites.filter({ $0 == id }).count == 2 { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      var latest = [previous, newer]
      for index in 0..<3 {
        latest.append(
          try await shoot(device.storage, at: at + 45_000_000 + Int64(index), tone: 16 + index))
        await device.sync.wake(.committed)
        try await Task.sleep(for: .milliseconds(250))
      }
      let latestKey = try #require(latest.last?.photo.uuidString.lowercased())
      for _ in 0..<150 {
        if await hooks.photoWrites.contains(latestKey) { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(await hooks.photoWrites.contains(latestKey))
      #expect(await hooks.photoWrites.filter { $0 == id }.count == 2)
      retryRelease.continuation.yield(())
      for _ in 0..<150 {
        if try await device.storage.syncStatus().unsentCount == 0 { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      await device.sync.stop()
      #expect(try await device.storage.syncStatus().unsentCount == 0)
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.synchronize()
      for shot in latest {
        let file = try await receiver.storage.syncOriginalURL(photoID: shot.photo)
        #expect(try Data(contentsOf: file) == shot.bytes)
      }
    }

    /// Cuts off an accepted commit while a second photo from the same batch holds its lease.
    @Test func cancelledCommitClosesEveryUploadLease() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-commit-cut")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      let first = try await shoot(device.storage, at: at, tone: 28)
      let second = try await shoot(device.storage, at: at + 20_000_000, tone: 29)
      let (arrivals, arrival) = AsyncStream.makeStream(of: Int.self)
      let storage = device.storage
      await device.hooks.set { (index, call, after) async throws in
        if call.hasPrefix("commit:save"), after {
          let count = try await storage.read { db, owner in
            try Int.fetchOne(
              db, sql: "SELECT count(*) FROM transfers WHERE account_id = ?",
              arguments: [owner]) ?? 0
          }
          arrival.yield(count)
          try await Task.sleep(for: .seconds(10))
        }
      }
      let pass = Task {
        defer { arrival.finish() }
        try await device.sync.synchronize()
      }
      var events = arrivals.makeAsyncIterator()
      let active = await events.next()
      pass.cancel()
      _ = await pass.result
      #expect(active == 2)
      let left = try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM transfers WHERE account_id = ?",
          arguments: [owner])
      }
      #expect(left == 0)

      await device.hooks.set(nil)
      try await clearRollForRetention(storage)
      await device.sync.useTestRetentionBudget(0)
      try await device.sync.synchronize()
      try await device.sync.synchronize()
      #expect(try await retentionStates(storage) == ["evicted", "evicted"])
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.synchronize()
      for shot in [first, second] {
        let file = try await receiver.storage.syncOriginalURL(photoID: shot.photo)
        #expect(try Data(contentsOf: file) == shot.bytes)
      }
    }

    /// Protects a known local copy until an unchanged-epoch head reports the cloud loss.
    @Test func headReportsLossBeforeEviction() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-head-loss")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let shot = try await shoot(device.storage, at: at, tone: 24)
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      let position = try await device.storage.syncPosition()
      _ = try await shared.control(
        "losePhotoOnLastPage", owner: device.ticket.accountId, subject: subject, lane: "review",
        photoId: shot.photo.uuidString.lowercased())
      let storage = device.storage
      await device.hooks.set { (index, call, after) async throws in
        if index == 0 && call == "head" {
          #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
          if after {
            #expect(
              try Data(contentsOf: await storage.syncOriginalURL(photoID: shot.photo)) == shot.bytes
            )
          }
        }
      }
      try await device.sync.synchronize()
      #expect(try await storage.syncPosition().epoch == position.epoch)
      #expect(await device.hooks.log.contains("put"))
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.synchronize()
      #expect(
        try Data(contentsOf: await receiver.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
    }

    /// Keeps previous proof while a new head is in flight or fails before yielding a result.
    @Test(arguments: [false, true])
    func failedHeadKeepsRetentionProof(duringRequest: Bool) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-head")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      _ = try await shoot(device.storage, at: at, tone: 21)
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      let storage = device.storage
      await device.hooks.set { _, call, after in
        if call == "head", !after {
          if duringRequest {
            #expect(
              try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
          }
          throw URLError(.notConnectedToInternet)
        }
      }
      await device.sync.useTestRetentionBudget(0)
      await #expect(throws: URLError.self) { try await device.sync.synchronize() }
      #expect(try await retentionStates(storage) == ["evicted"])
    }

    /// An unproved oldest photo cannot obstruct release of confirmed originals.
    @Test(arguments: [503, 409, 200])
    func failedProofDoesNotBlockOtherOriginals(status: Int) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("failed-proof")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      let older = try await shoot(device.storage, at: at, tone: 30)
      _ = try await shoot(device.storage, at: at + 20_000_000, tone: 31)
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      try await device.storage.write { db, owner in
        try db.execute(
          sql:
            "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, older.photo.uuidString.lowercased()])
      }
      if status == 200 {
        await device.hooks.omitLiveProof()
      } else {
        await device.hooks.set { _, call, after in
          if call == "prepare", !after { throw HTTPFailure(status: status) }
        }
      }
      await device.sync.useTestRetentionBudget(0)
      try await device.sync.synchronize()
      #expect(try await retentionStates(device.storage) == ["available", "evicted"])
      #expect(
        try Data(contentsOf: await device.storage.syncOriginalURL(photoID: older.photo))
          == older.bytes)
    }

    /// A lost or corrupt cloud object with an unreadable local copy leaves other proofs usable.
    @Test(arguments: ["losePhoto", "corruptPhoto"])
    func unavailableRepairWaitsAndKeepsLocalBytes(_ fault: String) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-repair-unavailable")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      let older = try await shoot(device.storage, at: at, tone: 32)
      _ = try await shoot(device.storage, at: at + 20_000_000, tone: 33)
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      let file = try await device.storage.syncOriginalURL(photoID: older.photo)
      let damaged = Data(repeating: 0, count: older.bytes.count)
      try damaged.write(to: file)
      _ = try await shared.control(
        fault, owner: device.ticket.accountId, subject: subject, lane: "review",
        photoId: older.photo.uuidString.lowercased())
      try await device.storage.write { db, owner in
        try db.execute(
          sql:
            "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, older.photo.uuidString.lowercased()])
      }
      await device.hooks.set(nil)
      await device.sync.useTestRetentionBudget(0)
      try await device.sync.synchronize()
      #expect(await device.hooks.log.filter { $0 == "prepare" }.count == 1)
      #expect(await !device.hooks.log.contains("put"))
      #expect(try await retentionStates(device.storage) == ["available", "evicted"])
      #expect(try Data(contentsOf: file) == damaged)
      await device.hooks.set(nil)
      try await device.sync.synchronize()
      #expect(await !device.hooks.log.contains("prepare"))
    }

    /// Older originals regain proof under pressure after restore, receipt loss or isolation.
    @Test(arguments: ["restore", "lostReceipt", "isolation"])
    func refreshesOnlyDueRetentionProofs(_ scenario: String) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-proofs")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      var device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      var photos: [UUID] = []
      var sizes: [Int64] = []
      for index in 0..<3 {
        let shot = try await shoot(
          device.storage, at: at + Int64(index) * 20_000_000, tone: 31 + index)
        photos.append(shot.photo)
        sizes.append(Int64(shot.bytes.count))
      }
      if scenario == "lostReceipt" {
        await device.hooks.set { _, call, after in
          if call.hasPrefix("commit:save"), after { throw URLError(.networkConnectionLost) }
        }
      }
      try await device.sync.synchronize()
      await device.hooks.set(nil)
      clock.advance(4)
      try await device.sync.synchronize()
      let through = try await device.storage.syncPosition().cursor
      if scenario == "restore" {
        _ = try await shared.control(
          "rewind", owner: device.ticket.accountId, subject: subject, lane: "review",
          through: through)
      } else if scenario == "isolation" {
        try SQLiteAccountFiles(folder: root).quarantine(at: clock.now())
        device = try await bench(root, subject, clock)
      }
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      let ready = try await retentionStates(device.storage)
      #expect(ready == Array(repeating: "available", count: 3))
      await device.hooks.set(nil)
      try await device.sync.synchronize()
      #expect(await !device.hooks.log.contains("prepare"))

      let firstPassTarget = scenario == "restore" ? sizes.dropFirst().reduce(0, +) : 0
      let firstPassCount = scenario == "restore" ? 1 : 2
      await device.sync.useTestRetentionBudget(firstPassTarget)
      await device.hooks.set(nil)
      try await device.sync.synchronize()
      #expect(await device.hooks.log.filter { $0 == "prepare" }.count == firstPassCount)
      let partial = try await retentionStates(device.storage)
      #expect(
        partial == Array(repeating: "evicted", count: firstPassCount)
          + Array(repeating: "available", count: 3 - firstPassCount))
      await device.sync.useTestRetentionBudget(0)
      await device.hooks.set(nil)
      try await device.sync.synchronize()
      #expect(await device.hooks.log.filter { $0 == "prepare" }.count == 3 - firstPassCount)
      let final = try await retentionStates(device.storage)
      #expect(final == Array(repeating: "evicted", count: 3))
      #expect(try await device.storage.syncDownloadCandidates().isEmpty)
      #expect(try await device.storage.syncDownloadCandidates(preferred: Set(photos)).count == 3)
    }

    /// If the probe finds no object, repair sends the same bytes before retention may release them.
    @Test func retentionProbeQueuesRepairWithoutReleasing() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-repair")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let source = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let shot = try await shoot(source.storage, at: at, tone: 71)
      await source.hooks.set { _, call, after in
        if call.hasPrefix("commit:save"), after { throw URLError(.networkConnectionLost) }
      }
      try await source.sync.synchronize()
      await source.hooks.set(nil)
      try await source.sync.synchronize()
      try await clearRollForRetention(source.storage)
      _ = try await shared.control(
        "losePhoto", owner: source.ticket.accountId, subject: subject, lane: "review",
        photoId: shot.photo.uuidString.lowercased())
      await source.sync.useTestRetentionBudget(0)
      await source.hooks.set { _, call, after in
        if call == "prepare", !after { throw HTTPFailure(status: 503) }
      }
      try await source.sync.synchronize()
      try await source.sync.synchronize()
      #expect(await source.hooks.log.filter { $0 == "prepare" }.count == 1)
      #expect(
        try Data(contentsOf: await source.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
      clock.advance(4)
      await source.hooks.set(nil)
      try await source.sync.synchronize()
      #expect(
        try Data(contentsOf: await source.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
      #expect(try await queue(source.storage).contains { $0.hasPrefix("save") })
      try await source.sync.synchronize()
      #expect(await source.hooks.log.contains("put"))
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.synchronize()
      #expect(
        try Data(contentsOf: await receiver.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
    }

    /// New record work interrupts a reread and leaves the original in place.
    @Test func recordWakeInterruptsRetentionProbe() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-yield")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let shot = try await shoot(device.storage, at: at, tone: 20)
      try await device.sync.synchronize()
      try await clearRollForRetention(device.storage)
      try await device.storage.write { db, owner in
        try db.execute(
          sql: "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ?",
          arguments: [owner])
      }
      let (requests, started) = AsyncStream.makeStream(of: Void.self)
      let cancelled = Mutex(false)
      await device.hooks.set { _, call, after in
        guard call == "prepare", !after else { return }
        started.yield(())
        do { try await Task.sleep(for: .seconds(3)) } catch {
          cancelled.withLock { $0 = true }
          throw error
        }
      }
      await device.sync.useTestRetentionBudget(0)
      let pass = Task { try await device.sync.synchronize() }
      var iterator = requests.makeAsyncIterator()
      await iterator.next()
      await device.sync.wake(.committed)
      try await pass.value
      #expect(cancelled.withLock { $0 })
      #expect(
        try Data(contentsOf: await device.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
    }

    /// A late save can carry the chosen place back to an empty meal without resending its history.
    @Test func lateSaveKeepsOldPlaceHistoryWithSameCurrentChoice() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("late-place-history")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let first = try await bench(root.appending(path: "first"), subject, clock)
      let second = try await bench(root.appending(path: "second"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let original = try await shoot(first.storage, at: at, place: .home, tone: 14)
      let request = RecordReadRequest(nowMs: at + 10_000, offsetMinutes: 0, online: false)
      var current: UUID?
      var older: Set<String> = []
      for (index, place) in [RecordPlace.noPlace, .home, .noPlace, .home].enumerated() {
        let meal = try #require(try await first.storage.recordSnapshot(request).meal)
        if case .decided(let old, _) = meal.place { older.insert(old.decisionId) }
        current = try await first.storage.changeMealPlace(
          shown: meal, place: place, atMs: at + Int64(index + 1))
      }
      let currentID = try #require(current).uuidString.lowercased()
      try await first.sync.synchronize()
      try await second.sync.synchronize()
      let next = try await shoot(second.storage, at: at + 5_000, tone: 15)
      let localMeal = try #require(try await second.storage.recordSnapshot(request).meal)
      #expect(localMeal.items.contains { $0.id == original.item && $0.id != next.item })
      _ = try await first.storage.removeItem(original.item, request: request)
      try await first.sync.synchronize()
      try await second.sync.synchronize()
      try await first.sync.synchronize()

      let server = try await shared.control(
        "projection", owner: first.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.map(\.item) == [next.item.uuidString.lowercased()])
      #expect(server.decisions.map(\.id) == [currentID])
      for device in [first, second] {
        let meal = try #require(try await device.storage.recordSnapshot(request).meal)
        guard case .decided(let value, _) = meal.place else {
          Issue.record("The late item has no chosen place")
          continue
        }
        #expect(value.decisionId == currentID)
        let ids = try await device.storage.read { db, owner in
          try String.fetchAll(
            db, sql: "SELECT decision_id FROM place_decisions WHERE account_id = ? AND meal_id = ?",
            arguments: [owner, meal.id.uuidString.lowercased()])
        }
        #expect(older.count == 4)
        #expect(Set(ids).subtracting(server.decisions.map(\.id)) == older)
      }
    }

    /// Reads filename-independent state in capture-time order.
    private func retentionStates(_ storage: RecordStorage) async throws -> [String] {
      try await storage.read { db, owner in
        try String.fetchAll(
          db,
          sql: """
            SELECT l.state FROM local_photos l JOIN photos p USING (account_id, photo_id)
            WHERE l.account_id = ? ORDER BY p.at
            """, arguments: [owner])
      }
    }

    /// The regression isolates retention from the OS camera-roll queue.
    private func clearRollForRetention(_ storage: RecordStorage) async throws {
      try await storage.write { db, owner in
        try db.execute(sql: "DELETE FROM roll_jobs WHERE account_id = ?", arguments: [owner])
      }
    }
  }
  extension RecordSync {
    /// Scales the priority yield deadline for the loopback test.
    fileprivate func useTestUploadYieldDelay() { uploadYieldInterval = .milliseconds(150) }

    /// Exercises pressure with small fixture originals.
    fileprivate func useTestRetentionBudget(_ budget: Int64) {
      retentionBudget = budget
      retentionReserve = 0
    }
  }
#endif
