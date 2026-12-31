import HONOMEAPI
import HONOMEStore
import Testing

@testable import HONOMEAccount

struct RecordSyncDisplayPolicyTests {
  typealias Policy = RecordSyncDisplayPolicy

  @Test func choosesTheHighestPriorityNotice() {
    var input = Policy.Input(unsynced: 1, days: 3, expired: true)
    input.unreadable = true
    input.photoDelay = .offline
    input.otherPhone = true
    #expect(Policy(input).notice == .expired(caution: true))
    input.expired = false
    #expect(Policy(input).notice == .stalled)
    input.days = 2
    #expect(Policy(input).notice == .update)
    input.unreadable = false
    #expect(Policy(input).notice == .photoDelay)
    input.photoDelay = nil
    #expect(Policy(input).notice == .otherPhone)
    input.otherPhone = false
    #expect(Policy(input).notice == nil)
    input.unsynced = 0
    input.expired = true
    input.days = 8
    #expect(Policy(input).notice == .expired(caution: false))
  }

  @Test(arguments: [RecordSyncFailureReason.offline, .service, .unknown])
  func waitingAndRetryDependOnTheObservedReason(reason: RecordSyncFailureReason) {
    var input = Policy.Input(unsynced: 3, reason: reason)
    #expect(Policy(input).progress == .waiting)
    #expect(Policy(input).offersRetry == (reason == .unknown))
    #expect(Policy(input).saysSyncLater == (reason != .unknown))
    input.days = 3
    #expect(Policy(input).progress == .stuck)
    #expect(!Policy(input).saysSyncLater)
    input.running = true
    #expect(Policy(input).progress == .stuck)
    #expect(!Policy(input).offersRetry)
    input.path = .offline
    #expect(Policy(input).progress == .stuck)
    #expect(Policy(input).cause == .offline)
    input.expired = true
    #expect(!Policy(input).offersRetry)
  }

  @Test func removalsAndIncomingPhotosDoNotChangeTheOutgoingCount() {
    var input = Policy.Input(removed: 2, days: 20, reason: .service)
    #expect(Policy(input).progress == .waiting)
    #expect(Policy(input).notice == nil)
    input.removed = 0
    input.otherPhone = true
    input.path = .offline
    #expect(Policy(input).progress == .done)
    #expect(Policy(input).notice == .otherPhone)
  }

  @Test func initialReadShowsOnlySupportedReasonsAtEightSeconds() {
    var input = Policy.Input(restoring: true, reason: .service, elapsedLoadingMs: 7_999)
    #expect(Policy(input).progress == .restoring)
    #expect(Policy(input).listDelay == nil)
    input.elapsedLoadingMs = 8_000
    #expect(Policy(input).listDelay == .service)
    input.path = .offline
    #expect(Policy(input).listDelay == .offline)
    input.hasRecords = true
    #expect(Policy(input).listDelay == nil)
    input.hasRecords = false
    input.path = .requiresConnection
    #expect(Policy(input).listDelay == nil)
    input.expired = true
    input.path = .offline
    #expect(Policy(input).listDelay == nil)
  }

  @Test func retryServerDeadlineSuppressesManualRetryUntilTheDeadline() {
    var input = Policy.Input(unsynced: 1, reason: .unknown, serverWaiting: true)
    #expect(Policy(input).cause == .service)
    #expect(!Policy(input).offersRetry)
    input.serverWaiting = false
    #expect(Policy(input).offersRetry)
  }

  @Test func aManualRetryStaysRunningUntilItsPassReports() {
    var manual = RecordSyncManualDisplay()
    manual.begin(pass: 3, reason: .unknown, atMs: 1_000)
    manual.update(completedPasses: 3, reason: .unknown, running: false, atMs: 1_001)
    let input = Policy.Input(unsynced: 1, reason: .unknown, manualRunning: manual.isPending)
    #expect(Policy(input).progress == .running)
    #expect(!Policy(input).offersRetry)
    manual.update(completedPasses: 4, reason: .unknown, running: false, atMs: 1_002)
    #expect(!manual.isPending)

    manual.begin(pass: 4, reason: .unknown, atMs: 2_000)
    manual.update(completedPasses: 4, reason: .unknown, running: false, atMs: 12_000)
    #expect(!manual.isPending)

    manual.begin(pass: 4, reason: .unknown, atMs: 13_000)
    manual.update(completedPasses: 4, reason: .service, running: true, atMs: 13_001)
    #expect(!manual.isPending)
  }

  @Test func expiryKeepsCautionFromTheEarlierWait() {
    let expired = Policy.Input(unsynced: 1, days: 0, waitDays: 3, expired: true)
    #expect(Policy(expired).notice == .expired(caution: true))
    #expect(Policy(expired).progress == .stuck)
  }

  @Test func restoringDoesNotOfferRetryWhileARequestIsRunning() {
    var input = Policy.Input(restoring: true, reason: .unknown, running: true)
    #expect(Policy(input).progress == .restoring)
    #expect(!Policy(input).offersRetry)
    input.running = false
    #expect(Policy(input).offersRetry)
  }

  @Test(arguments: [Distribution.store, .direct])
  func readableBuildExposesTheConfiguredUpdateLinkOnlyForStoreDistribution(
    channel: Distribution
  ) async throws {
    let url = "https://apps.apple.com/app/id1"
    var api = StubAPI()
    api.onStatus = { .init(client: .ok, minBuild: 1, updateUrl: url) }
    let account = SessionManager(
      files: InMemoryAccountFiles(), secure: InMemorySecureStore(), api: api, google: nil,
      build: testBuild, channel: channel, clock: FixedClock())
    try await account.launch()
    await account.checkStatus()
    #expect(await account.state.appStoreUpdateURL == (channel == .store ? url : nil))
  }
}
