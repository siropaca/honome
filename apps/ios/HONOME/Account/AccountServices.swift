import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMEDomain
import HONOMEStore
import Network
import Observation
import UIKit

/// The app-level account entry points shared by windows. Views can observe the manager's updates.
final class AccountServices {
  private static let reachabilityQueueLabel = "honome.account.reachability"
  let manager: SessionManager
  let recordReachability = RecordReachability()
  #if INTERNAL
    let developer: DeveloperAccount?
  #endif
  private let monitor = NWPathMonitor()
  private let browser: GoogleWebSignIn?
  private var connected: Bool?
  private var connectedInterface: RecordSyncNetworkInterface?
  private var connectionPath: RecordSyncNetworkPath = .unreported
  private var openingSignIn = false
  private var observingUnlock: Task<Void, Never>?
  private var fixtureConnectivity: Task<Void, Never>?

  init(bundle: Bundle = .main) {
    func setting(_ key: String) -> String? {
      guard let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else {
        return nil
      }
      return value
    }
    let build = setting("CFBundleVersion").flatMap(Int.init) ?? 1
    let channel = setting("HONOMEDistribution").flatMap(Distribution.init(rawValue:)) ?? .direct
    #if INTERNAL && targetEnvironment(simulator)
      let fixture = RecordSyncUITestFixture.current
      let testing = UITestAccount.active && fixture == nil
    #elseif targetEnvironment(simulator)
      let testing = UITestAccount.active
    #else
      let testing = false
    #endif
    let base = setting("HONOMEAPIBaseURL").flatMap(URL.init(string:))
    var api: (any AccountAPI)? = base.flatMap {
      HTTPClient(base: $0, build: build, channel: channel)
    }
    var files: any AccountDatabaseFiles = SQLiteAccountFiles(folder: AppFiles.folder)
    var secure: any SecureStore = KeychainSecureStore()
    var fakeGoogle: (any GoogleSignIn)?
    #if targetEnvironment(simulator)
      if testing {
        let memoryFiles = InMemoryAccountFiles()
        let memoryKeys = InMemorySecureStore()
        do {
          try UITestAccount.initial.seed(files: memoryFiles, secure: memoryKeys, build: build)
        } catch { preconditionFailure("Cannot seed UI test account") }
        files = memoryFiles
        secure = memoryKeys
        api = UITestAccount.client(build: build, channel: channel)
        fakeGoogle = UITestGoogle()
      }
    #endif
    #if INTERNAL && targetEnvironment(simulator)
      if let fixture {
        api = HTTPClient(simulatorFixture: fixture.base, build: build)
        files = SQLiteAccountFiles(folder: fixture.folder)
        secure = InMemorySecureStore()
        fakeGoogle = RecordFixtureGoogle(base: fixture.base, subject: fixture.subject)
      }
    #endif
    let recordRemote = api as? any RecordWriteAPI
    if !testing, let client = setting("HONOMEGoogleClientID"),
      let scheme = setting("HONOMEGoogleRedirectScheme"),
      let authorization = GoogleAuthorization(clientId: client, redirectScheme: scheme)
    {
      browser = GoogleWebSignIn(authorization: authorization)
    } else {
      browser = nil
    }
    #if INTERNAL
      #if targetEnvironment(simulator)
        let controlsDisabled = testing || fixture != nil
      #else
        let controlsDisabled = testing
      #endif
      if controlsDisabled {
        developer = nil
      } else {
        let controls = DeveloperAccount(
          base: base, build: build, channel: channel, adminToken: setting("HONOMEDevAdminToken"),
          keys: secure, files: files)
        developer = controls
        if let live = api { api = DeveloperAPI(live: live, developer: controls) }
        secure = DeveloperSecureStore(live: secure, developer: controls)
      }
    #endif
    manager = SessionManager(
      files: files, secure: secure, api: api, google: fakeGoogle ?? browser, build: build,
      channel: channel, recordRemote: recordRemote)
    #if INTERNAL && targetEnvironment(simulator)
      if let fixture {
        connected = !fixture.offline
        connectedInterface = .other
        connectionPath = fixture.offline ? .offline : .available
        publishRecordReachability()
        fixtureConnectivity = Task { [weak self, manager] in
          await manager.updateConnectivity(!fixture.offline)
          for await command in fixture.events(["online", "offline"]) {
            guard let self else { return }
            let online = command == "online"
            self.connected = online
            self.connectionPath = online ? .available : .offline
            self.publishRecordReachability()
            await self.manager.updateConnectivity(online)
            if online { await self.activate(checkingAccount: false) }
          }
        }
        return
      }
    #endif
    if testing { return }
    monitor.pathUpdateHandler = { [weak self] path in
      let reachability = RecordReachability.path(for: path.status)
      let reachable = reachability == .available
      let interface = RecordReachability.interface(
        for: path.availableInterfaces.map(\.type).filter { path.usesInterfaceType($0) })
      Task { @MainActor [weak self] in
        guard let self else { return }
        let previouslyConnected = self.effectiveConnectivity
        self.connected = reachable
        self.connectedInterface = reachable ? interface : nil
        let online = self.effectiveConnectivity ?? reachable
        self.connectionPath = reachability
        self.publishRecordReachability()
        await self.manager.updateConnectivity(online)
        if online, previouslyConnected == false { await self.flush() }
      }
    }
    monitor.start(queue: DispatchQueue(label: Self.reachabilityQueueLabel))
    observingUnlock = Task { [weak self] in
      for await _ in NotificationCenter.default.notifications(
        named: UIApplication.protectedDataDidBecomeAvailableNotification)
      {
        await self?.activate()
      }
    }
  }

