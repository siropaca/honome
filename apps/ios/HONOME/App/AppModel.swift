import HONOMEAPI
import HONOMEAccount
import HONOMEDomain
import HONOMEInternal
import HONOMEStore
import Observation
import SwiftUI

enum AppPhase: Equatable {
  case launching, welcome, tabs, expired
  case update(Distribution, String?)
}

struct AppNotice: Equatable, Identifiable {
  var id = UUID()
  let message: LocalizedStringResource
  static func == (left: Self, right: Self) -> Bool { left.id == right.id }
}

enum LegalDocument: String, Identifiable {
  case terms, privacy
  var id: Self { self }
}

@MainActor @Observable
final class WelcomeModel {
  let clock: WelcomeFilmClock
  var document: LegalDocument?

  init(clock: WelcomeFilmClock = WelcomeFilmClock()) { self.clock = clock }
}

enum SettingsDestination: String, Codable {
  case settings, account
}

@MainActor @Observable
final class AppModel {
  private(set) var phase = AppPhase.launching
  private(set) var underlying = AppPhase.launching
  private(set) var generation = 0
  private(set) var signingIn = false
  private(set) var email: String?
  private(set) var otherEmail: String?
  private(set) var notice: AppNotice?
  private(set) var noticeEmail: String?
  private(set) var signInCreated = false
  private(set) var showsRetry = false
  private(set) var welcome: WelcomeModel?
  private(set) var signInBusy = false
  private var lastNotice: UUID?
  private var lastWaiting: UUID?
  private var lastStrip: UUID?
  private var dismissedNotice: UUID?
  private var stripTask: Task<Void, Never>?
  private var connectedService: AccountServices?
  private var recordTicket: SessionTicket?
  private var recordThumbnails: RecordThumbnailCache?
  private var lastUsageTicket: SessionTicket?
  @ObservationIgnored private weak var recordFlow: RecordFlow?
  @ObservationIgnored private var pendingReplacement: AccountState?
  @ObservationIgnored private var preparingReplacement = false
  private(set) var recordsCanSync = false
  var signOutPrompt = RecordSignOutPrompt()
  #if INTERNAL
    var testingChannel: Distribution?
    var developerServices: AccountServices? { connectedService }
  #endif
  private var requestingSignIn = false
  var settingsPath: [SettingsDestination] = []
  var asksSignOut = false
  var signingOut = false
  private(set) var signOutError = false
  private(set) var rememberedSubject: String?
  private(set) var recovery: String?
  #if INTERNAL
    private var pattern: AccountPattern?
    var isPattern: Bool { pattern != nil }

    /// Supplies the same two visible dishes as the settings mock for the confirmation background.
    var signOutBandPattern: RecordPattern? {
      switch pattern {
      case .signOutUnsent, .signOutUnsaved: .mealUnsent
      case .signOutUnsavedOnly: .stripShop
      default: nil
      }
    }
  #else
    var isPattern: Bool { false }
  #endif
  let version: String

  init(services: AccountServices?, route: LaunchRoute? = nil) {
    connectedService = services
    #if INTERNAL
      if case .account(let pattern)? = route?.screen { self.pattern = pattern }
      version = route == nil ? Self.bundleVersion : PatternFixtures.version
    #else
      version = Self.bundleVersion
    #endif
    #if INTERNAL
      if let pattern {
        configure(pattern, route: route)
        return
      }
    #endif
    if route != nil || services == nil {
      phase = .tabs
      underlying = .tabs
    }
  }

  /// Keeps the sign-in trigger available even if local recovery outlives the sign-in strip.
  var recordsSignedInThisLaunch: Bool { lastStrip != nil }

  private static var bundleVersion: String {
    let marketing =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    return "\(marketing)（\(build)）"  // check-literals: allow version punctuation
  }

  func observe() async {
    guard let service = connectedService else { return }
    for await state in await service.manager.updates() {
      receive(state)
    }
  }

