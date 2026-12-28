import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore
import Testing

@testable import HONOMEAccount

struct AccountPresentationTests {
  @Test(arguments: [
    SignInOutcome.cancelled, .offline, .failed, .lostConnection, .serverDown,
  ])
  func onlyFailuresThatCanRetryShowRetry(_ outcome: SignInOutcome) {
    let event = AccountNotice(id: UUID(), kind: .signIn(outcome))
    for phase in [AccountPhase.welcome(.signIn(outcome)), .expired(outcome, chosenEmail: nil)] {
      let state = snapshot(phase, notice: event)
      let presentation = AccountPresentation(state)
      #expect(presentation.notice == event)
      #expect(presentation.showsRetry == (outcome == .lostConnection || outcome == .serverDown))
      #expect(AccountPresentation(state, dismissedNotice: event.id).notice == nil)
      let later = AccountNotice(id: UUID(), kind: .signIn(outcome))
      #expect(
        AccountPresentation(snapshot(phase, notice: later), dismissedNotice: event.id).notice
          == later)
    }
  }

  @Test(arguments: [SignInStage.attempt, .google, .honome])
  func onlyTheServerStageReplacesTheOtherAccount(_ stage: SignInStage) {
    let state = snapshot(
      .expired(.otherAccount, chosenEmail: "other@example.com"),
      progress: .init(id: UUID(), stage: stage))
    let presentation = AccountPresentation(state)
    #expect(presentation.waitingForServer == (stage == .honome))
    #expect(presentation.otherEmail == (stage == .honome ? nil : "other@example.com"))
  }

  @Test(arguments: [true, false])
  func signInStripKeepsWhetherTheAccountWasCreated(_ created: Bool) {
    let strip = SignInNotice(id: UUID(), email: "a@example.com", created: created)
    let presentation = AccountPresentation(snapshot(.tabs(strip)))
    #expect(presentation.strip == strip)
    #expect(!presentation.showsRetry)
    #expect(presentation.notice == nil)
  }

  @Test func retryCanSucceedAndLogoutReturnsToTheConsentButtons() async throws {
    let reply = ReplyGate<AuthGoogleResponse>()
    var api = StubAPI()
    api.onSignIn = { _ in try await reply.request() }
    let manager = manager(files: InMemoryAccountFiles(), secure: InMemorySecureStore(), api: api)
    try await manager.launch()
    let attempt = Task { await manager.signIn(connected: true) }
    await reply.waitForRequest()
    #expect(AccountPresentation(await manager.state).waitingForServer)
    await reply.reply(.failure(URLError(.timedOut)))
    await attempt.value
    #expect(AccountPresentation(await manager.state).showsRetry)

    let retry = Task { await manager.signIn(connected: true, retrying: true) }
    await reply.waitForRequest()
    await reply.reply(.success(signInResponse()))
    await retry.value
    #expect(!AccountPresentation(await manager.state).showsRetry)
    try await manager.signOut()
    let welcome = AccountPresentation(await manager.state)
    #expect(!welcome.showsRetry)
    #expect(welcome.notice?.kind == .signedOut)
  }

  @Test func cancellingThePickerKeepsTheOldNoticeIdentity() async throws {
    let reply = ReplyGate<GoogleIdentity>()
    var api = StubAPI()
    api.onSignIn = { _ in throw URLError(.networkConnectionLost) }
    let manager = manager(
      files: InMemoryAccountFiles(), secure: InMemorySecureStore(), api: api,
      google: StubGoogle { _, _ in try await reply.request() })
    try await manager.launch()
    let attempt = Task { await manager.signIn(connected: true) }
    await reply.waitForRequest()
    await reply.reply(
      .success(
        .init(
          idToken: "test-token", subject: "test-subject", email: "a@example.com",
          expiresAt: testNow.addingTimeInterval(300))))
    await attempt.value
    let failure = try #require(await manager.state.notice)
    let choosing = Task { await manager.signIn(connected: true, selection: .accountPicker) }
    await reply.waitForRequest()
    #expect(await manager.state.signInProgress?.stage == .google)
    await reply.reply(.failure(GoogleSignInError.cancelled))
    await choosing.value
    let state = await manager.state
    #expect(state.notice == failure)
    #expect(AccountPresentation(state, dismissedNotice: failure.id).notice == nil)
    #expect(AccountPresentation(state).showsRetry)
  }

  private func snapshot(
    _ phase: AccountPhase, notice: AccountNotice? = nil, progress: SignInProgress? = nil
  ) -> AccountState {
    .init(
      phase: phase, account: nil, generation: 0, underlyingPhase: phase, notice: notice,
      signInProgress: progress, databaseRecovery: nil, launchStorageIssue: nil,
      usageConsent: .unknown)
  }
}
