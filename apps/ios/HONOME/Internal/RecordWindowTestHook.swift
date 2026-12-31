#if INTERNAL && targetEnvironment(simulator)
  import HONOMEShell
  import HONOMEStore
  import SwiftUI
  import os

  /// Opens and selects independent scenes only for the authenticated simulator fixture.
  @MainActor @Observable
  final class RecordWindowTestHook {
    private static var windows: [RecordWindowTestHook] = []
    private static var auxiliaryWindow: UIWindow?
    private static let logger = Logger(subsystem: "HONOME", category: "RecordWindowFixture")

    private struct RecorderRef {
      weak var value: RecordFlow?
    }

    private static var recorders: [RecorderRef] = []
    private var liveCount: Int?
    private var registeredCount: Int?
    private var closedAuxiliaryWindow = false
    private var integrationProbe: String?
    private var alternateIdentity: UUID?
    private(set) var number: Int?
    private(set) var failsProtection = false
    private(set) var selected = true
    private(set) var fixturePhase: ScenePhase?
    private weak var window: UIWindow?

    /// Binds the test address to the actual system window rather than the view's layout.
    func connect(_ window: UIWindow?) {
      guard Self.enabled, self.window == nil, let window else { return }
      self.window = window
      Self.windows.removeAll { $0.window == nil }
      Self.windows.append(self)
      number = Self.windows.count
      if Self.auxiliaryWindow === window { Self.select(index: 1) }
    }

    /// Lets a real camera attempt fail without affecting the other scene or its storage.
    func checkProtection() throws {
      if failsProtection { throw RecordStoreError.unavailable }
    }

    /// Observes lifetime without introducing another owner for the recorder.
    func track(_ flow: RecordFlow) {
      guard Self.enabled else { return }
      Self.recorders.removeAll { $0.value == nil }
      Self.recorders.append(.init(value: flow))
    }

    /// Listens in the first scene so an event can create only one additional scene.
    func listen(model: AppModel, start: WindowStart) async {
      guard Self.enabled, number == 1, let fixture = RecordSyncUITestFixture.current else { return }
      for await command in fixture.events([
        "open-window", "first-window", "second-window", "fail-first", "fail-second",
        "allow-first", "allow-second", "close-second", "count-recorders", "other-account",
        "original-account", "probe-integration",
      ]) {
        switch command {
        case "open-window":
          openSecondWindow(model: model, start: start)
        case "first-window", "second-window":
          Self.select(index: command == "first-window" ? 0 : 1)
        case "count-recorders":
          Self.recorders.removeAll { $0.value == nil }
          let registered = model.recordWindows.fixtureRecorderCounts
          registeredCount = registered.open + registered.closing
          liveCount = Self.recorders.count
        case "other-account":
          let identity = UUID()
          RecordSyncUITestFixture.alternateIdentity = identity
          alternateIdentity = identity
        case "original-account":
          RecordSyncUITestFixture.alternateIdentity = nil
          alternateIdentity = nil
        case "probe-integration":
          if let storage = await model.openRecordStorage(),
            let status = try? await storage.syncStatus()
          {
            let files = FileManager.default.enumerator(
              at: fixture.folder.appending(path: "record-files"), includingPropertiesForKeys: nil)
            let originals = (files?.allObjects as? [URL] ?? []).filter {
              $0.pathExtension == "original"
            }.map(\.lastPathComponent).sorted()
            integrationProbe =
              ([
                String(status.totalCount), status.hasDraft ? "1" : "0",
                String(status.otherPhonePhotoCount), String(originals.count),
              ] + originals).joined(separator: ":")
          }
        case "close-second":
          if let auxiliary = Self.auxiliaryWindow {
            Self.closeAuxiliaryWindow(auxiliary)
          } else if let session = Self.windows.dropFirst().first?.window?.windowScene?.session {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { error in
              Self.logger.error(
                "Scene destruction rejected: \(error.localizedDescription, privacy: .public)")
            }
          } else {
            Self.logger.error("No scene session to destroy")
          }
        default:
          let index = command.hasSuffix("first") ? 0 : 1
          Self.windows.dropFirst(index).first?.failsProtection = command.hasPrefix("fail")
        }
      }
    }

    /// Makes the ready state and identity queryable without drawing test controls.
    @ViewBuilder var indicator: some View {
      if selected, closedAuxiliaryWindow {
        UITestSignal("tests.recordWindowClosed")
          .allowsHitTesting(false)
      }
      if selected, let liveCount, let registeredCount {
        UITestSignal("tests.liveRecorders", String(liveCount), String(registeredCount))
          .allowsHitTesting(false)
      }
      if selected, let number {
        UITestSignal("tests.recordWindow", String(number), failsProtection ? "1" : "0")
          .allowsHitTesting(false)
        if let integrationProbe {
          UITestSignal("tests.recordIntegration", integrationProbe).allowsHitTesting(false)
        }
        if let identity = alternateIdentity {
          UITestSignal("tests.alternateIdentity", identity.uuidString).allowsHitTesting(false)
        }
      }
    }

    /// Uses a UIKit window for tests that must close it, since Duo 27.2 rejects scene destruction.
    private func openSecondWindow(model: AppModel, start: WindowStart) {
      guard Self.windows.count == 1 else { return }
      let needsClosableWindow = ProcessInfo.processInfo.arguments.contains(
        "-record-sync-close-window")
      if UIApplication.shared.supportsMultipleScenes && !needsClosableWindow {
        UIApplication.shared.activateSceneSession(for: .init(role: .windowApplication)) { _ in
          self.openAuxiliaryWindow(model: model, start: start)
        }
      } else {
        openAuxiliaryWindow(model: model, start: start)
      }
    }

    /// Hosts a second independent recording surface without hiding or replacing the first one.
    private func openAuxiliaryWindow(model: AppModel, start: WindowStart) {
      guard Self.auxiliaryWindow == nil, let scene = window?.windowScene else { return }
      closedAuxiliaryWindow = false
      let auxiliary = UIWindow(windowScene: scene)
      Self.auxiliaryWindow = auxiliary
      auxiliary.rootViewController = UIHostingController(
        rootView: AnyView(AccountRootView(model: model, start: start)))
      auxiliary.makeKeyAndVisible()
    }

    /// Unmounts the SwiftUI scene before releasing the test window from UIKit.
    private static func closeAuxiliaryWindow(_ auxiliary: UIWindow) {
      guard let host = auxiliary.rootViewController as? UIHostingController<AnyView> else { return }
      select(index: 0)
      host.rootView = AnyView(
        Color.clear.onAppear { [weak auxiliary] in
          Task { @MainActor in
            guard let auxiliary, auxiliaryWindow === auxiliary else { return }
            auxiliary.isHidden = true
            auxiliary.rootViewController = nil
            auxiliaryWindow = nil
            windows.removeAll { $0.window === auxiliary }
            windows.first?.fixturePhase = nil
            windows.first?.window?.windowLevel = .normal
            windows.first?.closedAuxiliaryWindow = true
          }
        })
    }

    /// Activates the selected scene, or raises its UIKit window.
    private static func select(index: Int) {
      guard let target = windows.dropFirst(index).first?.window else { return }
      if auxiliaryWindow != nil {
        for hook in windows {
          let selected = hook.window === target
          hook.selected = selected
          hook.fixturePhase = selected ? .active : .background
          hook.window?.windowLevel = selected ? .normal + 1 : .normal
        }
        target.makeKey()
      } else if let session = target.windowScene?.session {
        UIApplication.shared.activateSceneSession(for: .init(session: session))
      }
    }

    private static var enabled: Bool {
      RecordSyncUITestFixture.current != nil
        && ProcessInfo.processInfo.arguments.contains("-record-sync-windows")
    }
  }

  extension EnvironmentValues {
    @Entry var recordWindowTest: RecordWindowTestHook?
  }
#endif