  deinit {
    observingUnlock?.cancel()
    fixtureConnectivity?.cancel()
    monitor.cancel()
  }

  /// Restores the account and refreshes optional server state when the app can reach it.
  func activate(checkingAccount: Bool = true) async {
    do {
      try await manager.launch(
        protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable)
    } catch { return }
    guard effectiveConnectivity != false else { return }
    async let status: Void = manager.checkStatus()
    async let account: Void = checkingAccount ? manager.checkAccount() : ()
    async let sending: Void = flush()
    _ = await (status, account, sending)
  }

  func signIn(
    window: UIWindow?, selection: GoogleSelection? = nil, retrying: Bool = false,
    prepareReauthentication: @escaping @Sendable (SessionTicket) async -> Bool
  ) async {
    guard !openingSignIn, !Task.isCancelled else { return }
    openingSignIn = true
    defer {
      browser?.presentingWindow = nil
      openingSignIn = false
    }
    browser?.presentingWindow = window
    let previous = await manager.sessionTicket
    guard !Task.isCancelled else { return }
    await manager.signIn(
      connected: effectiveConnectivity, selection: selection, retrying: retrying,
      prepareReauthentication: prepareReauthentication)
    if let current = await manager.sessionTicket, current != previous {
      Task { await manager.checkAccount(expected: current) }
    }
    Task { await flush() }
  }

  func signOut(expected ticket: SessionTicket, confirming summary: RecordSignOutSummary)
    async throws
  {
    try await manager.signOut(expected: ticket, confirming: summary)
    Task { await manager.flushRevocations() }
  }

  func reportSaved() async {
    #if targetEnvironment(simulator)
      guard !UITestAccount.active else { return }
    #endif
    guard effectiveConnectivity != false else { return }
    await manager.sendCrashReports(from: AppFiles.diagnostics, reader: MetricKitCrashReader())
  }

  private func flush() async {
    async let revocations: Void = manager.flushRevocations(connected: effectiveConnectivity)
    async let reports: Void = reportSaved()
    _ = await (revocations, reports)
  }
  private var effectiveConnectivity: Bool? {
    #if INTERNAL
      if developer?.offline == true { return false }
    #endif
    return connected
  }

  private func publishRecordReachability() {
    #if INTERNAL
      let path = developer?.offline == true ? .offline : connectionPath
    #else
      let path = connectionPath
    #endif
    recordReachability.update(
      online: effectiveConnectivity ?? true, interface: connectedInterface, path: path)
  }

  #if INTERNAL
    func setDeveloperOffline(_ offline: Bool) async {
      developer?.setOffline(offline)
      publishRecordReachability()
      await manager.updateConnectivity(effectiveConnectivity ?? true)
      if !offline { await activate(checkingAccount: false) }
    }
  #endif

}
