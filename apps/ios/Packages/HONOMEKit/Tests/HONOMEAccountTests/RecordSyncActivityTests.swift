import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore
import Testing

@testable import HONOMEAccount

@Suite struct RecordSyncActivityTests {
  @Test func failureClassificationUsesTheTransportResult() {
    #expect(RecordSyncFailureReason.classify(URLError(.notConnectedToInternet)) == .offline)
    #expect(RecordSyncFailureReason.classify(URLError(.networkConnectionLost)) == .unknown)
    #expect(RecordSyncFailureReason.classify(HTTPFailure(status: 503)) == .unknown)
    #expect(RecordSyncFailureReason.classify(apiFailure(503, code: .unavailable)) == .service)
    #expect(RecordSyncFailureReason.classify(apiFailure(409, code: .busy)) == .service)
    #expect(RecordSyncFailureReason.classify(apiFailure(429, code: .rateLimited)) == .service)
    #expect(RecordSyncFailureReason.classify(apiFailure(409, code: .requestMismatch)) == .unknown)
    #expect(RecordSyncFailureReason.classify(apiFailure(404, code: .photoMissing)) == nil)
    #expect(RecordSyncFailureReason.classify(apiFailure(401, code: .sessionExpired)) == nil)
    #expect(RecordSyncFailureReason.classify(apiFailure(403, code: .ownerMismatch)) == nil)
    #expect(RecordSyncFailureReason.classify(CancellationError()) == nil)
  }

  @Test func manualRetryCoalescesAndKeepsTheReasonUntilTheReadSucceeds() async throws {
    let fixture = try await Fixture(failure: URLError(.timedOut))
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let sync = fixture.sync
    await sync.start(online: true, localRecoveryComplete: true)
    try await waitUntil {
      let calls = await fixture.remote.calls
      let parked = await sync.runner == nil
      return calls == 1 && parked
    }
    #expect(await sync.syncActivity().reason == .unknown)
    let gate = ReplyGate<Bool>()
    await fixture.remote.pauseNextRead(gate)
    #expect(await sync.retryNow() == .scheduled)
    try await waitUntil { await fixture.remote.calls == 2 }
    await gate.waitForRequest()
    #expect(await sync.syncActivity().isSyncing)
    #expect(await sync.syncActivity().reason == .unknown)
    async let first = sync.retryNow()
    async let second = sync.retryNow()
    let repeats = await [first, second]
    #expect(repeats == [.alreadySyncing, .alreadySyncing])
    #expect(await fixture.remote.calls == 2)
    await gate.reply(.success(true))
    try await waitUntil { await sync.runner == nil }
    #expect(await sync.syncActivity().reason == nil)
    #expect(await !sync.syncActivity().isSyncing)
    await sync.stop()
  }

  @Test func offlineTakesPriorityAndManualRetryHonorsTheServerDeadline() async throws {
    let fixture = try await Fixture(
      failure: HTTPFailure(
        status: 429, problem: apiFailure(429, code: .rateLimited).problem, retryAfter: "120"))
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let sync = fixture.sync
    await sync.start(online: true, localRecoveryComplete: true)
    try await waitUntil {
      let calls = await fixture.remote.calls
      let parked = await sync.runner == nil
      return calls == 1 && parked
    }
    #expect(await sync.syncActivity().reason == .service)
    await sync.setOnline(false)
    #expect(await sync.syncActivity().reason == .offline)
    #expect(await sync.retryNow() == .offline)
    await sync.setOnline(true)
    try await waitUntil { await sync.runner == nil }
    let deadline = Int64(testNow.timeIntervalSince1970 * 1_000) + 120_000
    #expect(await sync.retryNow() == .serverDelay(until: deadline))
    #expect(await fixture.remote.calls == 1)
    await sync.stop()
  }

  @Test func expiredSessionCannotStartManualTraffic() async throws {
    let fixture = try await Fixture(expired: true)
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    #expect(await fixture.sync.retryNow() == .signInRequired)
    #expect(await fixture.remote.calls == 0)
  }

  @Test(arguments: [APIProblemCode.sessionExpired, .sessionRevoked])
  func confirmedSessionExpiryStopsTheRecordWorker(_ code: APIProblemCode) async throws {
    let fixture = try await Fixture(failure: apiFailure(401, code: code))
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let sync = fixture.sync
    await sync.start(online: true, localRecoveryComplete: true)
    try await waitUntil {
      let requests = await fixture.remote.calls
      let parked = await sync.runner == nil
      return requests == 1 && parked
    }
    #expect(await sync.retryNow() == .signInRequired)
    #expect(await fixture.sessions.sessionTicket == nil)
    #expect(await fixture.remote.calls == 1)
    await sync.stop()
  }

