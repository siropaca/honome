import SwiftUI

/// HONOME (ほのめ): the record of what one eats and drinks, one item at a time.
@main
struct HONOMEApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  /// Takes MetricKit's reports from the first moment of the app, so that a build that ends
  /// before its first screen still hands over the report on the next opening.
  @Environment(\.scenePhase) private var scenePhase
  @State private var model: AppModel
  private let diagnostics: DiagnosticReceiver

  init() {
    let start = LaunchOptions.start
    let pattern = start.isPattern && !start.showsDeveloperScreen
    #if INTERNAL && targetEnvironment(simulator)
      let account = pattern || RecordTestStorage.id != nil ? nil : AccountServices()
    #else
      let account = pattern ? nil : AccountServices()
    #endif
    let route = pattern ? LaunchOptions.route : nil
    _model = State(initialValue: AppModel(services: account, route: route))
    diagnostics = DiagnosticReceiver(store: AppFiles.diagnostics) { [weak account] in
      await account?.reportSaved()
    }
    BuildRecorder.recordOpening()
    if pattern {
      // A pattern opened for a screenshot settles at once (docs/tech/ios.md).
      UIView.setAnimationsEnabled(false)
    }
  }

  var body: some Scene {
    WindowGroup {
      AccountRootView(model: model, start: LaunchOptions.start)
        .onChange(of: scenePhase, initial: true) { _, phase in
          model.updateRecordBandForeground(phase)
        }
        .task { model.observe() }
        .task(id: scenePhase) {
          if scenePhase == .active { await model.activate() }
        }
    }
  }
}
