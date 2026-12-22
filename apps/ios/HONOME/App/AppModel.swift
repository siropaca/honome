import HONOMEAPI
import HONOMEAccount
import HONOMEDomain
import HONOMEInternal
import Observation
import SwiftUI

enum AppPhase: Equatable {
  case launching, welcome, tabs, expired
  case update(Distribution, String?)
}

struct AppNotice: Equatable, Identifiable {
  let id = UUID()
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
  private var previousPhase: AccountPhase?
  private var announced: Set<UUID> = []
  private var stripTask: Task<Void, Never>?
  private var connectedService: AccountServices?
  #if INTERNAL
    var testingChannel: Distribution?
    var developerServices: AccountServices? { connectedService }
  #endif
  private var previousNoticeOutcome: SignInOutcome?
  private var restoreOnCancel: (outcome: SignInOutcome, notice: AppNotice?)?
  private var requestingSignIn = false
  private var firstWelcome = true
  var settingsPath: [SettingsDestination] = []
  var asksSignOut = false
  var signingOut = false
  var signOutError = false
  private(set) var recovery: String?
  let pattern: AccountPattern?
  let version: String

  init(services: AccountServices?, route: LaunchRoute? = nil) {
    connectedService = services
    if case .account(let pattern)? = route?.screen {
      self.pattern = pattern
    } else {
      pattern = nil
    }
    version = route == nil ? Self.bundleVersion : PatternFixtures.version
    if services != nil, route == nil {
      #if targetEnvironment(simulator)
        if !UITestAccount.active {
          firstWelcome = !UserDefaults.standard.bool(forKey: "sawWelcome")
        }
      #else
        firstWelcome = !UserDefaults.standard.bool(forKey: "sawWelcome")
      #endif
    }
    if let pattern {
      configure(pattern, route: route)
    } else if route != nil || services == nil {
      phase = .tabs
      underlying = .tabs
    }
  }

  private static var bundleVersion: String {
    let marketing =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    return "\(marketing)（\(build)）"  // check-literals: allow version punctuation
  }

  func observe() async {
    guard let service = connectedService else { return }
    for await state in await service.manager.updates() {
      apply(state)
    }
  }

  func activate() async { await connectedService?.activate() }

  func signIn(
    window: UIWindow? = nil, retrying: Bool = false, selection: GoogleSelection? = nil
  ) async {
    guard !requestingSignIn, !signingIn, let service = connectedService else { return }
    requestingSignIn = true
    wasAttempting = true
    if showsRetry, selection == .accountPicker, let previousNoticeOutcome {
      restoreOnCancel = (previousNoticeOutcome, notice)
    }
    defer {
      restoreOnCancel = nil
      requestingSignIn = false
    }
    welcome?.clock.stop(.signingIn)
    notice = nil
    await service.signIn(window: window, selection: selection, retrying: retrying)
    apply(await service.manager.state)
  }

  func signOut() async {
    guard !signingOut, let service = connectedService else { return }
    signingOut = true
    defer { signingOut = false }
    do { try await service.signOut() } catch {
      signOutError = (await service.manager.state.account) != nil
    }
  }

  func dismissNotice() { notice = nil }

  private func announce(_ message: String, id: UUID = UUID()) {
    guard announced.insert(id).inserted, pattern == nil else { return }
    AccessibilityNotification.Announcement(message).post()
  }

  private func showNotice(_ message: LocalizedStringResource) {
    let event = AppNotice(message: message)
    notice = event
    announce(String(localized: message), id: event.id)
  }

