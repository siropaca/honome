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
  private var openingSignIn = false
  private var observingUnlock: Task<Void, Never>?

  init(bundle: Bundle = .main) {
    func setting(_ key: String) -> String? {
      guard let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else {
        return nil
      }
      return value
    }
    let build = setting("CFBundleVersion").flatMap(Int.init) ?? 1
    let channel = setting("HONOMEDistribution").flatMap(Distribution.init(rawValue:)) ?? .direct
    #if targetEnvironment(simulator)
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
      if testing {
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
    if testing { return }
    monitor.pathUpdateHandler = { [weak self] path in
      let reachable = path.status == .satisfied
      Task { @MainActor [weak self] in
        guard let self else { return }
        let previouslyConnected = self.connected
        self.connected = reachable
        self.recordReachability.online = self.effectiveConnectivity ?? reachable
        await self.manager.updateConnectivity(self.effectiveConnectivity ?? reachable)
        if reachable, previouslyConnected == false { await self.flush() }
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
    monitor.cancel()
  }

  func activate() async {
    do {
      try await manager.launch(
        protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable)
    } catch { return }
    guard effectiveConnectivity != false else { return }
    async let status: Void = manager.checkStatus()
    async let account: Void = manager.checkAccount()
    async let sending: Void = flush()
    _ = await (status, account, sending)
  }

  func signIn(window: UIWindow?, selection: GoogleSelection? = nil, retrying: Bool = false) async {
    guard !openingSignIn else { return }
    openingSignIn = true
    defer { openingSignIn = false }
    browser?.presentingWindow = window
    await manager.signIn(connected: effectiveConnectivity, selection: selection, retrying: retrying)
    Task { await flush() }
  }

  func signOut(expected ticket: SessionTicket) async throws {
    try await manager.signOut(expected: ticket)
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

  #if INTERNAL
    func setDeveloperOffline(_ offline: Bool) async {
      developer?.setOffline(offline)
      recordReachability.online = effectiveConnectivity ?? true
      await manager.updateConnectivity(effectiveConnectivity ?? true)
      if !offline { await activate() }
    }
  #endif

}

/// Publishes the effective account connection to interested screens.
@MainActor @Observable
final class RecordReachability {
  var online = true
}
