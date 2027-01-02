import HONOMEAPI
import HONOMEAccount
import HONOMEDesign
import HONOMEDomain
import HONOMEInternal
import HONOMEShell
import HONOMEStore
import Observation
import SwiftUI

enum AppPhase: Equatable {
  case launching, welcome, tabs
  case update(Distribution, String?)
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
  case settings, account, sources
}

@MainActor @Observable
final class AppModel {
  private(set) var phase = AppPhase.launching
  private(set) var underlying = AppPhase.launching
  private(set) var launchStorageIssue: AccountLaunchStorageIssue?
  private(set) var generation = 0
  private(set) var windowGeneration = 0
  private(set) var isSessionExpired = false
  private(set) var appStoreUpdateURL: URL?
  private(set) var expiredAccountUnavailable = false
  private(set) var signingIn = false
  private(set) var email: String?
  private(set) var otherEmail: String?
  private(set) var notice: AppNotice?
  private(set) var signInToast: AppNotice?
  private(set) var showsRetry = false
  private(set) var welcome: WelcomeModel?
  private(set) var signInBusy = false
  private var lastStrip: UUID?
  private var dismissedNotice: UUID?
  private var connectedService: AccountServices?
  private var recordTicket: SessionTicket?
  private var recordThumbnails: RecordThumbnailCache?
  let recordWindows = RecordWindowFlows()
  let syncScreen = RecordSyncScreen()
  @ObservationIgnored private var recordWorker: RecordSync?
  @ObservationIgnored private var recordWorkerStarted = false
  @ObservationIgnored private var recordCommitObservation: Task<Void, Never>?
  @ObservationIgnored private var windowSyncUpdate: Task<Void, Never>?
  @ObservationIgnored private var windowSyncNeedsUpdate = false
  @ObservationIgnored private var accountObservation: Task<Void, Never>?
  @ObservationIgnored private var syncClockObservation: Task<Void, Never>?
  private var preparingReauthentication = false
  private(set) var recordsCanSync = false
  private(set) var recordBandForeground = RecordBandForeground()
  private(set) var patternSignOutPrompt: RecordSignOutPrompt?
  #if INTERNAL
    var testingChannel: Distribution?
    var developerServices: AccountServices? { connectedService }

    func photoTrialStorage() async -> RecordStorage? {
      guard let ticket = recordTicket else { return nil }
      return await connectedService?.manager.recordLocalStorage(
        version: Self.recordVersion, expected: ticket)
    }
  #endif
  private var requestingSignIn = false
  @ObservationIgnored private var signInTask: Task<Void, Never>?
  var reauthenticationBusy: Bool { requestingSignIn || signInBusy }
  @ObservationIgnored private weak var signInWindow: UIWindow?
  private var cancelledReauthentication = false
  var settingsPath: [SettingsDestination] = []
  var signingOut = false
  private(set) var signOutError = false
  private(set) var rememberedSubject: String?
  private(set) var recovery: String?
  #if INTERNAL
    private var pattern: AccountPattern?
    var isPattern: Bool { pattern != nil }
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
    recordWindows.didChange = { [weak self] in
      self?.updateRecordWindowSync()
    }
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

  /// Uses the app's aggregate scene phase so windows share the same foreground entry.
  func updateRecordBandForeground(_ phase: ScenePhase) {
    if phase == .active {
      Task { await syncScreen.resumeClock() }
      let date = Date.now
      recordBandForeground.setActive(
        atMs: RecordClock.milliseconds(date),
        offsetMinutes: TimeZone.current.secondsFromGMT(for: date) / 60)
    } else if phase == .background {
      recordBandForeground.setBackground()
    }
  }

  private static var bundleVersion: String {
    let marketing =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    return "\(marketing)（\(build)）"  // check-literals: allow Bundle version notation
  }

  /// Subscribes once for the application, independently of which window opened first.
  func observe() {
    guard accountObservation == nil, let manager = connectedService?.manager else { return }
    syncClockObservation = Task { [weak self] in
      for await _ in NotificationCenter.default.notifications(
        named: UIApplication.significantTimeChangeNotification)
      {
        guard let self else { return }
        await syncScreen.resumeClock()
      }
    }
    accountObservation = Task { [weak self] in
      for await state in await manager.updates() {
        guard let self else { return }
        receive(state)
      }
    }
  }