  @Test func requiresConnectionRemainsUnknownWhenAPathReportArrives() async throws {
    let fixture = try await Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.folder) }
    let sync = fixture.sync
    await sync.updateNetwork(online: false, interface: nil, path: .requiresConnection)
    #expect(await sync.syncActivity().reason == .unknown)
    #expect(await sync.syncActivity().path == .requiresConnection)
    await sync.updateNetwork(online: false, interface: nil, path: .offline)
    #expect(await sync.syncActivity().reason == .offline)
    await sync.stop()
  }

  #if os(macOS) && DEBUG
    @Test func retryNowReleasesOnlyTheLocalCommitWaitAndKeepsTheOperation() async throws {
      let fixture = try await Fixture()
      defer { try? FileManager.default.removeItem(at: fixture.folder) }
      await fixture.remote.failCommits(with: apiFailure(409, code: .requestMismatch))
      _ = try await fixture.shoot()
      let sync = fixture.sync
      await sync.start(online: true, localRecoveryComplete: true)
      try await waitForCommits(1, fixture: fixture)
      #expect(await sync.syncActivity().reason == .unknown)

      await fixture.remote.failCommits(with: apiFailure(503, code: .unavailable))
      #expect(await sync.retryNow() == .scheduled)
      try await waitForCommits(2, fixture: fixture)
      let operations = await fixture.remote.commits.map(\.operations)
      #expect(operations.count == 2)
      #expect(operations.first == operations.last)
      #expect(await sync.syncActivity().reason == .service)
      await sync.stop()
    }

    @Test func persistedServerDelayIsHonoredAfterRestartAndClearsWithTheOperation() async throws {
      let fixture = try await Fixture()
      defer { try? FileManager.default.removeItem(at: fixture.folder) }
      await fixture.remote.failCommits(with: HTTPFailure(status: 429, retryAfter: "120"))
      _ = try await fixture.shoot()
      try await fixture.sync.synchronize()
      await fixture.sync.stop()
      let reopened = fixture.worker()
      await reopened.start(online: true, localRecoveryComplete: true)
      try await waitUntil { await reopened.runner == nil }

      let deadline = Int64(testNow.timeIntervalSince1970 * 1_000) + 120_000
      #expect(await reopened.syncActivity().reason == .service)
      #expect(await reopened.retryNow() == .serverDelay(until: deadline))
      #expect(await fixture.remote.commits.count == 1)

      // Receiving a receipt independently of the sending worker invalidates its transport reason.
      let observations = ActivityCapture()
      let stream = await reopened.observeSyncActivity()
      let observing = Task { for await value in stream { await observations.append(value) } }
      defer { observing.cancel() }
      try await waitUntil { await observations.last?.reason == .service }
      let epoch = fixture.remote.epoch
      try await fixture.storage.write { db, owner in
        try db.execute(
          sql: """
            UPDATE outbox SET accepted_seq = 1, receipt_epoch = ?
            WHERE account_id = ? AND kind = 'save'
            """, arguments: [epoch, owner])
      }
      try await waitUntil {
        guard let value = await observations.last else { return false }
        return value.reason == nil
      }
      await reopened.stop()
    }

    @Test func finishedDownloadClearsThePhotoReason() async throws {
      let fixture = try await Fixture()
      defer { try? FileManager.default.removeItem(at: fixture.folder) }
      try await fixture.sync.synchronize()
      let (id, bytes) = try await fixture.shoot()
      let key = id.uuidString.lowercased()
      try await fixture.storage.write { db, owner in
        try db.execute(
          sql: """
            UPDATE local_photos SET state = 'awaiting', path = NULL
            WHERE account_id = ? AND photo_id = ?
            """, arguments: [owner, key])
      }
      let candidates = try await fixture.storage.syncDownloadCandidates(preferred: [id])
      let photo = try #require(candidates.first)
      let epoch = fixture.remote.epoch
      await fixture.remote.failPhotos(with: apiFailure(503, code: .serverError))
      try await fixture.sync.download(photo, epoch: epoch)
      #expect(await fixture.sync.syncActivity().reason(forWaitingPhoto: id) == .service)

      await fixture.remote.offerPhoto(bytes, saveID: photo.saveID)
      try await fixture.sync.download(photo, epoch: epoch)
      #expect(await fixture.sync.syncActivity().photoReasons[id] == nil)
      #expect(await fixture.sync.syncActivity().reason == nil)
      await fixture.sync.stop()
    }

    private func waitForCommits(_ count: Int, fixture: Fixture) async throws {
      try await waitUntil {
        let commits = await fixture.remote.commits.count
        let parked = await fixture.sync.runner == nil
        return commits == count && parked
      }
    }

    private actor ActivityCapture {
      private(set) var last: RecordSyncActivity?
      func append(_ value: RecordSyncActivity) { last = value }
    }
  #endif

  private func waitUntil(_ ready: () async -> Bool) async throws {
    for _ in 0..<300 {
      if await ready() { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(await ready())
  }

  private struct Fixture {
    let folder: URL
    let sync: RecordSync
    let remote: Remote
    let storage: RecordStorage
    let ticket: SessionTicket
    let sessions: SessionManager

    init(failure: (any Error)? = nil, expired: Bool = false) async throws {
      folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      let key = savedSession()
      ticket = key.account.ticket
      let db = try #require(
        try SQLiteAccountFiles(folder: folder).create(
          build: testBuild, at: testNow, restoring: key.account) as? SQLiteAccountDatabase)
      let secure = InMemorySecureStore()
      if !expired { secure.saveSession(key) }
      sessions = manager(files: FixedFiles(database: db), secure: secure)
      try await sessions.launch()
      remote = Remote(failure: failure)
      storage = db.recordStorage(ticket: ticket, build: .init(version: "1", number: testBuild))
      sync = RecordSync(
        storage: storage, ticket: ticket, sessions: sessions, remote: remote, clock: FixedClock())
    }

    func worker() -> RecordSync {
      RecordSync(
        storage: storage, ticket: ticket, sessions: sessions, remote: remote, clock: FixedClock())
    }

    #if os(macOS) && DEBUG
      func shoot() async throws -> (photoID: UUID, bytes: Data) {
        let at = Int64(testNow.timeIntervalSince1970 * 1_000)
        let fixtures = RecordSyncLocalTests()
        let capture = try CaptureContext(
          itemID: fixtures.id(at), photoID: fixtures.id(at), atMs: at, offsetMinutes: 0,
          timeZone: nil, position: nil, appVersion: "1", build: testBuild, installID: UUID())
        let bytes = try fixtures.jpeg()
        _ = try await storage.protect(bytes, capture: capture)
        let snapshot = try await storage.recordSnapshot(
          .init(
            nowMs: at, offsetMinutes: 0, online: false,
            preview: .init(capture: capture, newMealID: fixtures.id(at))))
        _ = try await storage.save(capture: capture, shown: #require(snapshot.preview), atMs: at)
        return (capture.photoID, bytes)
      }
    #endif
  }

  private actor Remote: RecordWriteAPI {
    let epoch = UUID().uuidString.lowercased()
    private(set) var calls = 0
    private(set) var commits: [RecordsCommitRequest] = []
    private var commitFailure: HTTPFailure?
    private var photoFailure: HTTPFailure?
    private var photo: (bytes: Data, saveID: String)?
    private var failure: (any Error)?
    private var gate: ReplyGate<Bool>?

    init(failure: (any Error)?) { self.failure = failure }

    func pauseNextRead(_ gate: ReplyGate<Bool>) { self.gate = gate }

    func failCommits(with failure: HTTPFailure) { commitFailure = failure }

    func failPhotos(with failure: HTTPFailure) { photoFailure = failure }

    func offerPhoto(_ bytes: Data, saveID: String) {
      photoFailure = nil
      photo = (bytes, saveID)
    }

    func recordsHead(_ request: RecordsHeadRequest, accessToken: String) async throws
      -> RecordsHeadResponse
    {
      calls += 1
      if let failure {
        self.failure = nil
        throw failure
      }
      if let gate {
        self.gate = nil
        _ = try await gate.request()
      }
      return .init(owner: request.owner, epoch: epoch, high: 0, needPhotoIds: [], more: false)
    }

    func recordsChanges(_ request: RecordsChangesRequest, accessToken: String) async throws
      -> RecordsChangesResponse
    { throw RecordSyncError.invalidReply }

    func readRecordPhoto(_ request: PhotosReadRequest, accessToken: String) async throws
      -> DownloadedRecordPhoto
    {
      if let photoFailure { throw photoFailure }
      guard let photo else { throw RecordSyncError.invalidReply }
      return .init(
        owner: request.owner, epoch: request.epoch, photoID: request.photoId, saveID: photo.saveID,
        mediaType: "image/jpeg", byteCount: photo.bytes.count, bytes: photo.bytes)
    }

    func prepareRecordPhoto(
      _ request: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose
    ) async throws -> PhotosPrepareResponse { throw RecordSyncError.invalidReply }

    func putRecordPhoto(_ request: PhotosPrepareRequest, file: URL, accessToken: String)
      async throws
    { throw RecordSyncError.invalidReply }

    func commitRecords(_ request: RecordsCommitRequest, accessToken: String) async throws
      -> RecordsCommitResponse
    {
      commits.append(request)
      if let commitFailure { throw commitFailure }
      throw RecordSyncError.invalidReply
    }
  }
}