  private func apply(_ state: AccountState) {
    recovery = state.databaseRecovery
    email = state.account?.email
    if generation != state.generation {
      generation = state.generation
      settingsPath.removeAll()
      asksSignOut = false
    }
    if signingIn != state.signingIn {
      if state.signingIn { announce(String(localized: .signInSigningIn)) }
      signingIn = state.signingIn
    }
    if case .update(let channel, let url) = state.phase {
      phase = .update(channel, url)
      return
    }
    if previousPhase != state.phase {
      switch state.phase {
      case .launching: underlying = .launching
      case .welcome(let result):
        if welcome == nil {
          welcome = WelcomeModel(clock: .init(initiallyStopped: firstWelcome ? [] : [.returning]))
          firstWelcome = false
          #if targetEnvironment(simulator)
            if !UITestAccount.active { UserDefaults.standard.set(true, forKey: "sawWelcome") }
          #else
            UserDefaults.standard.set(true, forKey: "sawWelcome")
          #endif
        }
        underlying = .welcome
        otherEmail = nil
        notice = nil
        switch result {
        case .signedOut: showNotice(.signInSignedOut)
        case .signIn(let outcome): applyOutcome(outcome)
        case nil: showsRetry = false
        }
      case .tabs(let event):
        underlying = .tabs
        welcome = nil
        notice = nil
        noticeEmail = event?.email
        if let event {
          signInCreated = event.created
          announce(signInText(email: event.email, created: event.created), id: event.id)
          stripTask?.cancel()
          stripTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await self?.connectedService?.manager.dismissNotice(id: event.id)
          }
        }
      case .expired(let outcome, let chosen):
        underlying = .expired
        welcome = nil
        otherEmail = chosen
        notice = nil
        applyOutcome(outcome)
      case .update: break
      }
      previousPhase = state.phase
    } else if !state.signingIn, let outcome = previousNoticeOutcome, notice == nil {
      // An identical failure after a second press is a new event.
      if wasAttempting { applyOutcome(outcome) }
    }
    wasAttempting = state.signingIn
    phase = underlying
  }

  private var wasAttempting = false

  private func applyOutcome(_ outcome: SignInOutcome?) {
    if outcome == .cancelled, let restoreOnCancel {
      previousNoticeOutcome = restoreOnCancel.outcome
      notice = restoreOnCancel.notice
      showsRetry = true
      return
    }
    previousNoticeOutcome = outcome
    showsRetry = outcome == .lostConnection || outcome == .serverDown
    switch outcome {
    case .cancelled: showNotice(.signInCancelled)
    case .offline: showNotice(.signInOffline)
    case .failed: showNotice(.signInFailed)
    case .lostConnection: showNotice(.signInLostConnection)
    case .serverDown: showNotice(.signInServerDown)
    default: break
    }
  }

  private func configure(_ pattern: AccountPattern, route: LaunchRoute?) {
    email = pattern == .longEmail ? PatternFixtures.longEmail : PatternFixtures.mainEmail
    switch pattern {
    case .signedIn, .settings, .account, .signOut, .longEmail:
      phase = .tabs
      if pattern == .signedIn {
        noticeEmail = email
        signInCreated = true
      } else {
        settingsPath = pattern == .settings ? [.settings] : [.settings, .account]
      }
      asksSignOut = pattern == .signOut
    case .expired, .expiredOffline, .otherAccount:
      phase = .expired
      if pattern == .expiredOffline { applyOutcome(.offline) }
      if pattern == .otherAccount { otherEmail = PatternFixtures.otherEmail }
    case .update, .directUpdate: phase = .update(pattern == .update ? .store : .direct, nil)
    default:
      phase = .welcome
      let clock = WelcomeFilmClock.pinned(at: route?.seconds ?? 1.8)
      if route?.noFilm == true { clock.filmAvailable = false }
      welcome = WelcomeModel(clock: clock)
      switch pattern {
      case .terms: welcome?.document = .terms
      case .privacy: welcome?.document = .privacy
      case .signingIn: signingIn = true
      case .signedOut: showNotice(.signInSignedOut)
      case .cancelled: applyOutcome(.cancelled)
      case .failed: applyOutcome(.failed)
      case .offline: applyOutcome(.offline)
      case .lostConnection: applyOutcome(.lostConnection)
      case .serverDown: applyOutcome(.serverDown)
      default: break
      }
    }
    underlying = phase
  }
}

func signInText(email: String, created: Bool) -> String {
  email + " " + String(localized: created ? .signInCreated : .signInSignedIn)
}
