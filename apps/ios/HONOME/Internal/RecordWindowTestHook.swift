#if INTERNAL && targetEnvironment(simulator)
  import HONOMEShell
  import HONOMEStore
  import SwiftUI

  /// Opens and selects independent scenes only for the authenticated simulator fixture.
  @MainActor @Observable
  final class RecordWindowTestHook {
    private static var windows: [RecordWindowTestHook] = []
    private static var auxiliaryWindow: UIWindow?

    private struct RecorderRef {
      weak var value: RecordFlow?
    }

    private static var recorders: [RecorderRef] = []
    private var liveCount: Int?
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
        "original-account",
      ]) {
        switch command {
        case "open-window":
          openSecondWindow(model: model, start: start)
        case "first-window", "second-window":
          Self.select(index: command == "first-window" ? 0 : 1)
        case "count-recorders":
          Self.recorders.removeAll { $0.value == nil }
          liveCount = Self.recorders.count
        case "other-account":
          RecordSyncUITestFixture.alternateIdentity = UUID()
        case "original-account":
          RecordSyncUITestFixture.alternateIdentity = nil
        case "close-second":
          if let auxiliary = Self.auxiliaryWindow {
            Self.select(index: 0)
            auxiliary.isHidden = true
            auxiliary.rootViewController = nil
            Self.auxiliaryWindow = nil
            Self.windows.removeAll { $0.window === auxiliary }
            fixturePhase = nil
            window?.windowLevel = .normal
          } else if let session = Self.windows.dropFirst().first?.window?.windowScene?.session {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
          }
        default:
          let index = command.hasSuffix("first") ? 0 : 1
          Self.windows.dropFirst(index).first?.failsProtection = command.hasPrefix("fail")
        }
      }
    }

    /// Makes the ready state and identity queryable without drawing test controls.
    @ViewBuilder var indicator: some View {
      if selected, let liveCount {
        Color.clear.frame(width: 1, height: 1)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: String(liveCount)))
          .accessibilityIdentifier("tests.liveRecorders")
          .allowsHitTesting(false)
      }
      if selected, let number {
        Color.clear.frame(width: 1, height: 1)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: String(number)))
          .accessibilityValue(Text(verbatim: failsProtection ? "1" : "0"))
          .accessibilityIdentifier("tests.recordWindow")
          .allowsHitTesting(false)
      }
    }

    /// Opens a separate UIKit window on simulator models without multiple scene sessions.
    private func openSecondWindow(model: AppModel, start: WindowStart) {
      guard Self.windows.count == 1 else { return }
      if UIApplication.shared.supportsMultipleScenes {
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
      let auxiliary = UIWindow(windowScene: scene)
      Self.auxiliaryWindow = auxiliary
      auxiliary.rootViewController = UIHostingController(
        rootView: AccountRootView(model: model, start: start))
      auxiliary.makeKeyAndVisible()
    }

    /// Activates the selected scene, or raises its UIKit window and keeps the covered tree unreadable.
    private static func select(index: Int) {
      guard let target = windows.dropFirst(index).first?.window else { return }
      if auxiliaryWindow != nil {
        for hook in windows {
          let selected = hook.window === target
          hook.selected = selected
          hook.fixturePhase = selected ? .active : .background
          hook.window?.windowLevel = selected ? .normal + 1 : .normal
          hook.window?.accessibilityElementsHidden = !selected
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