  /// Uses the remembered owner's database even when communication is suspended.
  func openRecordStorage() async -> RecordStorage? {
    #if INTERNAL && targetEnvironment(simulator)
      if let id = RecordTestStorage.id {
        let storage = await RecordTestStorage.open(id)
        if let storage, !Task.isCancelled { syncScreen.bind(storage) }
        return storage
      }
    #endif
    guard let ticket = recordTicket else { return nil }
    let storage = await connectedService?.manager.recordLocalStorage(
      version: Self.recordVersion, expected: ticket)
    guard recordTicket == ticket, !Task.isCancelled else { return nil }
    #if INTERNAL && targetEnvironment(simulator)
      if let storage, let fixture = RecordSyncUITestFixture.current, fixture.earlierWrittenDish {
        do {
          try await fixture.seedEarlierWrittenDish(in: storage)
        } catch {
          assertionFailure("Could not seed the earlier written dish: \(error)")
          return nil
        }
        guard recordTicket == ticket, !Task.isCancelled else { return nil }
      }
    #endif
    if let storage { syncScreen.bind(storage) }
    return storage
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
    guard recordsCanSync, let ticket = recordTicket else { return nil }
    if let recordWorker { return recordWorker }
    #if INTERNAL
      let collectUsage = true
    #else
      let collectUsage = false
    #endif
    let sync = await connectedService?.manager.recordSync(
      version: Self.recordVersion, expected: ticket, collectDevelopmentUsage: collectUsage,
      originalBudget: originalBudget)
    guard recordTicket == ticket, recordsCanSync, let worker = sync?.worker else { return nil }
    if let recordWorker { return recordWorker }
    recordWorker = worker
    syncScreen.observeActivity(of: worker)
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

  /// Starts the shared worker after a recorder completes local recovery.
  func startRecordSync(_ worker: RecordSync, storage: RecordStorage) async {
    guard worker === recordWorker, recordsCanSync else { return }
    let connection = recordConnection
    updateRecordWindowSync()
    await windowSyncUpdate?.value
    guard worker === recordWorker, recordsCanSync else { return }
    await worker.start(
      online: connection.online, foreground: recordWindows.hasForeground,
      localRecoveryComplete: true, networkInterface: connection.interface, path: connection.path)
    guard worker === recordWorker, recordsCanSync else { return }
    recordWorkerStarted = true
    updateRecordWindowSync()
    if recordCommitObservation == nil {
      if recordsSignedInThisLaunch { await worker.wake(.reauthenticated) }
      guard worker === recordWorker, recordsCanSync, recordCommitObservation == nil else { return }
      recordCommitObservation = Task {
        var previous: Set<String> = []
        do {
          for try await next in try await storage.observeQueuedRecordOperations(
            excludingCameraSaves: true)
          {
            guard !Task.isCancelled else { return }
            if !next.isSubset(of: previous) { await worker.wake(.committed) }
            previous = next
          }
        } catch {}
      }
    }
  }

  /// Transfers the save assertion only to the worker belonging to that account generation.
  func recordWasSaved(generation source: Int, execution: RecordSyncExecution) async {
    guard generation == source, recordsCanSync, let recordWorker else {
      execution.end()
      return
    }
    await recordWorker.wakeAfterSave(using: execution)
  }

  /// Serializes updates to the worker's one retention list and one foreground state.
  private func updateRecordWindowSync() {
    guard recordWorker != nil, recordsCanSync else { return }
    windowSyncNeedsUpdate = true
    guard windowSyncUpdate == nil else { return }
    windowSyncUpdate = Task {
      while windowSyncNeedsUpdate, let worker = recordWorker, recordsCanSync {
        windowSyncNeedsUpdate = false
        await worker.setVisiblePhotos(recordWindows.visiblePhotos)
        guard worker === recordWorker, recordsCanSync, recordWorkerStarted else { continue }
        await worker.setForeground(recordWindows.hasForeground)
      }
      windowSyncUpdate = nil
    }
  }

  /// Expiry stops network work. The same ticket still owns every local recorder until commit.
  private func receive(_ state: AccountState) {
    let nextTicket = state.account?.ticket
    let replacesTicket = nextTicket != recordTicket
    if case .tabs = state.phase { recordsCanSync = true } else { recordsCanSync = false }
    if !recordsCanSync || replacesTicket, let worker = recordWorker {
      recordWorker = nil
      syncScreen.observeActivity(of: nil)
      recordWorkerStarted = false
      recordCommitObservation?.cancel()
      recordCommitObservation = nil
      Task { await worker.stop() }
    }
    if replacesTicket, recordTicket != nil {
      syncScreen.unbind()
      recordWindows.release()
    }
    if nextTicket?.accountId != recordTicket?.accountId {
      windowGeneration = state.generation
      recordThumbnails = nil
    }
    apply(state)
  }

  /// Refreshes the confirmation immediately from local state for either logout entry.
  /// The native alert holds this value until the confirmation is opened again.
  func readSignOutPrompt() async -> RecordSignOutPrompt? {
    if isPattern { return patternSignOutPrompt ?? .init() }
    guard !reauthenticationBusy, let ticket = recordTicket else { return nil }
    for _ in 0..<2 {
      let storage = await connectedService?.manager.recordSignOutStorage(
        version: Self.recordVersion, expected: ticket)
      let summary = try? await storage?.recordSignOutSummary()
      guard recordTicket == ticket, !reauthenticationBusy, !Task.isCancelled else { return nil }
      if let summary {
        return .init(ticket: ticket, summary: summary)
      }
    }
    showSignOutError()
    return nil
  }

  private func showSignOutError() {
    signOutError = true
    notice = AppNotice(message: .signInSignOutFailed)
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

  var syncDisplayOnline: Bool {
    recordConnection.path != .offline && syncScreen.activity?.reason != .offline
  }

  var syncPresentation: RecordSyncPresentation? {
    syncScreen.presentation(expired: isSessionExpired, path: recordConnection.path)
  }

  func activate() async { await connectedService?.activate() }

  func signIn(
    window: UIWindow? = nil, retrying: Bool = false, selection: GoogleSelection? = nil
  ) async {
    guard !requestingSignIn, !signInBusy, !signingOut, let service = connectedService else {
      return
    }
    requestingSignIn = true
    signInWindow = window
    cancelledReauthentication = false
    defer {
      requestingSignIn = false
      signInTask = nil
      signInWindow = nil
    }
    let clock = welcome?.clock
    clock?.stop(.signingIn)
    defer { clock?.resume(.signingIn) }
    let operation = Task { [weak self] in
      await service.signIn(window: window, selection: selection, retrying: retrying) {
        [weak self] ticket in
        await self?.prepareReauthentication(ticket) == true
      }
    }
    signInTask = operation
    await withTaskCancellationHandler {
      await operation.value
    } onCancel: {
      operation.cancel()
    }
    if preparingReauthentication {
      if await service.manager.sessionTicket == nil {
        await recordWindows.resume()
        recordWindows.retryDraftRecovery()
      }
      preparingReauthentication = false
    }
  }

  func cancelReauthentication(from window: UIWindow?) {
    guard !requestingSignIn || signInWindow === window else { return }
    dismissNotice()
    cancelledReauthentication = true
    signInTask?.cancel()
  }

  private func prepareReauthentication(_ ticket: SessionTicket) async -> Bool {
    guard recordTicket == ticket, isSessionExpired, !cancelledReauthentication, !signingOut
    else { return false }
    preparingReauthentication = true
    recordWindows.pauseNewCaptures()
    guard await recordWindows.prepareEditing() else { return false }
    let failures = await recordWindows.prepare(retryUnwritten: false)
    if !failures.isEmpty {
      await recordWindows.resume(failures: failures)
      return false
    }
    return recordTicket == ticket && isSessionExpired && !cancelledReauthentication
  }

  /// Keeps the confirmed owner and compares local work after every window has parked it.
  func signOut(confirming prompt: RecordSignOutPrompt) async -> RecordSignOutPrompt? {
    guard !signingOut, !requestingSignIn, let service = connectedService,
      let ticket = prompt.ticket, recordTicket == ticket
    else { return nil }
    signingOut = true
    defer { signingOut = false }
    recordWindows.pauseNewCaptures()
    guard await recordWindows.prepareEditing() else {
      showSignOutError()
      await recordWindows.resume()
      return nil
    }
    let failures = await recordWindows.prepare(retryUnwritten: true)
    guard failures.isEmpty else {
      await recordWindows.resume(failures: failures)
      return nil
    }
    let thumbnails = thumbnailsForRecords()
    do {
      try await service.signOut(expected: ticket, confirming: prompt.summary)
      await thumbnails?.clear()
    } catch RecordSignOutConfirmationError.changed(let current) {
      await recordWindows.resume()
      return .init(ticket: ticket, summary: current)
    } catch {
      showSignOutError()
      await recordWindows.resume()
    }
    return nil
  }

  func dismissNotice() {
    if let notice { dismissedNotice = notice.id }
    notice = nil
    signOutError = false
  }

  private func apply(_ state: AccountState) {
    appStoreUpdateURL = state.appStoreUpdateURL.flatMap(URL.init(string:)).flatMap { url in
      url.scheme == "https" && url.host == "apps.apple.com" ? url : nil
    }
    launchStorageIssue = state.launchStorageIssue
    if cancelledReauthentication, state.underlyingPhase.isExpired,
      let event = state.notice, case .signIn = event.kind
    {
      dismissedNotice = event.id
    }
    let presentation = AccountPresentation(state, dismissedNotice: dismissedNotice)
    recovery = state.databaseRecovery
    email = state.account?.email
    rememberedSubject = state.account?.subject
    recordTicket = state.account?.ticket
    isSessionExpired = state.underlyingPhase.isExpired
    if case .expired(.welcome, _) = state.underlyingPhase {
      expiredAccountUnavailable = true
    } else {
      expiredAccountUnavailable = false
    }
    if generation != state.generation {
      generation = state.generation
      lastStrip = nil
      signInToast = nil
      settingsPath.removeAll()
    }
    signInBusy = state.signInProgress != nil
    signingIn = presentation.waitingForServer
    showsRetry = presentation.showsRetry
    otherEmail = presentation.otherEmail
    signOutError = presentation.notice?.kind == .signOutFailed
    notice = presentation.notice.flatMap { event in
      noticeMessage(event.kind).map {
        AppNotice(id: event.id, message: $0, timed: event.kind == .signedOut)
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
      if let event, event.id != lastStrip {
        lastStrip = event.id
        let holdForTest: Bool
        #if targetEnvironment(simulator)
          holdForTest = UITestAccount.keepsSignInStrip
        #else
          holdForTest = false
        #endif
        signInToast = AppNotice(
          id: event.id, message: .signInSignedIn,
          text: signInText(email: noticeEmail(event.email), created: event.created),
          timed: !holdForTest)
      } else if event == nil {
        signInToast = nil
      }
    case .expired:
      underlying = .tabs
      welcome = nil
      signInToast = nil
      if let event = state.notice, event.kind == .signIn(.welcome), dismissedNotice != event.id {
        notice = AppNotice(id: event.id, message: .signInFailed)
      }
    case .update: break
    }

    if case .update(let channel, let url) = state.phase {
      phase = .update(channel, url)
    } else {
      phase = underlying
    }
  }

  /// Dismisses the visible sign-in notice without disturbing a newer sign-in.
  func dismissSignInToast() {
    guard let id = signInToast?.id else { return }
    signInToast = nil
    Task { await connectedService?.manager.dismissNotice(id: id) }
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
      notice = noticeMessage(kind).map { AppNotice(message: $0, timed: kind == .signedOut) }
      showsRetry = kind == .signIn(.lostConnection) || kind == .signIn(.serverDown)
    }

    private func configure(_ pattern: AccountPattern, route: LaunchRoute?) {
      email = pattern == .longEmail ? PatternFixtures.longEmail : PatternFixtures.mainEmail
      switch pattern {
      case .signedIn, .settings, .account, .sources, .signOut, .signOutUnsent, .signOutUnsaved,
        .signOutUnsavedOnly, .longEmail:
        phase = .tabs
        if pattern == .signedIn {
          signInToast = AppNotice(
            message: .signInCreated,
            text: email.map { signInText(email: noticeEmail($0), created: true) })
        } else {
          switch pattern {
          case .account, .longEmail: settingsPath = [.settings, .account]
          case .sources: settingsPath = [.settings, .sources]
          default: settingsPath = [.settings]
          }
        }
        switch pattern {
        case .signOut, .signOutUnsent, .signOutUnsaved, .signOutUnsavedOnly:
          patternSignOutPrompt = .init(
            summary: .init(
              unsentCount: pattern == .signOutUnsent || pattern == .signOutUnsaved ? 5 : 0,
              hasDraft: pattern == .signOutUnsaved || pattern == .signOutUnsavedOnly))
        default: break
        }
      case .expired, .expiredOffline, .otherAccount, .expiredCancel:
        phase = .tabs
        isSessionExpired = true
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