  /// Uses the signed-in session's database for the record flow.
  func openRecordStorage() async -> RecordStorage? {
    #if INTERNAL && targetEnvironment(simulator)
      if let id = RecordTestStorage.id { return await RecordTestStorage.open(id) }
    #endif
    guard let ticket = recordTicket else { return nil }
    let storage = await connectedService?.manager.recordStorage(
      version: Self.recordVersion, expected: ticket)
    return recordTicket == ticket ? storage : nil
  }

  /// Obtains a worker for the current authenticated account, independently of fixture screens.
  func openRecordSync() async -> RecordSync? {
    let originalBudget: Int64?
    #if INTERNAL && targetEnvironment(simulator)
      if RecordSyncUITestFixture.current?.baseline == true { return nil }
      originalBudget = RecordSyncUITestFixture.current?.zeroOriginalBudget == true ? 0 : nil
    #else
      originalBudget = nil
    #endif
    guard let ticket = recordTicket else { return nil }
    let sync = await connectedService?.manager.recordSync(
      version: Self.recordVersion, expected: ticket, collectDevelopmentUsage: true,
      originalBudget: originalBudget)
    guard recordTicket == ticket, recordsCanSync, let worker = sync?.worker else { return nil }
    if lastUsageTicket != ticket, let usage = worker.usage {
      lastUsageTicket = ticket
      Task(priority: .utility) { await usage.appOpen() }
    }
    return worker
  }

  /// Shares one cache between the band's prints, the sheet and sign-out.
  func thumbnailsForRecords() -> RecordThumbnailCache? {
    guard let id = recordTicket.flatMap({ UUID(uuidString: $0.accountId) }) else { return nil }
    if let recordThumbnails { return recordThumbnails }
    let cache = RecordThumbnailCache(account: id)
    recordThumbnails = cache
    return cache
  }

  private static var recordVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  /// Keeps the active recording UI in place until its exposure can safely be left.
  func trackRecordFlow(_ flow: RecordFlow) {
    recordFlow = flow
    flow.captureDecisionFinished = { [weak self] in self?.finishReplacementWhenReady() }
  }

  /// Stops network work on the new account state even when its presentation must wait.
  private func receive(_ state: AccountState) {
    if case .tabs = state.phase {
      recordsCanSync = true
    } else {
      recordsCanSync = false
    }
    if underlying == .tabs, state.generation == generation, recordFlow != nil, !recordsCanSync {
      pendingReplacement = state
      finishReplacementWhenReady()
      return
    }
    if pendingReplacement != nil {
      pendingReplacement = nil
      recordFlow?.cancelReplacement()
    }
    apply(state)
  }

  /// Commits the latest account presentation only after the old recorder is quiescent.
  private func finishReplacementWhenReady() {
    guard pendingReplacement != nil, !preparingReplacement,
      let flow = recordFlow, !flow.awaitsCaptureDecision
    else { return }
    preparingReplacement = true
    Task {
      let ready = await flow.prepareForReplacement()
      preparingReplacement = false
      guard let pendingReplacement, recordFlow === flow else {
        flow.cancelReplacement()
        return
      }
      guard ready else {
        await flow.resumeAfterReplacementFailure()
        return
      }
      self.pendingReplacement = nil
      recordFlow = nil
      flow.releaseForAccountExit()
      apply(pendingReplacement)
    }
  }

  /// Refreshes the confirmation immediately from local state for either logout entry.
  /// The native alert holds this value until the confirmation is opened again.
  func readSignOutPrompt() async -> Bool {
    if isPattern { return true }
    guard let ticket = recordTicket else { return false }
    for _ in 0..<2 {
      let storage = await connectedService?.manager.recordSignOutStorage(
        version: Self.recordVersion, expected: ticket)
      let summary = try? await storage?.recordSignOutSummary()
      guard recordTicket == ticket, !Task.isCancelled else { return false }
      if let summary {
        updateSignOutPrompt(summary)
        return true
      }
    }
    signOutError = true
    let message = LocalizedStringResource.signInSignOutFailed
    notice = AppNotice(message: message)
    announce(String(localized: message))
    return false
  }

