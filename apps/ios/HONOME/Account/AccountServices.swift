import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMEStore
import Network
import UIKit

/// The app-level account entry points shared by windows. Views can observe the manager's updates.
final class AccountServices {
  private static let reachabilityQueueLabel = "honome.account.reachability"
  let manager: SessionManager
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
    let testing =
      setting("HONOMEUITesting").map { !["NO", "0", "FALSE"].contains($0.uppercased()) } ?? false
    let api =
      testing
      ? nil
      : setting("HONOMEAPIBaseURL").flatMap(URL.init(string:)).flatMap {
        HTTPClient(base: $0, build: build, channel: channel)
      }
    if !testing, let client = setting("HONOMEGoogleClientID"),
      let scheme = setting("HONOMEGoogleRedirectScheme"),
      let authorization = GoogleAuthorization(clientId: client, redirectScheme: scheme)
    {
      browser = GoogleWebSignIn(authorization: authorization)
    } else {
      browser = nil
    }
    manager = SessionManager(
      files: testing ? InMemoryAccountFiles() : SQLiteAccountFiles(folder: AppFiles.folder),
      secure: testing ? InMemorySecureStore() : KeychainSecureStore(),
      api: api, google: browser, build: build, channel: channel)
    monitor.pathUpdateHandler = { [weak self] path in
      let reachable = path.status == .satisfied
      Task { @MainActor [weak self] in
        guard let self else { return }
        let previouslyConnected = self.connected
        self.connected = reachable
        await self.manager.updateConnectivity(reachable)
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
    await manager.signIn(connected: connected, selection: selection, retrying: retrying)
    await flush()
  }

  func signOut() async throws {
    try await manager.signOut()
    Task { await manager.flushRevocations() }
  }

  func reportSaved() async {
    guard connected != false else { return }
    await manager.sendCrashReports(from: AppFiles.diagnostics, reader: MetricKitCrashReader())
  }

  private func flush() async {
    async let revocations: Void = manager.flushRevocations(connected: connected)
    async let reports: Void = reportSaved()
    _ = await (revocations, reports)
  }
}
