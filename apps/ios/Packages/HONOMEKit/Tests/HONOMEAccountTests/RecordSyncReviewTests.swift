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
    var commits: [RecordsCommitRequest] = []
    var commitReplies: [RecordsCommitResponse] = []
    var oneChangePerPage = false
    var omitsLiveProof = false
    var beforePrepare: (@Sendable (String) async throws -> Void)?
    var beforePut: (@Sendable (String) async throws -> Void)?
    var previewReader: (@Sendable (PhotosReadRequest) async throws -> DownloadedRecordPhoto)?

    func setPreviewReader(
      _ reader: @escaping @Sendable (PhotosReadRequest) async throws -> DownloadedRecordPhoto
    ) {
      previewReader = reader
    }

    /// Enables a transport experiment for an exact photo without relying on parallel order.
    func setBeforePut(_ handler: @escaping @Sendable (String) async throws -> Void) {
      beforePut = handler
    }
    /// Injects a fault for an exact photo before its reservation.
    func setBeforePrepare(_ handler: @escaping @Sendable (String) async throws -> Void) {
      beforePrepare = handler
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
      commits = []
      commitReplies = []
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
      if i.size == nil { photoReads.append(i.photoId) }
      return try await run(i.size == nil ? "read" : "read:preview") { [client, previewReader] in
        if i.size == 512, let previewReader { return try await previewReader(i) }
        return try await client.readRecordPhoto(i, accessToken: accessToken)
      }
    }
    /// Reserves the transfer through the request hook.
    func prepareRecordPhoto(
      _ i: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose
    ) async throws
      -> PhotosPrepareResponse
    {
      try await beforePrepare?(i.photoId)
      let reply = try await run("prepare") { [client] in
        try await client.prepareRecordPhoto(i, accessToken: accessToken, purpose: purpose)
      }
      guard omitsLiveProof else { return reply }
      return .init(owner: reply.owner, epoch: reply.epoch, high: reply.high, state: reply.state)
    }
    /// Uploads the actual file through the request hook.
    func putRecordPhoto(
      _ i: PhotosPrepareRequest, file: URL, accessToken: String
    ) async throws {
      photoWrites.append(i.photoId)
      try await beforePut?(i.photoId)
      try await run("put") { [client] in
        try await client.putRecordPhoto(
          i, file: file, accessToken: accessToken)
      }
    }
    /// Records the operation kinds making up the real commit.
    func commitRecords(_ i: RecordsCommitRequest, accessToken: String) async throws
      -> RecordsCommitResponse
    {
      commits.append(i)
      return try await run("commit:" + i.operations.map(\.kind.rawValue).joined(separator: "+")) {
        [client] in
        let reply = try await client.commitRecords(i, accessToken: accessToken)
        await self.noteCommitReply(reply)
        return reply
      }
    }

    private func noteCommitReply(_ reply: RecordsCommitResponse) { commitReplies.append(reply) }
  }

  private actor FixturePreviewReader {
    let saves: [String: String]
    let unavailable: String
    let jpeg: Data
    var requested: Set<String> = []
    var requests: [String] = []
    var failure: HTTPFailure?

    func failWith(_ failure: HTTPFailure?) { self.failure = failure }

    init(saves: [String: String], unavailable: String, jpeg: Data) {
      self.saves = saves
      self.unavailable = unavailable
      self.jpeg = jpeg
    }

    func read(_ input: PhotosReadRequest) throws
      -> DownloadedRecordPhoto
    {
      requested.insert(input.photoId)
      requests.append(input.photoId)
      if let failure { throw failure }
      if input.photoId == unavailable {
        throw HTTPFailure(
          status: 422,
          problem: .init(
            type: "urn:honome:error:preview_unavailable", title: "", status: 422,
            code: .previewUnavailable))
      }
      guard let save = saves[input.photoId] else { throw URLError(.badServerResponse) }
      return .init(
        owner: input.owner, epoch: input.epoch, photoID: input.photoId, saveID: save,
        mediaType: "image/jpeg", byteCount: jpeg.count, bytes: jpeg, previewSize: input.size)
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
    @Test func mealMemoRoundTripsAndPurgesAfterALostReply() async throws {
      let root = try folder("meal-memo-wire")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "fixture-" + UUID().uuidString.lowercased()
      let source = try await bench(root.appending(path: "source"), subject, clock)
      let target = try await bench(root.appending(path: "target"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 20_000
      let item = try await shoot(source.storage, at: at, tone: 31)
      let request = RecordReadRequest(nowMs: at + 4, offsetMinutes: 0, online: true)
      let meal = try #require(try await source.storage.recordSnapshot(request).meal?.id)
      let card = try await source.storage.openMealMemo(meal)
      var memo = RecordMealMemoDraftPayload(start: try #require(card.context))
      memo.text = "  fixture\r\ntext  "  // check-literals: allow test input
      _ = try await source.storage.completeMealMemo(
        memo, expectedRevision: card.revision, atMs: at + 1, offsetMinutes: 0)
      await source.hooks.set { _, call, after in
        if call == "commit:mealMemo", after { throw URLError(.networkConnectionLost) }
      }
      try await source.sync.settleFixtureUploads()
      try await target.sync.settleFixtureUploads()
      let receivedMemo = try await target.storage.mealSnapshot(id: meal)?.memo
      #expect(receivedMemo == "  fixture\ntext")
      let replies = await source.hooks.commitReplies.flatMap(\.results)
      let memoEntry = try #require(replies.compactMap(\.entry).first { $0.kind == "mealMemo" })
      #expect(replies.compactMap(\.entry).filter { $0.kind == "mealMemo" }.count == 1)
      await source.hooks.set(nil)
      try await source.sync.synchronize()
      try await target.sync.synchronize()
      let memoOps = try await target.storage.read { db, owner in
        try String.fetchAll(
          db, sql: "SELECT op FROM inbox WHERE account_id = ? AND kind = 'mealMemo'",
          arguments: [owner])
      }
      #expect(memoOps == [memoEntry.op])
      let shown = try #require(try await target.storage.removalContext(item.item, request: request))
      #expect(shown.isLastItem && shown.hasMealMemo)
      _ = try await target.storage.removeItem(item.item, request: request, expected: shown)
      try await target.sync.settleFixtureUploads()
      try await source.sync.settleFixtureUploads()
      #expect(try await source.storage.mealSnapshot(id: meal) == nil)
      #expect(try await target.storage.recordSignOutSummary().unsentCount == 0)
      let hasText = try await source.storage.read { db, owner in
        try Bool.fetchOne(
          db,
          sql:
            "SELECT EXISTS (SELECT 1 FROM meal_memos WHERE account_id = ? AND value IS NOT NULL)",
          arguments: [owner]) == true
      }
      #expect(!hasText)
    }

    @Test func isolatedDatabaseRestoresUnsentMealMemoAndDraft() async throws {
      let root = try folder("meal-memo-recovery")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "fixture-" + UUID().uuidString.lowercased()
      let source = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 20_000
      _ = try await shoot(source.storage, at: at, tone: 44)
      try await source.sync.settleFixtureUploads()
      let request = RecordReadRequest(nowMs: at + 3, offsetMinutes: 0, online: true)
      let meal = try #require(try await source.storage.recordSnapshot(request).meal?.id)
      let card = try await source.storage.openMealMemo(meal)
      var memo = RecordMealMemoDraftPayload(start: try #require(card.context))
      memo.text = "fixture saved memo"  // check-literals: allow test input
      _ = try await source.storage.completeMealMemo(
        memo, expectedRevision: card.revision, atMs: at + 1, offsetMinutes: 0)
      let reopened = try await source.storage.openMealMemo(meal)
      var draft = RecordMealMemoDraftPayload(start: try #require(reopened.context))
      draft.text = "fixture unfinished memo"  // check-literals: allow test input
      draft.selection = 8..<10
      _ = try await source.storage.writeMealMemoDraft(
        draft, expectedRevision: reopened.revision, updatedAt: at + 2)
      await source.sync.stop()
      await source.storage.stopPreviewWork()
      let database = try #require(await source.manager.database as? SQLiteAccountDatabase)
      try database.queue.close()
      try SQLiteAccountFiles(folder: root).quarantine(at: .now)
      let recovered = try await bench(root, subject, clock)
      try await recovered.sync.settleFixtureUploads()
      #expect(try await recovered.storage.mealSnapshot(id: meal)?.memo == memo.text)
      let state = try await recovered.storage.openMealMemo(meal)
      guard case .read(let restored)? = state.draft else {
        Issue.record("Missing recovered meal memo draft")
        return
      }
      #expect(restored.payload == draft)
      #expect(try await recovered.storage.recoveryBatches().isEmpty)
    }

    @Test func visiblePreviewsOnlyFallBackToTheExplicitlyUnavailableOriginal() async throws {
      let root = try folder("stage-four-preview")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "fixture-" + UUID().uuidString.lowercased()
      let source = try await bench(root.appending(path: "source"), subject, clock)
      let time = Int64(clock.now().timeIntervalSince1970 * 1_000) - 20_000
      let first = try await shoot(source.storage, at: time, tone: 24)
      let second = try await shoot(source.storage, at: time + 1, tone: 25)
      let offscreen = try await shoot(source.storage, at: time + 2, tone: 26)
      try await source.sync.settleFixtureUploads()
      let firstWork = try #require(try await source.storage.previewWork(first.photo))
      let secondWork = try #require(try await source.storage.previewWork(second.photo))
      let preview = FixturePreviewReader(
        saves: [
          firstWork.photo.id: firstWork.photo.saveID, secondWork.photo.id: secondWork.photo.saveID,
        ],
        unavailable: firstWork.photo.id, jpeg: second.bytes)
      let capacity = Mutex<Int64>(32 << 20)
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock) {
        capacity.withLock { $0 }
      }
      await receiver.hooks.setPreviewReader { try await preview.read($0) }
      let worker = receiver.sync
      await worker.setPhotoPriority(
        .init(visiblePreviews: [first.photo, second.photo]), for: UUID())
      try await worker.synchronize()
      #expect(await preview.requested.isEmpty)
      capacity.withLock { $0 = 34 << 20 }
      try await worker.synchronize()
      #expect(await receiver.hooks.photoReads.isEmpty)
      capacity.withLock { $0 = 40 << 20 }
      clock.advance(120)
      try await worker.synchronize()
      #expect(await preview.requested == Set([firstWork.photo.id, secondWork.photo.id]))
      #expect(await receiver.hooks.photoReads == [firstWork.photo.id])
      #expect(try await receiver.storage.recordPreviewURL(photoID: first.photo) != nil)
      #expect(try await receiver.storage.recordPreviewURL(photoID: second.photo) != nil)
      #expect(try await receiver.storage.recordPreviewURL(photoID: offscreen.photo) == nil)
      await worker.stop()
    }

    @Test func legacyPreviewFallbackOnlyReadsVisiblePhotos() async throws {
      let root = try folder("preview-fallback")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "fixture-" + UUID().uuidString.lowercased()
      let source = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1000) - 20_000
      let shown = try await shoot(source.storage, at: at, tone: 36)
      let offscreen = try await shoot(source.storage, at: at + 1, tone: 37)
      try await source.sync.settleFixtureUploads()
      let receiver = try await bench(
        root.appending(path: "receiver"), subject, clock, capacity: { 40 << 20 })
      let preview = FixturePreviewReader(saves: [:], unavailable: "", jpeg: shown.bytes)
      await preview.failWith(.init(status: 400))
      await receiver.hooks.setPreviewReader { try await preview.read($0) }
      let worker = receiver.sync
      await worker.setPhotoPriority(.init(visiblePreviews: [shown.photo]), for: UUID())
      await worker.setNetworkInterface(.wifi)
      try await worker.synchronize()
      try await worker.synchronize()
      #expect(await receiver.hooks.photoReads == [shown.photo.uuidString.lowercased()])
      #expect(await preview.requested == [shown.photo.uuidString.lowercased()])
      #expect(try await receiver.storage.recordPreviewURL(photoID: shown.photo) != nil)
      await worker.stop()

      let replacement = RecordSync(
        storage: receiver.storage, ticket: receiver.ticket,
        sessions: receiver.manager, remote: receiver.hooks, clock: clock,
        downloadCapacity: { 40 << 20 })
      await replacement.setPhotoPriority(.init(visiblePreviews: [offscreen.photo]), for: UUID())
      try await replacement.synchronize()
      #expect(await preview.requested == [shown.photo.uuidString.lowercased()])
      #expect(try await receiver.storage.recordPreviewURL(photoID: offscreen.photo) != nil)
      await replacement.stop()
    }

    @Test(arguments: [RecordSyncNetworkInterface.wifi, .cellular, .other])
    func previewsRespectTheNetworkAndRetryAfter(interface: RecordSyncNetworkInterface) async throws
    {
      let root = try folder("preview-network")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "fixture-" + UUID().uuidString.lowercased()
      let source = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1000) - 20_000
      let visible = try await shoot(source.storage, at: at, tone: 41)
      let nearby = try await shoot(source.storage, at: at + 1, tone: 42)
      let distant = try await shoot(source.storage, at: at + 2, tone: 43)
      try await source.sync.settleFixtureUploads()
      var saves: [String: String] = [:]
      for shot in [visible, nearby, distant] {
        let work = try #require(try await source.storage.previewWork(shot.photo))
        saves[work.photo.id] = work.photo.saveID
      }
      let reader = FixturePreviewReader(saves: saves, unavailable: "", jpeg: visible.bytes)
      await reader.failWith(.init(status: 429, retryAfter: "60"))
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      await receiver.hooks.setPreviewReader { try await reader.read($0) }
      let worker = receiver.sync
      await worker.setPhotoPriority(
        .init(
          visiblePreviews: [visible.photo], nearbyPreviews: [nearby.photo]), for: UUID())
      await worker.setNetworkInterface(interface)
      try await worker.synchronize()
      clock.advance(59)
      try await worker.synchronize()
      #expect(await reader.requests == [visible.photo.uuidString.lowercased()])
      #expect(await receiver.hooks.photoReads.isEmpty)
      clock.advance(2)
      await reader.failWith(nil)
      try await worker.synchronize()
      let expected =
        switch interface {
        case .wifi: [visible.photo, nearby.photo, distant.photo]
        case .cellular: [visible.photo, nearby.photo]
        default: [visible.photo]
        }
      #expect(await reader.requested == Set(expected.map { $0.uuidString.lowercased() }))
      #expect(await receiver.hooks.photoReads.isEmpty)
      await worker.stop()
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
        if call.hasPrefix("commit:save"), !after { throw HTTPFailure(status: 500) }
      }
      var elapsed = 0.0
      var passes = 0
      while elapsed < 120 {
        try? await a.sync.settleFixtureUploads()
        passes += 1
        let now = Int64(clock.now().timeIntervalSince1970 * 1000)
        let next = try await a.storage.nextSyncRetry(after: now) ?? now + 60_000
        let wait = min(Double(next - now) / 1000, 60)
        clock.advance(wait + 0.001)
        elapsed += wait + 0.001
      }
      #expect(passes < 12)
      #expect(await a.hooks.commits.filter { $0.recordFirst == true }.count > 1)
      #expect(await !a.hooks.log.contains("commit:place"))
      let server = try await shared.control(
        "projection", owner: a.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.isEmpty)
      #expect(try await a.storage.syncStatus().unsentCount == 1)
    }

    /// Dependents wait through the record's rejection backoff, then proceed during a photo failure.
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
        if call.hasPrefix("commit:save"), !after { throw HTTPFailure(status: 409) }
      }
      for (index, seconds) in [60, 300, 900].enumerated() {
        let now = Int64((clock.now().timeIntervalSince1970 * 1_000).rounded())
        try await a.sync.settleFixtureUploads()
        let deadline = try await a.storage.read { db, owner in
          try Int64.fetchOne(
            db,
            sql: "SELECT next_at FROM outbox WHERE account_id = ? AND kind = 'save' AND repair = 0",
            arguments: [owner])
        }
        #expect(deadline == now + Int64(seconds) * 1_000)
        clock.advance(Double(seconds - 1))
        try await a.sync.settleFixtureUploads()
        #expect(await a.hooks.commits.filter { $0.recordFirst == true }.count == index + 1)
        #expect(await !a.hooks.log.contains("commit:locate"))
        #expect(await !a.hooks.log.contains("commit:roll"))
        clock.advance(1)
      }
      await a.hooks.set { _, call, after in
        if call == "put", !after { throw URLError(.timedOut) }
      }
      try await a.sync.settleFixtureUploads()
      let log = await a.hooks.log
      let save = try #require(log.firstIndex(where: { $0.hasPrefix("commit:save") }))
      let locate = try #require(log.firstIndex(of: "commit:locate"))
      let roll = try #require(log.firstIndex(of: "commit:roll"))
      #expect(save < locate && save < roll)
      #expect(log.filter { $0 == "commit:locate" }.count == 1)
      #expect(log.filter { $0 == "commit:roll" }.count == 1)
      #expect(try await a.storage.syncStatus().unsentCount == 1)
      clock.advance(4)
      await a.hooks.set(nil)
      try await a.sync.settleFixtureUploads()
      #expect(await a.hooks.log.contains("put"))
      #expect(try await a.storage.syncStatus().unsentCount == 0)
    }

    /// Sends new work between download batches and keeps the visible photos first.
    @Test(arguments: [false, true])
    func reviewDownloadBlocksSend(wakeDuringCapacityCheck: Bool) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("review-3")
      defer { try? FileManager.default.removeItem(at: root) }
      let firstBatch = AsyncStream.makeStream(of: Void.self)
      let laterReads = AsyncStream.makeStream(of: Void.self)
      let upload = AsyncStream.makeStream(of: Void.self)
      defer {
        firstBatch.continuation.finish()
        laterReads.continuation.finish()
        upload.continuation.finish()
      }
      let capacityChecks = Mutex(0)
      let reads = Mutex(0)
      let putStarted = Mutex(false)
      let clock = SystemAccountClock()
      let a = try await bench(root.appending(path: "a"), subject, clock)
      let b = try await bench(
        root.appending(path: "b"), subject, clock,
        capacity: {
          let count = capacityChecks.withLock { count in
            count += 1
            return count
          }
          if wakeDuringCapacityCheck, count == 2 {
            for await _ in firstBatch.stream { break }
            try Task.checkCancellation()
          }
          return 2 << 30
        })
      let at = Int64(Date.now.timeIntervalSince1970 * 1000) - 100_000
      let oldest = try await shoot(a.storage, at: at, tone: 10)
      var visible: Set<UUID> = []
      var remaining: [UUID] = []
      for i in 1..<8 {
        let shot = try await shoot(a.storage, at: at + Int64(i) * 1000, tone: 10 + i)
        if i <= 3 { visible.insert(shot.photo) } else { remaining.append(shot.photo) }
      }
      try await a.sync.settleFixtureUploads()
      await b.hooks.set { _, call, after in
        guard call == "read", !after else { return }
        let count = reads.withLock { count in
          count += 1
          return count
        }
        if count == 1, !wakeDuringCapacityCheck {
          for await _ in firstBatch.stream { break }
        }
        if count == 3 {
          for await _ in laterReads.stream { break }
        }
        try Task.checkCancellation()
      }
      await b.hooks.setBeforePut { _ in
        putStarted.withLock { $0 = true }
        for await _ in upload.stream { break }
        try Task.checkCancellation()
      }

      await b.sync.setPhotoPriority(
        .init(
          expandedOriginals: visible.sorted { $0.uuidString > $1.uuidString },
          openMealOriginals: remaining), for: UUID())
      await b.sync.start(online: true)
      do {
        try #require(
          try await eventually(attempts: 1_500) {
            wakeDuringCapacityCheck
              ? capacityChecks.withLock { $0 == 2 } : reads.withLock { $0 == 2 }
          })
        _ = try await b.storage.removeItem(
          oldest.item, request: .init(nowMs: at + 60_001, offsetMinutes: 0, online: false))
        try await shoot(b.storage, at: at + 60_000, tone: 40)
        await b.sync.wake(.committed)
        firstBatch.continuation.finish()

        // The save must start transferring while a later read is still blocked.
        try #require(try await eventually(attempts: 1_500) { putStarted.withLock { $0 } })
        laterReads.continuation.finish()
        // Reads can continue while the independent PUT is still in progress.
        try #require(try await eventually(attempts: 1_500) { await b.hooks.photoReads.count >= 4 })
        upload.continuation.finish()
        try #require(
          try await eventually(attempts: 1_500) {
            await b.hooks.log.contains { $0.hasPrefix("commit:save") }
          })

        let log = await b.hooks.log
        let firstCommit = try #require(log.firstIndex { $0.hasPrefix("commit:save") })
        let removal = try #require(log.firstIndex(of: "commit:remove"))
        let thirdRead = try #require(log.indices.filter { log[$0] == "read" }.dropFirst(2).first)
        #expect(removal < firstCommit)
        #expect(removal < thirdRead)
        // Each pair downloads concurrently, so only the order between pairs is fixed.
        let wanted = Set(visible.map { $0.uuidString.lowercased() })
        let firstPhotos = await b.hooks.photoReads.prefix(4)
        #expect(Set(firstPhotos.prefix(2)).isSubset(of: wanted))
        #expect(wanted.isSubset(of: Set(firstPhotos)))
      } catch {
        await b.sync.stop()
        throw error
      }
      await b.sync.stop()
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
      try await a.sync.settleFixtureUploads()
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
      try? await a.sync.settleFixtureUploads()
      #expect(try await queue(a.storage).contains(where: { $0.contains("repair=1") }))
      await a.hooks.set(nil)
      _ = try await shared.control(
        "rewind", owner: a.ticket.accountId, subject: subject, lane: "review", through: 0)
      for _ in 0..<6 {
        clock.advance(1000)
        try? await a.sync.settleFixtureUploads()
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
      try await a.sync.settleFixtureUploads()
      try await b.sync.settleFixtureUploads()
      let req = RecordReadRequest(nowMs: at + 1, offsetMinutes: 0, online: false)
      #expect(try await b.storage.recordSnapshot(req).meal?.items.count == 1)
      _ = try await a.storage.removeItem(shot.item, request: req)
      _ = try await b.storage.removeItem(shot.item, request: req)
      // b's removal is accepted between a's read and a's commit; a then loses the connection.
      let bs = b.sync
      let seen = Mutex(false)
      await a.hooks.set { _, call, after in
        if call == "commit:remove", !after { try await bs.settleFixtureUploads() }
        if call == "commit:remove", after { seen.withLock { $0 = true } }
        if call == "head", !after, seen.withLock({ $0 }) { throw URLError(.networkConnectionLost) }
      }
      try? await a.sync.settleFixtureUploads()
      await a.hooks.set(nil)
      #expect(seen.withLock { $0 })
      _ = try await shared.control(
        "rewind", owner: a.ticket.accountId, subject: subject, lane: "review", through: 1)
      for _ in 0..<4 {
        clock.advance(1000)
        try? await a.sync.settleFixtureUploads()
      }
      let server = try await shared.control(
        "projection", owner: a.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.isEmpty)
      #expect(server.removed == [shot.item.uuidString.lowercased()])
      let c = try await bench(root.appending(path: "c"), subject, clock)
      try await c.sync.settleFixtureUploads()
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
      try await a.sync.settleFixtureUploads()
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
        try? await a.sync.settleFixtureUploads()
      }
      let log = await a.hooks.log
      let removal = try #require(log.firstIndex(of: "commit:remove"))
      let save = try #require(log.firstIndex(of: "commit:save"))
      #expect(removal < save)
      let local = try await a.storage.recordSnapshot(
        .init(nowMs: at + 2_000, offsetMinutes: 0, online: false))
      #expect(local.meal?.items.map(\.id) == [new.item])
      #expect(try await a.storage.syncStatus().removedItemIDs == [one.item])
      #expect(try await a.storage.syncPosition().cursor == 3)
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
      try? await a.sync.settleFixtureUploads()
      await a.hooks.set(nil)
      clock.advance(-86_400 * 30)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      try await a.storage.adjustSyncRetry(atMs: now, release: true)
      try? await a.sync.settleFixtureUploads()
      let next = try await a.storage.nextSyncRetry(after: now) ?? now
      #expect((1...60_001).contains(next - now))
      #expect(await !a.hooks.log.contains("put"))
      clock.advance(61)
      try await a.sync.settleFixtureUploads()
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
        try await device.sync.settleFixtureUploads()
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
      let bytes = Mutex<Int64>(32 << 20)
      let source = try await bench(root.appending(path: "source"), subject, SystemAccountClock())
      let target = try await bench(root.appending(path: "target"), subject, SystemAccountClock()) {
        bytes.withLock { $0 }
      }
      let now = Int64(Date.now.timeIntervalSince1970 * 1000)
      let earlier = try await shoot(source.storage, at: now - 100_000, tone: 12)
      try await source.sync.settleFixtureUploads()
      let outgoing = try await shoot(target.storage, at: now, tone: 19)
      try await target.sync.settleFixtureUploads()
      #expect(await !target.hooks.log.contains("read"))
      #expect(
        try await target.storage.syncDownloadCandidates().map(\.id) == [
          earlier.photo.uuidString.lowercased()
        ])
      #expect(try await target.storage.syncStatus().unsentCount == 0)
      let server = try await shared.control(
        "projection", owner: target.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.contains(where: { $0.photo == outgoing.photo.uuidString.lowercased() }))
      bytes.withLock { $0 = 36 << 20 }
      try await target.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
      await device.hooks.set(nil)
      try await shoot(device.storage, at: now - 100_000, tone: 22)
      clock.advance(59)
      try await device.sync.settleFixtureUploads()
      #expect(await device.hooks.commits.isEmpty)
      #expect(await !device.hooks.log.contains("prepare"))
      clock.advance(2)
      try await device.sync.settleFixtureUploads()
      let saves = await device.hooks.commits.filter { $0.operations.first?.kind == .save }
      #expect(saves.map { $0.recordFirst == true } == [true, true, false, false])
      let accepted = saves.filter { $0.recordFirst == true }.compactMap { $0.operations.first }
      let verified = saves.filter { $0.recordFirst != true }.compactMap { $0.operations.first }
      #expect(accepted.sorted { $0.op < $1.op } == verified.sorted { $0.op < $1.op })
      #expect(try await device.storage.syncStatus().unsentCount == 0)
    }
    @Test func editRateLimitStopsTheCurrentSliceAndLaterPasses() async throws {
      let root = try folder("edit-rate-limit")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, "fixture-" + UUID().uuidString, clock)
      try await queueReviewEdits(18, device, clock: clock)
      let attempts = Mutex(0)
      await device.hooks.set { _, call, after in
        guard call == "commit:edit", !after else { return }
        let first = attempts.withLock { count in
          count += 1
          return count == 1
        }
        if first { throw HTTPFailure(status: 429, retryAfter: "60") }
      }
      try await device.sync.synchronize()
      #expect(attempts.withLock { $0 } == 1)
      #expect(await !device.sync.pendingWake)
      clock.advance(59)
      let beforeDeadline = Int64((clock.now().timeIntervalSince1970 * 1000).rounded())
      #expect(
        try await device.storage.syncOutboundEdits(
          atMs: beforeDeadline, limit: 1, after: nil
        ).isEmpty)
      try await device.sync.synchronize()
      #expect(attempts.withLock { $0 } == 1)
      clock.advance(2)
      await device.sync.start(online: true)
      #expect(try await eventually { try await device.storage.syncStatus().unsentCount == 0 })
      #expect(attempts.withLock { $0 } == 19)
      await device.sync.stop()
    }

    @Test func editRecheckWaitsWithoutSchedulingMorePasses() async throws {
      let root = try folder("edit-read-wait")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, "fixture-" + UUID().uuidString, clock)
      try await queueReviewEdits(1, device, clock: clock)
      let passes = Mutex(0)
      await device.sync.setFixturePassExecution { _ in
        passes.withLock { $0 += 1 }
        return nil
      }
      let fixtureTitle = "fixture"
      await device.hooks.set { _, call, after in
        guard !after else { return }
        if call == "head" { throw HTTPFailure(status: 429, retryAfter: "60") }
        if call == "commit:edit" {
          throw HTTPFailure(
            status: 404,
            problem: .init(type: "fixture", title: fixtureTitle, status: 404, code: .recordNotFound)
          )
        }
      }
      await device.sync.start(online: true)
      #expect(try await eventually { try await device.storage.syncNeedsEditRecomparison() })
      try await Task.sleep(for: .milliseconds(250))
      #expect(passes.withLock { $0 } == 1)
      #expect(await device.hooks.log == ["head", "commit:edit"])
      clock.advance(61)
      await device.hooks.set(nil)
      await device.sync.wake(.timer)
      #expect(
        try await eventually {
          try await device.storage.syncStatus().unsentCount == 0
        })
      #expect(await device.hooks.changeReads.contains { $0.after == 0 })
      await device.sync.stop()
    }

    @Test func editSlicesDrainAndWorkerBecomesIdle() async throws {
      let root = try folder("edit-slices")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, "fixture-" + UUID().uuidString, clock)
      try await queueReviewEdits(33, device, clock: clock)
      let passes = Mutex(0)
      await device.sync.setFixturePassExecution { _ in
        passes.withLock { $0 += 1 }
        return nil
      }
      await device.sync.start(online: true)
      #expect(
        try await eventually {
          guard try await device.storage.syncStatus().unsentCount == 0 else { return false }
          return await device.sync.runner == nil
        })
      let finished = passes.withLock { $0 }
      try await Task.sleep(for: .milliseconds(150))
      #expect(passes.withLock { $0 } == finished)
      #expect((3...4).contains(finished))
      #expect(await device.hooks.log.filter { $0 == "commit:edit" }.count == 33)
      await device.sync.stop()
    }

    private func queueReviewEdits(_ count: Int, _ device: Bench, clock: SeedClock) async throws {
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      let shot = try await shoot(device.storage, at: now - 100_000, tone: 30)
      try await device.sync.settleFixtureUploads()
      for index in 0..<count {
        let start = try await device.storage.itemEditContext(shot.item)
        let revision = try await device.storage.itemEditDraftRevision(shot.item)
        var edit = RecordEditDraftPayload(start: start)
        edit.memo = "fixture \(index)"
        _ = try await device.storage.completeItemEdit(
          edit, expectedRevision: revision, unnamedLabel: "fixture",
          atMs: now - Int64(count - index), offsetMinutes: 0)
      }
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
      try await first.sync.settleFixtureUploads()
      _ = try await first.storage.removeItem(
        removed.item, request: .init(nowMs: at + 1, offsetMinutes: 0, online: false))
      await first.sync.stop()
      await first.storage.stopPreviewWork()
      let database = try #require(await first.manager.database as? SQLiteAccountDatabase)
      try database.queue.close()
      try SQLiteAccountFiles(folder: root).quarantine(at: .now)
      let recovered = try await bench(root, subject, clock)
      let kept = try await shoot(recovered.storage, at: at + 2_000, tone: 53)
      #expect(try await recovered.storage.recoveryBatches().count == 1)
      await recovered.hooks.set { _, call, after in
        if call == "commit:remove", !after { throw HTTPFailure(status: status) }
      }
      for _ in 0..<3 {
        try await recovered.sync.settleFixtureUploads()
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
      for _ in 0..<2 { try await recovered.sync.settleFixtureUploads() }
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
      try await device.sync.settleFixtureUploads()
      let cameraRoll = RecordCameraRoll(
        storage: device.storage, installID: shot.install, library: RecordedFixturePhoto())
      #expect(
        try await cameraRoll.add(photoID: shot.photo, intent: .automatic)
          == .written(localID: "fixture-photo"))
      clock.advance(1_000)
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
      let reads = await device.hooks.changeReads
      #expect(reads.map(\.after) == [0, 1, 2, 3, 0, 1, 2, 4])
      #expect(reads.map(\.through) == [4, 4, 4, 4, 1, 2, 3, 5])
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
      try await device.sync.settleFixtureUploads()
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
        await #expect(throws: URLError.self) { try await device.sync.settleFixtureUploads() }
        _ = try await storage.recoverOnLaunch()
        #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
      } else {
        try await device.sync.settleFixtureUploads()
      }
      #expect(await device.hooks.log.contains("head:missing"))
      await device.hooks.set(nil)
      try await device.sync.settleFixtureUploads()
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.settleFixtureUploads()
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
      await device.sync.start(online: true, networkInterface: .wifi)
      var starts = entered.stream.makeAsyncIterator()
      _ = await starts.next()
      await device.sync.updateNetwork(online: true, interface: nil)
      await device.sync.updateNetwork(online: true, interface: .wifi)
      #expect(await device.sync.networkInterface == .wifi)
      #expect(!interrupted.withLock { $0 })
      if staysOnline {
        await device.sync.updateNetwork(online: true, interface: .cellular)
        await device.sync.updateNetwork(online: true, interface: .cellular)
      } else {
        await device.sync.updateNetwork(online: false, interface: .cellular)
        #expect(await device.sync.networkInterface == .wifi)
      }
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
        await device.sync.updateNetwork(online: true, interface: .wifi)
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

    /// All metadata and visible reads run while both upload slots are blocked.
    @Test(arguments: [false, true])
    func stalledUploadsDoNotBlockWaitingWork(alreadyWaiting: Bool) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("independent-uploads")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 120_000_000
      let visible = try await shoot(device.storage, at: at, tone: 13)
      let discarded = try await shoot(device.storage, at: at + 1_000_000, tone: 12)
      try await device.sync.settleFixtureUploads()
      try await clearRollForRetention(device.storage)
      _ = try await device.storage.trimConfirmedOriginals(budget: 0, reserve: 0)
      var shots: [(item: UUID, photo: UUID, bytes: Data, install: UUID)] = []
      for index in 0..<5 {
        shots.append(
          try await shoot(device.storage, at: at + 20_000_000 * Int64(index + 1), tone: 14 + index))
      }
      let keys = shots.map { $0.photo.uuidString.lowercased() }
      let gates = (0..<5).map { _ in AsyncStream.makeStream(of: Void.self) }
      defer { for gate in gates { gate.continuation.finish() } }
      let finished = Mutex<[String]>([])
      let hooks = device.hooks
      await hooks.set(nil)
      await hooks.setBeforePut { photo in
        guard let index = keys.firstIndex(of: photo) else { return }
        for await _ in gates[index].stream { break }
        try Task.checkCancellation()
        finished.withLock { $0.append(photo) }
      }
      let mealKey = try #require(
        try await device.storage.read { db, owner in
          try String.fetchOne(
            db, sql: "SELECT meal_id FROM memberships WHERE account_id = ? AND item_id = ?",
            arguments: [owner, visible.item.uuidString.lowercased()])
        })
      let mealID = try #require(UUID(uuidString: mealKey))
      /// Enqueues independent metadata and makes an evicted original visible.
      func requestOtherWork() async throws {
        _ = try await device.storage.removeItem(
          discarded.item, request: .init(nowMs: at + 110_000_000, offsetMinutes: 0, online: true))
        _ = try await device.storage.changeMealPlace(
          mealID: mealID, shownDecisionID: nil, place: .home, atMs: at + 110_000_000)
        await device.sync.wake(.committed)
        await device.sync.setVisiblePhotos([visible.photo])
      }
      if alreadyWaiting { try await requestOtherWork() }
      await device.sync.start(online: true)
      for _ in 0..<150 {
        if await hooks.photoWrites.count == 2 { break }
        try await Task.sleep(for: .milliseconds(10))
      }
      if !alreadyWaiting { try await requestOtherWork() }
      let visibleKey = visible.photo.uuidString.lowercased()
      for _ in 0..<150 {
        if await hooks.photoReads.contains(visibleKey), await hooks.log.contains("commit:remove"),
          await hooks.log.contains("commit:place")
        {
          break
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(await hooks.log.contains("commit:remove"))
      #expect(await hooks.log.contains("commit:place"))
      #expect(await hooks.photoReads.contains(visibleKey))
      #expect(Set(await hooks.photoWrites) == Set(keys.prefix(2)))
      #expect(finished.withLock { $0 }.isEmpty)

      // One photo can be committed while its peer remains blocked.
      gates[1].continuation.finish()
      for _ in 0..<150 {
        if await hooks.log.contains("commit:save"), await hooks.photoWrites.contains(keys[2]) {
          break
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(await hooks.log.contains("commit:save"))
      #expect(await hooks.photoWrites.contains(keys[2]))
      #expect(!finished.withLock { $0 }.contains(keys[0]))

      // The next pair can also stall. A foreground notification must not restart either.
      gates[0].continuation.finish()
      for _ in 0..<150 {
        if await hooks.photoWrites.contains(keys[3]) { break }
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(Set(await hooks.photoWrites) == Set(keys.prefix(4)))
      await device.sync.setForeground(false)
      await device.sync.setOnline(true)
      try await Task.sleep(for: .milliseconds(100))
      await device.sync.setForeground(true)
      #expect(await hooks.photoWrites.count == 4)
      for gate in gates { gate.continuation.finish() }
      for _ in 0..<200 {
        if try await device.storage.syncStatus().unsentCount == 0 { break }
        try await Task.sleep(for: .milliseconds(10))
      }
      await device.sync.stop()
      #expect(try await device.storage.syncStatus().unsentCount == 0)
      #expect(await hooks.photoWrites.count == 5)
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.settleFixtureUploads()
      for shot in shots {
        let file = try await receiver.storage.syncOriginalURL(photoID: shot.photo)
        #expect(try Data(contentsOf: file) == shot.bytes)
      }
    }

    /// Interrupts a detached upload with a live lease and checks recovery on the same account.
    @Test(arguments: [
      "expiry", "stop", "signOut", "reset", "remove", "isolate", "isolateUnreadable",
    ])
    func interruptedUploadReleasesItsLease(_ boundary: String) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("interrupted-upload")
      defer { try? FileManager.default.removeItem(at: root) }
      let home = root.appending(path: "source")
      let clock = SeedClock(.now)
      var device = try await bench(home, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let shot = try await shoot(device.storage, at: at, tone: 18)
      let entered = Mutex(false)
      let first = Mutex(true)
      await device.hooks.setBeforePut { _ in
        if first.withLock({ value in
          defer { value = false }
          return value
        }) {
          entered.withLock { $0 = true }
          try await Task.sleep(for: .seconds(20))
        }
      }
      await device.sync.start(online: true)
      #expect(try await eventually { entered.withLock { $0 } })
      #expect(try await device.storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
      let originalEpoch = try await device.storage.syncPosition().epoch
      switch boundary {
      case "expiry":
        await device.sync.setForeground(false)
        await device.sync.expireFixtureUpload()
        #expect(try await eventually { await device.sync.uploads.isEmpty })
        #expect(try await device.storage.syncStatus().unsentCount == 1)
        await device.sync.setForeground(true)
      case "stop", "signOut", "isolate", "isolateUnreadable":
        if boundary == "signOut" { try await device.manager.signOut() }
        await device.sync.stop()
        #expect(try await eventually { await device.sync.uploads.isEmpty })
        if boundary != "signOut" {
          #expect(try await uploadLeaseCount(device.storage) == 0)
        }
        if boundary.hasPrefix("isolate") {
          #expect(try await eventually { await device.sync.runner == nil })
          if boundary == "isolateUnreadable" {
            // Model a lost outgoing row while the original and its sidecar survive.
            try await device.storage.write { db, owner in
              try db.execute(
                sql: "DELETE FROM outbox WHERE account_id = ? AND kind = 'save'", arguments: [owner]
              )
            }
          }
          try await device.storage.access { try $0.database.queue.close() }
          try SQLiteAccountFiles(folder: home).quarantine(at: clock.now())
        }
        device = try await bench(home, subject, clock)
        if boundary.hasPrefix("isolate") {
          try #require(try await device.storage.recoveryBatches().count == 1)
        }
        await device.sync.start(online: true)
      case "reset":
        _ = try await shared.control(
          "rewind", owner: device.ticket.accountId, subject: subject, lane: "review", through: 0)
        await device.sync.wake(.foreground)
        #expect(
          try await eventually { try await device.storage.syncPosition().epoch != originalEpoch })
      default:
        let removed = try await device.storage.removeItem(
          shot.item, request: .init(nowMs: at + 100, offsetMinutes: 0, online: true))
        await device.sync.cancelTransfers(removed.cancelledTransfers)
      }
      #expect(
        try await eventually {
          let batches = try await device.storage.recoveryBatches()
          guard batches.isEmpty, await device.sync.runner == nil else { return false }
          let status = try await device.storage.syncStatus()
          let leases = try await uploadLeaseCount(device.storage)
          return status.unsentCount == 0 && leases == 0
        })
      if boundary == "isolateUnreadable" {
        // The accepted record supplies the canonical save when the archived outgoing row is missing.
        let original = try await device.storage.syncOriginalURL(photoID: shot.photo)
        #expect(try Data(contentsOf: original) == shot.bytes)
        let draftCount = try await device.storage.read { db, owner in
          try Int.fetchOne(
            db, sql: "SELECT count(*) FROM drafts WHERE account_id = ? AND item_id = ?",
            arguments: [owner, shot.item.uuidString.lowercased()])
        }
        #expect(draftCount == 0)
        #expect(await device.hooks.photoWrites == [shot.photo.uuidString.lowercased()])
      }
      await device.sync.stop()
      let server = try await shared.control(
        "projection", owner: device.ticket.accountId, subject: subject, lane: "review")
      let shouldBeOnServer = boundary != "remove"
      #expect(server.items.count == (shouldBeOnServer ? 1 : 0))
      if shouldBeOnServer {
        let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
        try await receiver.sync.settleFixtureUploads()
        let file = try await receiver.storage.syncOriginalURL(photoID: shot.photo)
        #expect(try Data(contentsOf: file) == shot.bytes)
      }
    }

    /// A due replay head needs a network slot even when two later results await commit.
    @Test(arguments: 0...3)
    func replayHeadRetriesPastPreparedPhotos(seed: Int) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("replay-upload-slots")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      var photosByItem: [String: String] = [:]
      for index in 0..<6 {
        let shot = try await shoot(device.storage, at: at + Int64(index * 10), tone: 20 + index)
        photosByItem[shot.item.uuidString.lowercased()] = shot.photo.uuidString.lowercased()
      }
      try await device.sync.settleFixtureUploads()
      let orderedItems = try await device.storage.read { db, owner in
        try String.fetchAll(
          db, sql: "SELECT item_id FROM inbox WHERE account_id = ? AND kind = 'save' ORDER BY seq",
          arguments: [owner])
      }
      try #require(orderedItems.count == 6)
      let failures = try Set(orderedItems.prefix(seed + 1).map { try #require(photosByItem[$0]) })
      let owner = device.ticket.accountId
      for photo in failures {
        _ = try await shared.control(
          "losePhoto", owner: owner, subject: subject, lane: "review", photoId: photo)
      }
      _ = try await shared.control(
        "rewind", owner: owner, subject: subject, lane: "review", through: 0)
      let failedPhotoAttempts = Mutex<[String: Int]>([:])
      let followers = Mutex(Set<String>())
      let release = Mutex(false)
      let delays = Mutex(SeedRandom(state: UInt64(seed + 87)))
      await device.hooks.setBeforePrepare { photo in
        if failures.contains(photo) {
          let attempt = failedPhotoAttempts.withLock { counts in
            counts[photo, default: 0] += 1
            return counts[photo, default: 0]
          }
          if attempt == 1 { throw URLError(.networkConnectionLost) }
          if seed != 0 { try await Task.sleep(for: .milliseconds(200)) }
        } else {
          _ = followers.withLock { $0.insert(photo) }
          while !release.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
          let delay = delays.withLock { $0.pick(5) }
          try await Task.sleep(for: .milliseconds(delay * 10))
        }
      }
      await device.sync.start(online: true)
      do {
        try #require(try await eventually { followers.withLock { $0.count } == 2 })
        let queued = try await queue(device.storage)
        try #require(queued.filter { $0.contains("code=needPhoto") }.count == failures.count)
        var added = Set<String>()
        if seed != 0 {
          var random = SeedRandom(state: UInt64(seed * 391))
          let count = 1 + random.pick(2)
          let backgroundFirst = random.pick(2) == 0
          if backgroundFirst { await device.sync.setForeground(false) }
          for index in 0..<count {
            let shot = try await shoot(
              device.storage, at: at + Int64(100 + index * 10), tone: 36 + index)
            added.insert(shot.item.uuidString.lowercased())
            await device.sync.wake(.committed)
          }
          if !backgroundFirst { await device.sync.setForeground(false) }
        }
        clock.advance(30)
        release.withLock { $0 = true }
        try #require(
          try await eventually {
            let jobs = await device.sync.uploads
            #expect(jobs.count <= 3)
            let status = try await device.storage.syncStatus()
            let idle = await device.sync.runner == nil
            return status.unsentCount == 0 && jobs.isEmpty && idle
          })
        let retries = failedPhotoAttempts.withLock { $0 }
        #expect(Set(retries.keys) == failures)
        #expect(retries.values.allSatisfy { $0 >= 2 })
        if seed == 0 { #expect(retries.values.first == 2) }
        #expect(try await uploadLeaseCount(device.storage) == 0)
        let replayedItems = try await device.storage.read { db, owner in
          try String.fetchAll(
            db,
            sql: "SELECT item_id FROM inbox WHERE account_id = ? AND kind = 'save' ORDER BY seq",
            arguments: [owner])
        }
        #expect(Array(replayedItems.prefix(orderedItems.count)) == orderedItems)
        #expect(replayedItems.count == orderedItems.count + added.count)
        #expect(Set(replayedItems.dropFirst(orderedItems.count)) == added)
      } catch {
        await device.sync.stop()
        throw error
      }
      await device.sync.stop()
    }

    /// Expiration delivered after a foreground wake leaves the same pass running.
    @Test func ignoresPassExpirationAfterReturningToForeground() async throws {
      let root = try folder("late-pass-expiration")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, "sync-fixture-" + UUID().uuidString.lowercased(), clock)
      let entered = Mutex(false)
      let release = Mutex(false)
      await device.hooks.set { _, call, after in
        if call == "head", !after {
          entered.withLock { $0 = true }
          while !release.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
        }
      }
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      try await shoot(device.storage, at: at, tone: 48)
      await device.sync.start(online: true)
      #expect(try await eventually { entered.withLock { $0 } })
      if let id = await device.sync.runID {
        await device.sync.setForeground(false)
        await device.sync.setForeground(true)
        await device.sync.expirePass(id)
        #expect(await device.sync.foreground)
        #expect(await device.sync.runner?.isCancelled == false)
      } else {
        Issue.record("The pass ended before the expiration notice")
      }
      release.withLock { $0 = true }
      #expect(try await eventually { try await device.storage.syncStatus().unsentCount == 0 })
      await device.sync.stop()
    }

    /// Only a new local save may start a pass in the background without an upload handoff.
    @Test(arguments: [true, false])
    func startsBackgroundPassForNewSave(granted: Bool) async throws {
      let root = try folder("background-save-wake")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let device = try await bench(root, subject, clock)
      await device.sync.start(online: true)
      try #require(try await eventually { await device.sync.runner == nil })

      let attempts = Mutex(0)
      let savedExecution = await RecordSyncExecution {}
      let heldAtPassStart = Mutex(false)
      let assertions = Mutex<[RecordSyncExecution]>([])
      await device.sync.setFixturePassExecution { onExpiration in
        let first = attempts.withLock { count in
          count += 1
          return count == 1
        }
        if first { heldAtPassStart.withLock { $0 = savedExecution.isActive } }
        guard granted else { return nil }
        let execution = RecordSyncExecution(onExpiration: onExpiration)
        assertions.withLock { $0.append(execution) }
        return execution
      }
      await device.hooks.set(nil)
      await device.sync.setForeground(false)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      try await shoot(device.storage, at: at, tone: 49)
      await device.sync.setOnline(false)
      let offline = await RecordSyncExecution {}
      await device.sync.wakeAfterSave(using: offline)
      #expect(try await eventually { await !offline.isActive })
      #expect(attempts.withLock { $0 } == 0)
      await device.sync.setOnline(true)
      await device.sync.setNetworkInterface(.wifi)
      await device.sync.setNetworkInterface(.cellular)
      await device.sync.wake(.committed)
      #expect(await device.sync.runner == nil)
      #expect(attempts.withLock { $0 } == 0)
      #expect(await device.hooks.log.isEmpty)

      await device.sync.wakeAfterSave(using: savedExecution)
      #expect(try await eventually { attempts.withLock { $0 } > 0 })
      #expect(heldAtPassStart.withLock { $0 })
      #expect(try await eventually { await !savedExecution.isActive })
      if granted {
        #expect(try await eventually { try await device.storage.syncStatus().unsentCount == 0 })
      }
      #expect(try await eventually { await device.sync.runner == nil })
      let count = attempts.withLock { $0 }
      for assertion in assertions.withLock({ $0 }) { #expect(await !assertion.isActive) }
      let calls = await device.hooks.log.count
      if !granted {
        #expect(count == 1)
        #expect(calls == 0)
        #expect(try await device.storage.syncStatus().unsentCount == 1)
      }
      clock.advance(60)
      await device.sync.wake(.timer)
      await device.sync.setOnline(false)
      await device.sync.setOnline(true)
      #expect(await device.sync.runner == nil)
      #expect(attempts.withLock { $0 } == count)
      #expect(await device.hooks.log.count == calls)

      if !granted {
        await device.sync.setFixturePassExecution { RecordSyncExecution(onExpiration: $0) }
        await device.sync.setForeground(true)
        #expect(try await eventually { try await device.storage.syncStatus().unsentCount == 0 })
      }
      let server = try await shared.control(
        "projection", owner: device.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.count == 1)
      await device.sync.stop()
    }

    /// Dropping an execution assertion and receiving a late expiration releases its grant once.
    @Test @MainActor func releasesAbandonedExecutionExactlyOnce() throws {
      for explicit in [false, true] {
        var begins = 0
        var ends = 0
        var expire: (@MainActor @Sendable () -> Void)?
        var execution: RecordSyncExecution? = RecordSyncExecution(
          onExpiration: {},
          begin: { notification in
            begins += 1
            expire = notification
            return { ends += 1 }
          })
        #expect(execution?.isActive == true)
        if explicit { execution?.end() }
        execution = nil
        #expect(begins == 1)
        #expect(ends == begins)
        let notifyExpiration = try #require(expire)
        notifyExpiration()
        #expect(ends == begins)
      }
    }

    /// A save cannot start a second exchange alongside a direct synchronization.
    @Test func saveDuringDirectSyncEndsWithoutStartingAnotherPass() async throws {
      let root = try folder("save-during-direct-sync")
      defer { try? FileManager.default.removeItem(at: root) }
      let device = try await bench(
        root, "sync-fixture-" + UUID().uuidString.lowercased(), SeedClock(.now))
      let attempts = Mutex(0)
      await device.sync.setFixturePassExecution { _ in
        attempts.withLock { $0 += 1 }
        return nil
      }
      let execution = await RecordSyncExecution {}
      await device.sync.saveDuringFixtureExchange(execution)
      #expect(try await eventually { await !execution.isActive })
      #expect(await device.sync.runner == nil)
      #expect(attempts.withLock { $0 } == 0)
      await device.sync.stop()
    }

    /// Each save returns one assertion whether work can start immediately or has to wait.
    @Test(arguments: FixtureSaveBoundary.allCases)
    func balancesEverySaveAssertion(boundary: FixtureSaveBoundary) async throws {
      let root = try folder("save-assertion")
      defer { try? FileManager.default.removeItem(at: root) }
      let device = try await bench(
        root, "sync-fixture-" + UUID().uuidString.lowercased(), SeedClock(.now))
      let count = Mutex(0)
      let releases = Mutex(0)
      let expirations = Mutex(0)
      let passes = Mutex(0)
      let complete = AsyncStream<Void>.makeStream()
      defer { complete.continuation.finish() }
      await device.sync.prepareSaveBoundary(boundary, wait: complete.stream)
      for _ in 0..<2 {
        let (execution, expire) = try await MainActor.run {
          let expiration = Mutex<(@MainActor @Sendable () -> Void)?>(nil)
          let execution = RecordSyncExecution(
            onExpiration: { expirations.withLock { $0 += 1 } },
            begin: { expire in
              count.withLock { $0 += 1 }
              expiration.withLock { $0 = expire }
              return { releases.withLock { $0 += 1 } }
            })
          return (execution, try #require(expiration.withLock { $0 }))
        }
        await device.sync.setFixturePassExecution { _ in
          passes.withLock { $0 += 1 }
          if boundary == .expiresDuringGrant { expire() }
          return boundary == .beforeRecovery ? RecordSyncExecution {} : nil
        }
        await device.sync.wakeAfterSave(using: execution)
        if boundary.startsPass {
          try #require(try await eventually { await device.sync.runner == nil })
        }
        #expect(await !execution.isActive)
        #expect(releases.withLock { $0 } == count.withLock { $0 })
        await expire()
        await execution.end()
        #expect(releases.withLock { $0 } == count.withLock { $0 })
      }
      #expect(count.withLock { $0 } == 2)
      #expect(expirations.withLock { $0 } == (boundary == .expiresDuringGrant ? 2 : 0))
      if !boundary.startsPass { #expect(passes.withLock { $0 } == 0) }
      await device.sync.stop()
    }

    /// A save during a read can wake the next pass after the scene changes.
    @Test(arguments: [false, true])
    func keepsSaveWakeAcrossPhotoRead(leavesBeforeReadFinishes: Bool) async throws {
      let root = try folder("save-wake-during-photo-read")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let device = try await bench(root, subject, clock, capacity: { 2 << 30 })
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let visible = try await shoot(device.storage, at: at, tone: 50)
      try await device.sync.settleFixtureUploads()
      try await clearRollForRetention(device.storage)
      _ = try await device.storage.trimConfirmedOriginals(budget: 0, reserve: 0)

      let readStarted = Mutex(false)
      let readGate = AsyncStream.makeStream(of: Void.self)
      defer { readGate.continuation.finish() }
      await device.hooks.set { _, call, after in
        if call == "read", !after {
          readStarted.withLock { $0 = true }
          for await _ in readGate.stream { break }
          try Task.checkCancellation()
        }
      }
      await device.sync.start(online: true)
      await device.sync.setVisiblePhotos([visible.photo])
      do {
        try #require(try await eventually { readStarted.withLock { $0 } })
        try await shoot(device.storage, at: at + 100, tone: 51)
        await device.sync.wake(.saved)
        #expect(try await device.storage.syncStatus().unsentCount == 1)
        if leavesBeforeReadFinishes { await device.sync.setForeground(false) }
        readGate.continuation.finish()

        try #require(
          try await eventually {
            guard await device.sync.runner == nil else { return false }
            return try await device.storage.syncStatus().unsentCount == 0
          })
        let server = try await shared.control(
          "projection", owner: device.ticket.accountId, subject: subject, lane: "review")
        #expect(server.items.count == 2)
        #expect(await device.sync.foreground == !leavesBeforeReadFinishes)

        await device.hooks.set(nil)
        if !leavesBeforeReadFinishes { await device.sync.setForeground(false) }
        await device.sync.wake(.timer)
        #expect(await device.sync.runner == nil)
        #expect(await device.hooks.log.isEmpty)
      } catch {
        await device.sync.stop()
        throw error
      }
      await device.sync.stop()
    }

    /// Continues from an in-flight PUT through the last commit without a foreground wake.
    @Test(arguments: [1, 5])
    func commitsUploadsInBackground(count: Int) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("background-upload-commit")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      for index in 0..<count {
        try await shoot(device.storage, at: at + Int64(index * 10), tone: 30 + index)
      }
      let entered = Mutex(false)
      let release = Mutex(false)
      await device.hooks.setBeforePut { _ in
        entered.withLock { $0 = true }
        while !release.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
      }
      await device.sync.start(online: true)
      #expect(try await eventually { entered.withLock { $0 } })
      await device.sync.setForeground(false)
      // The upload's completion must start a new pass, since this one has already returned.
      #expect(try await eventually { await device.sync.runner == nil })
      #expect(try await device.storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
      release.withLock { $0 = true }
      #expect(try await eventually { try await device.storage.syncStatus().unsentCount == 0 })
      let server = try await shared.control(
        "projection", owner: device.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.count == count)
      #expect(await !device.sync.foreground)
      #expect(try await uploadLeaseCount(device.storage) == 0)
      await device.sync.stop()
    }

    /// Models a shared link on which only a single transfer can finish by its PUT deadline.
    @Test func reducesUploadConcurrencyAfterPutTimeout() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("slow-shared-upload-link")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root, subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      for index in 0..<4 {
        try await shoot(device.storage, at: at + Int64(index * 10), tone: 40 + index)
      }
      let attempts = Mutex((total: 0, active: 0, overlap: false))
      let firstPairReady = Mutex(false)
      let changedPath = Mutex(false)
      let lastPairReady = Mutex(false)
      await device.hooks.setBeforePut { _ in
        let index = attempts.withLock { state in
          state.active += 1
          state.total += 1
          if state.total > 2 && state.active > 1 { state.overlap = true }
          return state.total
        }
        defer { attempts.withLock { $0.active -= 1 } }
        if index <= 2 {
          while !firstPairReady.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
          throw URLError(.timedOut)
        }
        if changedPath.withLock({ $0 }) {
          while !lastPairReady.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
        } else {
          try await Task.sleep(for: .milliseconds(150))
        }
      }
      await device.sync.setNetworkInterface(.wifi)
      await device.sync.start(online: true)
      #expect(try await eventually { attempts.withLock { $0.active } == 2 })
      firstPairReady.withLock { $0 = true }
      #expect(try await eventually { attempts.withLock { $0.total } >= 3 })
      await device.sync.setNetworkInterface(.wifi)
      #expect(
        try await eventually {
          clock.advance(5)
          await device.sync.wake(.timer)
          return try await device.storage.syncStatus().unsentCount == 0
        })
      #expect(!attempts.withLock { $0.overlap })
      #expect(try await uploadLeaseCount(device.storage) == 0)
      let server = try await shared.control(
        "projection", owner: device.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.count == 4)
      changedPath.withLock { $0 = true }
      await device.sync.setNetworkInterface(.cellular)
      for index in 4..<6 {
        try await shoot(device.storage, at: at + Int64(index * 10), tone: 40 + index)
      }
      await device.sync.wake(.committed)
      #expect(try await eventually { attempts.withLock { $0.active } == 2 })
      lastPairReady.withLock { $0 = true }
      #expect(try await eventually { try await device.storage.syncStatus().unsentCount == 0 })
      await device.sync.stop()
    }

    /// Mixes transport delays, saves, removals, scene changes and path changes deterministically.
    @Test(arguments: 1...6)
    func independentUploadsConvergeUnderMixedEvents(seed: Int) async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("mixed-uploads")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 100_000
      let transport = Mutex(SeedRandom(state: UInt64(seed * 391)))
      var random = SeedRandom(state: UInt64(seed))
      await device.hooks.set { _, call, after in
        if call == "put" || call == "prepare" {
          let value = transport.withLock { $0.pick(10) }
          if value < 4 { try await Task.sleep(for: .milliseconds(40 + 10 * value)) }
          if value == 9 && (call == "put" || !after) { throw URLError(.networkConnectionLost) }
        }
      }
      var live: [(item: UUID, photo: UUID, bytes: Data, install: UUID)] = []
      await device.sync.setNetworkInterface(.wifi)
      await device.sync.start(online: true)
      for step in 0..<18 {
        clock.advance(6)
        if step < 3 || random.pick(3) == 0 {
          live.append(try await shoot(device.storage, at: at + Int64(step * 200), tone: step + 10))
          await device.sync.wake(.committed)
        } else if step % 4 == 0 && !live.isEmpty {
          let victim = live.remove(at: random.pick(live.count))
          let removal = try await device.storage.removeItem(
            victim.item,
            request: .init(nowMs: at + Int64(step * 200), offsetMinutes: 0, online: true))
          await device.sync.cancelTransfers(removal.cancelledTransfers)
          await device.sync.wake(.committed)
        } else {
          switch random.pick(3) {
          case 0:
            await device.sync.setForeground(false)
            await device.sync.setForeground(true)
          case 1:
            await device.sync.setOnline(false)
            await device.sync.setOnline(true)
          default: await device.sync.setNetworkInterface(step % 2 == 0 ? .wifi : .cellular)
          }
        }
        try await Task.sleep(for: .milliseconds(20))
      }
      await device.hooks.set(nil)
      #expect(
        try await eventually {
          clock.advance(6)
          await device.sync.wake(.timer)
          let status = try await device.storage.syncStatus()
          let jobs = await device.sync.uploads
          return status.unsentCount == 0 && jobs.isEmpty
        })
      #expect(try await uploadLeaseCount(device.storage) == 0)
      #expect(try await device.storage.syncStatus().heldCount == 0)
      await device.hooks.set(nil)
      try await Task.sleep(for: .milliseconds(300))
      #expect(await device.hooks.log.count <= 6)
      await device.sync.stop()
      let server = try await shared.control(
        "projection", owner: device.ticket.accountId, subject: subject, lane: "review")
      #expect(server.items.count == live.count)
      #expect(Set(server.items.map(\.item)) == Set(live.map { $0.item.uuidString.lowercased() }))
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.settleFixtureUploads()
      for shot in live {
        let file = try await receiver.storage.syncOriginalURL(photoID: shot.photo)
        #expect(try Data(contentsOf: file) == shot.bytes)
      }
    }

    /// Waits for an asynchronous boundary with a bounded test deadline.
    private func eventually(attempts: Int = 200, _ check: () async throws -> Bool) async throws
      -> Bool
    {
      for _ in 0..<attempts {
        if try await check() { return true }
        try await Task.sleep(for: .milliseconds(20))
      }
      return false
    }

    /// Counts durable upload work for the signed-in fixture.
    private func uploadLeaseCount(_ storage: RecordStorage) async throws -> Int {
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM transfers WHERE account_id = ? AND direction = 'upload'",
          arguments: [owner]) ?? 0
      }
    }

    /// Reconciles a lost commit reply without treating an uploaded original as confirmed.
    @Test func cancelledCommitClosesEveryUploadLease() async throws {
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let root = try folder("retention-commit-cut")
      defer { try? FileManager.default.removeItem(at: root) }
      let clock = SeedClock(.now)
      let device = try await bench(root.appending(path: "source"), subject, clock)
      let at = Int64(clock.now().timeIntervalSince1970 * 1_000) - 90_000_000
      let first = try await shoot(device.storage, at: at, tone: 28)
      let second = try await shoot(device.storage, at: at + 20_000_000, tone: 29)
      try await clearRollForRetention(device.storage)
      let (arrivals, arrival) = AsyncStream.makeStream(of: Int64.self)
      let storage = device.storage
      await device.hooks.set { (index, call, after) async throws in
        if call.hasPrefix("commit:save"), after {
          arrival.yield(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0))
          try await Task.sleep(for: .seconds(10))
        }
      }
      let pass = Task {
        defer { arrival.finish() }
        try await device.sync.settleFixtureUploads()
      }
      var events = arrivals.makeAsyncIterator()
      let releasedBeforeReply = await events.next()
      pass.cancel()
      _ = await pass.result
      #expect(releasedBeforeReply == 0)
      #expect(try await eventually { try await uploadLeaseCount(storage) == 0 })

      await device.hooks.set(nil)
      try await clearRollForRetention(storage)
      await device.sync.useTestRetentionBudget(0)
      try await device.sync.settleFixtureUploads()
      try await device.sync.settleFixtureUploads()
      #expect(try await retentionStates(storage) == ["evicted", "evicted"])
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
      #expect(try await storage.syncPosition().epoch == position.epoch)
      #expect(await device.hooks.log.contains("put"))
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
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
      await #expect(throws: URLError.self) { try await device.sync.settleFixtureUploads() }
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
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
      #expect(await device.hooks.log.filter { $0 == "prepare" }.count == 1)
      #expect(await !device.hooks.log.contains("put"))
      #expect(try await retentionStates(device.storage) == ["available", "evicted"])
      #expect(try Data(contentsOf: file) == damaged)
      await device.hooks.set(nil)
      try await device.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
      if scenario == "lostReceipt" {
        // The first lost reply is metadata. Read that receipt before losing the repair reply.
        try await device.sync.settleFixtureUploads()
        #expect(
          await device.hooks.commits.contains {
            $0.recordFirst != true && $0.operations.first?.kind == .save
          })
        #expect(try await device.storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
        #expect(
          try await retentionStates(device.storage) == Array(repeating: "available", count: 3))
      }
      await device.hooks.set(nil)
      clock.advance(4)
      try await device.sync.settleFixtureUploads()
      let through = try await device.storage.syncPosition().cursor
      if scenario == "restore" {
        _ = try await shared.control(
          "rewind", owner: device.ticket.accountId, subject: subject, lane: "review",
          through: through)
      } else if scenario == "isolation" {
        try SQLiteAccountFiles(folder: root).quarantine(at: clock.now())
        device = try await bench(root, subject, clock)
      }
      try await device.sync.settleFixtureUploads()
      try await clearRollForRetention(device.storage)
      let ready = try await retentionStates(device.storage)
      #expect(ready == Array(repeating: "available", count: 3))
      #expect(try await device.storage.syncStatus().unsentCount == 0)
      if scenario != "isolation" {
        let freshProofs = try await device.storage.read { db, owner in
          try Int.fetchOne(
            db,
            sql: """
              SELECT count(*) FROM local_photos JOIN sync_state USING (account_id)
              WHERE account_id = ? AND confirmed_epoch = epoch
              """, arguments: [owner])
        }
        #expect(freshProofs == 3)
      }
      // The recovery paths can supply fresh proof through a repair receipt. Expire the local
      // proof separately so this phase measures retention probes, with server bytes intact.
      try await device.storage.write { db, owner in
        try db.execute(
          sql: "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ?",
          arguments: [owner])
      }
      await device.hooks.set(nil)
      try await device.sync.settleFixtureUploads()
      #expect(await !device.hooks.log.contains("prepare"))

      let firstPassTarget = scenario == "restore" ? sizes.dropFirst().reduce(0, +) : 0
      let firstPassCount = scenario == "restore" ? 1 : 2
      await device.sync.useTestRetentionBudget(firstPassTarget)
      await device.hooks.set(nil)
      try await device.sync.settleFixtureUploads()
      let firstProbeCount = await device.hooks.log.filter { $0 == "prepare" }.count
      #expect(firstProbeCount == firstPassCount)
      let partial = try await retentionStates(device.storage)
      #expect(
        partial == Array(repeating: "evicted", count: firstPassCount)
          + Array(repeating: "available", count: 3 - firstPassCount))
      await device.sync.useTestRetentionBudget(0)
      await device.hooks.set(nil)
      try await device.sync.settleFixtureUploads()
      let secondProbeCount = await device.hooks.log.filter { $0 == "prepare" }.count
      #expect(secondProbeCount == 3 - firstPassCount)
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
      try await source.sync.settleFixtureUploads()
      try await clearRollForRetention(source.storage)
      try await source.storage.write { db, owner in
        try db.execute(
          sql: "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ?",
          arguments: [owner])
      }
      _ = try await shared.control(
        "losePhoto", owner: source.ticket.accountId, subject: subject, lane: "review",
        photoId: shot.photo.uuidString.lowercased())
      await source.sync.useTestRetentionBudget(0)
      await source.hooks.set { _, call, after in
        if call == "prepare", !after { throw HTTPFailure(status: 503) }
      }
      try await source.sync.settleFixtureUploads()
      try await source.sync.settleFixtureUploads()
      let probeCount = await source.hooks.log.filter { $0 == "prepare" }.count
      let statesBeforeRepair = try await retentionStates(source.storage)
      #expect(probeCount == 1, "Local photo states: \(statesBeforeRepair)")
      #expect(
        try Data(contentsOf: await source.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
      clock.advance(4)
      await source.hooks.set(nil)
      try await source.sync.synchronize()
      #expect(
        try Data(contentsOf: await source.storage.syncOriginalURL(photoID: shot.photo))
          == shot.bytes)
      #expect(
        try await queue(source.storage).contains { $0.hasPrefix("save") && $0.contains("repair=1") }
      )
      #expect(await !source.hooks.log.contains("put"))
      try await source.sync.settleFixtureUploads()
      #expect(await source.hooks.log.contains("put"))
      let receiver = try await bench(root.appending(path: "receiver"), subject, clock)
      try await receiver.sync.settleFixtureUploads()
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
      try await device.sync.settleFixtureUploads()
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
      let pass = Task { try await device.sync.settleFixtureUploads() }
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
      try await first.sync.settleFixtureUploads()
      try await second.sync.settleFixtureUploads()
      let next = try await shoot(second.storage, at: at + 5_000, tone: 15)
      let localMeal = try #require(try await second.storage.recordSnapshot(request).meal)
      #expect(localMeal.items.contains { $0.id == original.item && $0.id != next.item })
      _ = try await first.storage.removeItem(original.item, request: request)
      try await first.sync.settleFixtureUploads()
      try await second.sync.settleFixtureUploads()
      try await first.sync.settleFixtureUploads()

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
  enum FixtureSaveBoundary: String, CaseIterable, Sendable {
    case notStarted, offline, stopped, backgroundExpired, exchange, scheduled
    case beforeRecovery, retryWait, releasingWait, expiresDuringGrant

    var startsPass: Bool {
      switch self {
      case .beforeRecovery, .retryWait, .releasingWait, .expiresDuringGrant: true
      default: false
      }
    }
  }

  extension RecordSync {
    /// Sets up the admission boundaries using the real worker's state and wake function.
    fileprivate func prepareSaveBoundary(_ boundary: FixtureSaveBoundary, wait: AsyncStream<Void>) {
      online = boundary != .notStarted && boundary != .offline
      switch boundary {
      case .notStarted: break
      case .offline: foreground = true
      case .stopped: stop()
      case .backgroundExpired: uploadExecutionExpired = true
      case .exchange: running = true
      case .scheduled: runner = Task { for await _ in wait {} }
      case .beforeRecovery: foreground = true
      case .retryWait:
        foreground = true
        readWaitUntil = nowMs + 60_000
      case .releasingWait:
        foreground = true
        releaseWait = true
        retentionProbe = Task {
          for await _ in wait {}
          return false
        }
      case .expiresDuringGrant:
        foreground = true
      }
    }

    /// Reproduces a direct exchange holding the worker while a save is reported.
    fileprivate func saveDuringFixtureExchange(_ execution: RecordSyncExecution) async {
      online = true
      running = true
      await wakeAfterSave(using: execution)
    }

    /// Substitutes the OS grant for a scheduled pass without changing upload workers.
    fileprivate func setFixturePassExecution(
      _ begin:
        @escaping @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void)
        -> RecordSyncExecution?
    ) {
      beginPassExecution = begin
    }

    /// Fires the same boundary as the upload worker's OS execution assertion.
    fileprivate func expireFixtureUpload() {
      if let (save, job) = uploads.first { expireUpload(save: save, id: job.id) }
    }

    /// Exercises pressure with small fixture originals.
    fileprivate func useTestRetentionBudget(_ budget: Int64) {
      retentionBudget = budget
      retentionReserve = 0
    }
  }

  @Suite struct RecordFirstExchangeTests {
    @Test(arguments: [true, false])
    func firstBackgroundExchangeStartsTheRepair(granted: Bool) async throws {
      let fixture = RecordSyncReviewTests()
      let root = try fixture.folder("record-first-background")
      defer { try? FileManager.default.removeItem(at: root) }
      let key = savedSession()
      let files = SQLiteAccountFiles(folder: root)
      let db = try files.create(build: 963, at: testNow, restoring: key.account)
      let secure = InMemorySecureStore()
      secure.saveSession(key)
      let sessions = manager(files: FixedFiles(database: db), secure: secure)
      try await sessions.launch()
      let ticket = key.account.ticket
      let storage = try #require(await sessions.recordStorage(version: "1", expected: ticket))
      let remote = RecordFirstRemote()
      let sync = RecordSync(
        storage: storage, ticket: ticket, sessions: sessions, remote: remote, clock: FixedClock())
      let attempts = Mutex(0)
      await sync.setFixturePassExecution { expiration in
        attempts.withLock { $0 += 1 }
        return granted ? RecordSyncExecution(onExpiration: expiration) : nil
      }
      await sync.start(online: true, foreground: false, localRecoveryComplete: true)
      let at = Int64(testNow.timeIntervalSince1970 * 1_000)
      let capture = try await fixture.shoot(storage, at: at, tone: 18)
      await sync.wakeAfterSave(using: RecordSyncExecution {})
      for _ in 0..<200 {
        let events = await remote.events
        if granted && events.contains("put") { break }
        if !granted, attempts.withLock({ $0 > 0 }), await sync.runner == nil { break }
        try await Task.sleep(for: .milliseconds(10))
      }
      if granted {
        #expect(await remote.events.filter { $0 != "changes" } == ["record", "prepare", "put"])
        // The transport stalls before finishing PUT so no handoff can start a later pass.
        #expect(attempts.withLock { $0 } == 1)
        #expect(try await storage.syncStatus().unsentCount == 1)
      } else {
        #expect(attempts.withLock { $0 } == 1)
        #expect(await remote.events.isEmpty)
        let original = try await storage.syncOriginalURL(photoID: capture.photo)
        #expect(try Data(contentsOf: original) == capture.bytes)
        await sync.setFixturePassExecution { RecordSyncExecution(onExpiration: $0) }
        await sync.setForeground(true)
        for _ in 0..<200 {
          if await remote.events.contains("put") { break }
          try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await remote.events.filter { $0 != "changes" } == ["record", "prepare", "put"])
      }
      await sync.stop()
    }

    @Test func missingHeadRejectsAnInvalidPendingSubsetOnTheLastPage() async throws {
      let root = try RecordSyncReviewTests().folder("record-first-missing-head")
      defer { try? FileManager.default.removeItem(at: root) }
      let key = savedSession()
      let db = try SQLiteAccountFiles(folder: root).create(
        build: 963, at: testNow, restoring: key.account)
      let secure = InMemorySecureStore()
      secure.saveSession(key)
      let sessions = manager(files: FixedFiles(database: db), secure: secure)
      try await sessions.launch()
      let ticket = key.account.ticket
      let storage = try #require(await sessions.recordStorage(version: "1", expected: ticket))
      let remote = RecordFirstRemote()
      let at = Int64(testNow.timeIntervalSince1970 * 1_000)
      let ids = try (0...RecordLimits.photosPerHead).map {
        try uuidV7(timestampMs: at + Int64($0), randomBytes: Array(repeating: 0, count: 10))
          .uuidString.lowercased()
      }
      let lastOnFirstPage = try #require(ids.dropLast().last)
      await remote.setMissing(ids, invalidLastPage: true)
      let sync = RecordSync(
        storage: storage, ticket: ticket, sessions: sessions, remote: remote, clock: FixedClock())
      await #expect(throws: RecordSyncError.invalidReply) { try await sync.synchronize() }
      #expect(await remote.afterPhotos == [lastOnFirstPage])
      let incomplete = try await storage.read { db, owner in
        try Bool.fetchOne(
          db,
          sql: "SELECT missing_check_id IS NOT NULL FROM sync_state WHERE account_id = ?",
          arguments: [owner])
      }
      #expect(incomplete == true)
      await remote.setMissing(ids, invalidLastPage: false)
      try await sync.synchronize()
      #expect(await remote.afterPhotos == [lastOnFirstPage, lastOnFirstPage])
      let checked = try await storage.read { db, owner in
        try Bool.fetchOne(
          db,
          sql:
            "SELECT missing_check_id IS NULL AND missing_checked_epoch = epoch FROM sync_state WHERE account_id = ?",
          arguments: [owner])
      }
      #expect(checked == true)
      await sync.stop()
    }
  }

  private actor RecordFirstRemote: RecordWriteAPI {
    let epoch = UUID().uuidString.lowercased()
    private(set) var events: [String] = []
    private(set) var afterPhotos: [String] = []
    var changes: [RecordsChangesResponseEntriesItem] = []
    private var missing: [String] = []
    private var invalidLastPage = false

    func setMissing(_ ids: [String], invalidLastPage: Bool) {
      missing = ids
      self.invalidLastPage = invalidLastPage
    }

    func recordsHead(_ input: RecordsHeadRequest, accessToken: String) async throws
      -> RecordsHeadResponse
    {
      if let after = input.afterPhotoId { afterPhotos.append(after) }
      let remaining = missing.filter { $0 > (input.afterPhotoId ?? "") }
      let page = Array(remaining.prefix(RecordLimits.photosPerHead))
      let pending = invalidLastPage && input.afterPhotoId != nil ? Array(missing.prefix(1)) : page
      return .init(
        owner: input.owner, epoch: epoch, high: changes.count, needPhotoIds: page,
        pendingPhotoIds: pending, more: remaining.count > page.count)
    }

    func recordsChanges(_ input: RecordsChangesRequest, accessToken: String) async throws
      -> RecordsChangesResponse
    {
      events.append("changes")
      return .init(
        owner: input.owner, epoch: epoch, high: changes.count,
        entries: changes.filter { $0.seq > input.after && $0.seq <= input.through }, more: false)
    }

    func commitRecords(_ input: RecordsCommitRequest, accessToken: String) async throws
      -> RecordsCommitResponse
    {
      guard input.recordFirst == true else { throw RecordSyncError.invalidReply }
      events.append("record")
      let results = input.operations.map { op in
        let seq = changes.count + 1
        changes.append(
          .init(
            seq: seq, op: op.op, kind: op.kind.rawValue, body: op.body, digest: op.digest))
        return RecordsCommitResponseResultsItem(
          op: op.op, result: .committed,
          entry: .init(
            seq: seq, op: op.op, kind: op.kind.rawValue, body: op.body, digest: op.digest),
          photoId: nil)
      }
      return .init(owner: input.owner, epoch: epoch, high: changes.count, results: results)
    }

    func prepareRecordPhoto(
      _ input: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose
    )
      async throws -> PhotosPrepareResponse
    {
      events.append("prepare")
      return .init(owner: input.owner, epoch: epoch, high: changes.count, state: .upload)
    }

    func putRecordPhoto(_ input: PhotosPrepareRequest, file: URL, accessToken: String) async throws
    {
      events.append("put")
      try await Task.sleep(for: .seconds(60))
    }

    func readRecordPhoto(_ input: PhotosReadRequest, accessToken: String) async throws
      -> DownloadedRecordPhoto
    {
      throw RecordSyncError.invalidReply
    }
  }
#endif