  /// Applies only a successfully authenticated local read.
  private func updateSignOutPrompt(_ summary: RecordSignOutSummary) {
    signOutPrompt = .init(unsentCount: summary.unsentCount, hasDraft: summary.hasDraft)
  }

  /// Exposes the account service's reachability to the band projection.
  var recordConnection: RecordConnection {
    #if INTERNAL && targetEnvironment(simulator)
      if RecordTestStorage.id != nil, ProcessInfo.processInfo.arguments.contains("-record-offline")
      {
        return .init(online: false, interface: nil)
      }
    #endif
    return connectedService?.recordReachability.value ?? .init(online: true, interface: nil)
  }

  var recordsOnline: Bool { recordConnection.online }

  func activate() async { await connectedService?.activate() }

  func signIn(
    window: UIWindow? = nil, retrying: Bool = false, selection: GoogleSelection? = nil
  ) async {
    guard !requestingSignIn, !signInBusy, let service = connectedService else { return }
    requestingSignIn = true
    defer { requestingSignIn = false }
    let clock = welcome?.clock
    clock?.stop(.signingIn)
    defer { clock?.resume(.signingIn) }
    await service.signIn(window: window, selection: selection, retrying: retrying)
  }

  func signOut() async {
    guard !signingOut, let service = connectedService, let ticket = recordTicket else { return }
    signingOut = true
    defer { signingOut = false }
    let flow = recordFlow
    if let flow, await !flow.prepareForReplacement(retryUnwritten: true) {
      await flow.resumeAfterReplacementFailure()
      return
    }
    let thumbnails = thumbnailsForRecords()
    do {
      try await service.signOut(expected: ticket)
      flow?.releaseForAccountExit()
      recordFlow = nil
      await thumbnails?.clear()
    } catch { flow?.cancelReplacement() }
  }

  func dismissNotice() {
    if let notice { dismissedNotice = notice.id }
    notice = nil
    signOutError = false
  }

  private func announce(_ message: String) {
    guard !isPattern else { return }
    AccessibilityNotification.Announcement(message).post()
  }

  private func apply(_ state: AccountState) {
    let presentation = AccountPresentation(state, dismissedNotice: dismissedNotice)
    recovery = state.databaseRecovery
    email = state.account?.email
    rememberedSubject = state.account?.subject
    recordTicket = state.account?.ticket
    if generation != state.generation {
      generation = state.generation
      lastStrip = nil
      recordThumbnails = nil
      settingsPath.removeAll()
      asksSignOut = false
      signOutPrompt = .init()
    }
    signInBusy = state.signInProgress != nil
    signingIn = presentation.waitingForServer
    if signingIn, let id = state.signInProgress?.id, lastWaiting != id {
      lastWaiting = id
      announce(String(localized: .signInSigningIn))
    }
    showsRetry = presentation.showsRetry
    otherEmail = presentation.otherEmail
    signOutError = presentation.notice?.kind == .signOutFailed
    notice = presentation.notice.flatMap { event in
      noticeMessage(event.kind).map { AppNotice(id: event.id, message: $0) }
    }
    if let notice, lastNotice != notice.id {
      lastNotice = notice.id
      if !signOutError || state.underlyingPhase.isExpired {
        announce(String(localized: notice.message))
      }
    }

    switch state.underlyingPhase {
    case .launching: underlying = .launching
    case .welcome:
      if welcome == nil {
        welcome = WelcomeModel(clock: .init())
      }
      underlying = .welcome
    case .tabs:
      let event = presentation.strip
      underlying = .tabs
      welcome = nil
      noticeEmail = event?.email
      if let event, event.id != lastStrip {
        lastStrip = event.id
        signInCreated = event.created
        announce(signInText(email: event.email, created: event.created))
        scheduleSignInStripDismissal(id: event.id)
      }
    case .expired:
      underlying = .expired
      welcome = nil
    case .update: break
    }

    if case .update(let channel, let url) = state.phase {
      phase = .update(channel, url)
    } else {
      phase = underlying
    }
  }

