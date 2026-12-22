import SwiftUI

/// HONOME (ほのめ): the record of what one eats and drinks, one item at a time.
@main
struct HONOMEApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  /// Takes MetricKit's reports from the first moment of the app, so that a build that ends
  /// before its first screen still hands over the report on the next opening.
  @Environment(\.scenePhase) private var scenePhase
  private let account: AccountServices?
  private let diagnostics: DiagnosticReceiver

  init() {
    let account = LaunchOptions.start.isPattern ? nil : AccountServices()
    self.account = account
    diagnostics = DiagnosticReceiver(store: AppFiles.diagnostics) { [weak account] in
      await account?.reportSaved()
    }
    BuildRecorder.recordOpening()
    if LaunchOptions.start.isPattern {
      // A pattern opened for a screenshot settles at once (docs/tech/ios.md).
      UIView.setAnimationsEnabled(false)
    }
  }

  var body: some Scene {
    WindowGroup {
      RootView(start: LaunchOptions.start)
        .task(id: scenePhase) {
          if scenePhase == .active { await account?.activate() }
        }
    }
  }
}
