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
  @SceneStorage private var stored: Data?
  @SceneStorage private var storedSettings: Data?
  @State private var settingsPath: [SettingsDestination]
  let account: AppModel?
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  /// Makes a window.
  /// - Parameter start: How the window starts.
  init(start: WindowStart, account: AppModel? = nil, generation: Int = 0) {
    self.start = start
    self.account = account
    _stored = SceneStorage("shell.\(generation)")
    _storedSettings = SceneStorage("settings.\(generation)")
    _settingsPath = State(initialValue: account?.settingsPath ?? [])
    _model = State(initialValue: ShellModel(selectedTab: start.tab))
  }

  var body: some View {
    Group {
      if start.screen == .launchScreen {
        LaunchScreen()
      } else {
        MainTabs(model: model, account: account, settingsPath: $settingsPath)
      }
    }
    .environment(\.showsPaperGrain, start.showsGrain)
    .transaction { transaction in
      if start.isPattern { transaction.disablesAnimations = true }
    }
    .onAppear(perform: restore)
    .onChange(of: model.selectedTab) { save() }
    .onChange(of: model.paths) { save() }
    .onChange(of: settingsPath) {
      if !start.isPattern { storedSettings = try? JSONEncoder().encode(settingsPath) }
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
    if let stored { model.restore(from: stored) }
    if let storedSettings,
      let path = try? JSONDecoder().decode([SettingsDestination].self, from: storedSettings)
    {
      settingsPath = path
    }
  }

  /// Writes the place to the scene's storage, unless the window started on a pattern.
  private func save() {
    guard !start.isPattern else { return }
    stored = model.encoded()
  }
}

#Preview("As the window opens") {
  RootView(start: .asLeft)
}