  /// Dismisses a sign-in notice on the product schedule unless the UI test holds it for inspection.
  private func scheduleSignInStripDismissal(id: UUID) {
    stripTask?.cancel()
    #if targetEnvironment(simulator)
      guard !UITestAccount.keepsSignInStrip else { return }
    #endif
    stripTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      guard !Task.isCancelled else { return }
      await self?.connectedService?.manager.dismissNotice(id: id)
    }
  }

  private func noticeMessage(_ kind: AccountNotice.Kind) -> LocalizedStringResource? {
    switch kind {
    case .signedOut: .signInSignedOut
    case .signOutFailed: .signInSignOutFailed
    case .signIn(.cancelled): .signInCancelled
    case .signIn(.offline): .signInOffline
    case .signIn(.failed): .signInFailed
    case .signIn(.lostConnection): .signInLostConnection
    case .signIn(.serverDown): .signInServerDown
    default: nil
    }
  }

  #if INTERNAL
    private func showPatternNotice(_ kind: AccountNotice.Kind) {
      notice = noticeMessage(kind).map { AppNotice(message: $0) }
      showsRetry = kind == .signIn(.lostConnection) || kind == .signIn(.serverDown)
    }

    private func configure(_ pattern: AccountPattern, route: LaunchRoute?) {
      email = pattern == .longEmail ? PatternFixtures.longEmail : PatternFixtures.mainEmail
      switch pattern {
      case .signedIn, .settings, .account, .signOut, .signOutUnsent, .signOutUnsaved,
        .signOutUnsavedOnly, .longEmail:
        phase = .tabs
        if pattern == .signedIn {
          noticeEmail = email
          signInCreated = true
        } else {
          settingsPath =
            pattern == .account || pattern == .longEmail ? [.settings, .account] : [.settings]
        }
        switch pattern {
        case .signOut, .signOutUnsent, .signOutUnsaved, .signOutUnsavedOnly:
          asksSignOut = true
          signOutPrompt = .init(
            unsentCount: pattern == .signOutUnsent || pattern == .signOutUnsaved ? 5 : 0,
            hasDraft: pattern == .signOutUnsaved || pattern == .signOutUnsavedOnly)
        default: break
        }
      case .expired, .expiredOffline, .otherAccount:
        phase = .expired
        if pattern == .expiredOffline { showPatternNotice(.signIn(.offline)) }
        if pattern == .otherAccount { otherEmail = PatternFixtures.otherEmail }
      case .update, .directUpdate:
        phase = .update(pattern == .update ? .store : .direct, "https://apps.apple.com/")
      default:
        phase = .welcome
        let clock = WelcomeFilmClock.pinned(at: route?.seconds ?? 1.8)
        if route?.noFilm == true { clock.filmAvailable = false }
        welcome = WelcomeModel(clock: clock)
        switch pattern {
        case .terms: welcome?.document = .terms
        case .privacy: welcome?.document = .privacy
        case .signingIn: signingIn = true
        case .signedOut: showPatternNotice(.signedOut)
        case .cancelled: showPatternNotice(.signIn(.cancelled))
        case .failed: showPatternNotice(.signIn(.failed))
        case .offline: showPatternNotice(.signIn(.offline))
        case .lostConnection: showPatternNotice(.signIn(.lostConnection))
        case .serverDown: showPatternNotice(.signIn(.serverDown))
        default: break
        }
      }
      underlying = phase
    }
  #endif
}

extension AccountPhase {
  fileprivate var isExpired: Bool { if case .expired = self { true } else { false } }
}

func signInText(email: String, created: Bool) -> String {
  email + " " + String(localized: created ? .signInCreated : .signInSignedIn)
}
