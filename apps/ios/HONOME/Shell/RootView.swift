import HONOMEShell
import SwiftUI

/// A window of the app: the tabs, or the launch screen when the development build is launched to
/// show it. Each window keeps its own place (ShellModel) and writes it to the
/// scene's storage, so that it comes back after the system ends the app in the background.
struct RootView: View {
  /// How the window starts. A window that starts on a pattern (the development build's `-route`)
  /// shows it, leaves the stored place alone, and does not move.
  let start: WindowStart
  @State private var model: ShellModel
  @Binding private var stored: Data?
  @Binding private var storedSettings: Data?
  @State private var restoredShell = false
  @State private var restoredSettings = false
  @Environment(\.scenePhase) private var scenePhase
  @State private var settingsPaths: [TabKey: [SettingsDestination]]
  let account: AppModel?
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  /// Makes a window.
  /// - Parameter start: How the window starts.
  init(
    start: WindowStart, account: AppModel? = nil,
    stored: Binding<Data?> = .constant(nil), storedSettings: Binding<Data?> = .constant(nil)
  ) {
    self.start = start
    self.account = account
    _stored = stored
    _storedSettings = storedSettings
    let shell = ShellModel(selectedTab: start.tab)
    if !start.isPattern, let data = stored.wrappedValue {
      shell.restore(from: data)
      _restoredShell = State(initialValue: true)
    }
    _model = State(initialValue: shell)
    if !start.isPattern, let data = storedSettings.wrappedValue,
      let paths = Self.decodeSettings(data)
    {
      _settingsPaths = State(initialValue: paths)
      _restoredSettings = State(initialValue: true)
    } else {
      _settingsPaths = State(initialValue: [.days: account?.settingsPath ?? []])
    }
  }

  var body: some View {
    MainTabs(model: model, account: account, settingsPaths: $settingsPaths)
      .onAppear(perform: restore)
      .onChange(of: stored) { restore() }
      .onChange(of: storedSettings) { restore() }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background, restoredShell { save() }
      }
      #if INTERNAL && targetEnvironment(simulator)
        .task(id: scenePhase) {
          guard scenePhase == .background, UITestAccount.active,
            ProcessInfo.processInfo.arguments.contains("-uiTestExitForRestoration")
          else { return }
          // Let scene storage settle, then exit without asking SpringBoard to discard the scene.
          do { try await Task.sleep(for: .seconds(2)) } catch { return }
          exit(0)
        }
      #endif
      .onChange(of: model.selectedTab) { save() }
      .onChange(of: model.paths) { old, new in
        // Navigation stacks can write their default empty paths during the first layout.
        if old.filter({ !$0.value.isEmpty }) != new.filter({ !$0.value.isEmpty }) { save() }
      }
      .onChange(of: account?.generation) {
        guard !start.isPattern else { return }
        save()
        restoredSettings = true
        storedSettings = try? JSONEncoder().encode(settingsPaths)
      }
      .onChange(of: settingsPaths) {
        if !start.isPattern {
          restoredSettings = true
          storedSettings = try? JSONEncoder().encode(settingsPaths)
        }
      }
      .onChange(of: horizontalSizeClass, initial: true) { old, new in
        if old == .compact && new == .regular {
          DuoUnfoldLayout.refreshTabs()
        }
      }
  }

  /// Takes back the place the window was in, unless it starts on a pattern.
  private func restore() {
    guard !start.isPattern else { return }
    if !restoredShell, let stored {
      restoredShell = true
      model.restore(from: stored)
    }
    if !restoredSettings, let storedSettings,
      let paths = Self.decodeSettings(storedSettings)
    {
      restoredSettings = true
      settingsPaths = paths
    }
  }

  private static func decodeSettings(_ data: Data) -> [TabKey: [SettingsDestination]]? {
    let decoder = JSONDecoder()
    if let paths = try? decoder.decode([TabKey: [SettingsDestination]].self, from: data) {
      return paths
    }
    return (try? decoder.decode([SettingsDestination].self, from: data)).map { [.days: $0] }
  }

  /// Writes the place to the scene's storage, unless the window started on a pattern.
  private func save() {
    guard !start.isPattern else { return }
    restoredShell = true
    stored = model.encoded()
  }
}

#Preview("As the window opens") {
  RootView(start: .asLeft)
}
