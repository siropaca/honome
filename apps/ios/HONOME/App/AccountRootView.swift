import HONOMEAPI
import HONOMEDesign
import HONOMEShell
import SwiftUI

struct AccountRootView: View {
  let model: AppModel
  let start: WindowStart
  @State private var showingReauthentication: Bool
  @State private var presentationWindow = AccountWindow()
  #if INTERNAL && targetEnvironment(simulator)
    @State private var windowTest = RecordWindowTestHook()
  #endif
  @SceneStorage("account.window.place") private var windowPlace: Data?
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(model: AppModel, start: WindowStart) {
    self.model = model
    self.start = start
    _showingReauthentication = State(initialValue: model.isPattern && model.isSessionExpired)
  }

  var body: some View {
    ZStack {
      content
        .environment(\.reauthenticationPresented, showsExpiredPage)
        .allowsHitTesting(!isUpdating && !showsExpiredPage)
        .overlay {
          if showsExpiredPage {
            ExpiredPage(model: model, close: closeReauthentication)
              .background { PaperBackground().ignoresSafeArea() }
              .transition(.opacity)
          }
        }
      if case .update(let channel, let url) = model.phase {
        #if INTERNAL
          UpdatePage(
            channel: model.testingChannel ?? channel, updateURL: url, version: model.version
          )
          .zIndex(2)
        #else
          UpdatePage(channel: channel, updateURL: url, version: model.version).zIndex(2)
        #endif
      }
    }
    .background {
      AccountWindowReader { window in
        presentationWindow.window = window
        #if INTERNAL && targetEnvironment(simulator)
          windowTest.connect(window)
        #endif
      }
    }
    .environment(\.accountWindow, presentationWindow)
    .environment(\.recordQuestionAccount, model)
    .environment(\.openReauthentication, openReauthentication)
    .onChange(of: model.isSessionExpired) { _, expired in
      if !expired { showingReauthentication = false }
    }
    #if INTERNAL && targetEnvironment(simulator)
      .environment(\.recordWindowTest, windowTest)
      .transformEnvironment(\.scenePhase) { [phase = windowTest.fixturePhase] value in
        if let phase { value = phase }
      }
      .task(id: windowTest.number) { await windowTest.listen(model: model, start: start) }
      .overlay(alignment: .topLeading) { windowTest.indicator }
      .overlay(alignment: .topLeading) {
        if model.isSessionExpired, !showsExpiredPage,
          (UITestAccount.active
            && ProcessInfo.processInfo.arguments.contains("-uiTestReauthenticationEntry"))
            || RecordSyncUITestFixture.current != nil
        {
          AccountFixtureReauthenticationButton(open: openReauthentication)
        }
      }
    #endif
    .environment(\.showsPaperGrain, start.showsGrain)
    .transaction { if start.isPattern { $0.disablesAnimations = true } }
    .onChange(of: horizontalSizeClass, initial: true) { _, _ in Orientation.update() }
    .onChange(of: verticalSizeClass, initial: true) { _, _ in Orientation.update() }
    .developerScreen(shownAtLaunch: start.showsDeveloperScreen, model: model)
    .marksPatternShown(when: isAccountPatternReady)
    .overlay(alignment: .bottomLeading) {
      #if targetEnvironment(simulator)
        if UITestAccount.active { UITestNetworkIndicator() }
      #endif
    }
    .overlay(alignment: .bottomTrailing) {
      #if INTERNAL && targetEnvironment(simulator)
        if RecordSyncUITestFixture.current != nil {
          RecordFixtureConnectivity(model: model)
        }
      #endif
      #if targetEnvironment(simulator)
        if UITestAccount.active
          && ProcessInfo.processInfo.arguments.contains("-uiTestBackgroundExit")
        {
          UITestSignal("tests.pid", "\(getpid())")
            .allowsHitTesting(false)
        }
      #endif
    }
  }

  private var showsExpiredPage: Bool { model.isSessionExpired && showingReauthentication }

  private func openReauthentication() {
    guard model.isSessionExpired, !isUpdating else { return }
    withAnimation(reduceMotion ? nil : .easeOut(duration: RecordMotionView.fade)) {
      showingReauthentication = true
    }
  }

  private func closeReauthentication() {
    model.cancelReauthentication(from: presentationWindow.window)
    withAnimation(reduceMotion ? nil : .easeOut(duration: RecordMotionView.fade)) {
      showingReauthentication = false
    }
  }

  /// A record pattern and the sign-in page signal for themselves once their pictures are in.
  private var isAccountPatternReady: Bool {
    #if INTERNAL
      if LaunchOptions.writePattern != nil || LaunchOptions.pickPattern != nil { return false }
    #endif
    return LaunchOptions.recordPattern == nil && LaunchOptions.stagedDays == nil
      && (model.underlying != .welcome || isUpdating)
  }

  @ViewBuilder
  private var content: some View {
    #if INTERNAL
      if let part = LaunchOptions.parts {
        PartsPage(start: part)
      } else if let name = LaunchOptions.writePattern {
        WritePatternPage(name: name)
      } else if let name = LaunchOptions.pickPattern {
        PickPatternPage(name: name)
      } else if let fixture = LaunchOptions.stagedDays {
        DaysPatternPage(stage: fixture.stage, path: fixture.path)
      } else if let pattern = LaunchOptions.dishPattern {
        DishPatternPage(pattern: pattern)
      } else if let pattern = LaunchOptions.recordPattern {
        if pattern.rawValue.hasPrefix("/days/") {
          DaysPatternPage(pattern: pattern)
        } else {
          RecordPatternPage(pattern: pattern)
        }
      } else {
        accountContent
      }
    #else
      accountContent
    #endif
  }

  @ViewBuilder
  private var accountContent: some View {
    if model.launchStorageIssue == .insufficientSpace {
      VStack(spacing: Tokens.Space.space5) {
        Text(.daysStorageTitle).textStyle(Tokens.Typography.title)
        Text(.daysStorageBody).textStyle(Tokens.Typography.body)
        WideButton(title: Text(.cameraRetry), kind: .quiet) { Task { await model.activate() } }
          .accessibilityIdentifier("launch.storage.retry")
      }
      .multilineTextAlignment(.center)
      .foregroundStyle(.ink)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background { PaperBackground().ignoresSafeArea() }
    } else if start.screen == .launchScreen {
      LaunchScreen()
    } else {
      switch model.underlying {
      case .launching, .update: LaunchScreen()
      case .welcome:
        if let welcome = model.welcome {
          WelcomePage(model: model, welcome: welcome, covered: isUpdating)
        }
      case .tabs:
        RootView(
          start: start, account: model,
          stored: windowBinding("shell", generation: model.generation),
          storedSettings: windowBinding("settings", generation: model.generation)
        )
        .id(model.windowGeneration)
      }
    }
  }

  /// The OS scene storage exists from the first launch frame. Its place keys are scoped to
  /// the signed-in generation, so a later account never takes back an earlier one's window.
  private func windowBinding(_ kind: String, generation: Int) -> Binding<Data?> {
    #if targetEnvironment(simulator)
      if UITestAccount.freshWindow { return .constant(nil) }
    #endif
    let suffix = ".\(generation)"
    let key = kind + suffix
    return Binding {
      places()[key]
    } set: { value in
      var current = places().filter { $0.key.hasSuffix(suffix) }
      current[key] = value
      windowPlace = try? JSONEncoder().encode(current)
    }
  }

  private func places() -> [String: Data] {
    guard let windowPlace else { return [:] }
    return (try? JSONDecoder().decode([String: Data].self, from: windowPlace)) ?? [:]
  }

  private var isUpdating: Bool {
    if case .update = model.phase { true } else { false }
  }
}

#if INTERNAL && targetEnvironment(simulator)
  /// Reports both reachability and the authenticated session to the UI test runner.
  struct RecordFixtureConnectivity: View {
    let model: AppModel

    var body: some View {
      UITestSignal(
        "tests.recordConnectivity", model.recordsOnline ? "1" : "0",
        model.recordsCanSync ? "1" : "0"
      )
      .allowsHitTesting(false)
    }
  }
#endif

@MainActor
final class AccountWindow {
  weak var window: UIWindow?
}

extension EnvironmentValues {
  @Entry var accountWindow: AccountWindow?
  @Entry var recordQuestionAccount: AppModel?
  @Entry var reauthenticationPresented = false
  @Entry var openReauthentication: @MainActor () -> Void = {}
}

/// Supplies the window of the view initiating authentication, even in another scene.
private struct AccountWindowReader: UIViewRepresentable {
  let changed: (UIWindow?) -> Void

  final class Reader: UIView {
    var changed: ((UIWindow?) -> Void)?
    override func didMoveToWindow() {
      super.didMoveToWindow()
      Task { @MainActor [weak self] in
        guard let self else { return }
        changed?(window)
      }
    }
  }

  func makeUIView(context: Context) -> Reader {
    let reader = Reader()
    reader.isUserInteractionEnabled = false
    reader.changed = changed
    return reader
  }

  func updateUIView(_ view: Reader, context: Context) { view.changed = changed }
}

#if targetEnvironment(simulator)
  private struct UITestNetworkIndicator: View {
    var body: some View {
      TimelineView(.periodic(from: .now, by: 0.5)) { _ in
        UITestSignal(
          "tests.network", "\(UITestHTTPProtocol.blocked)", "\(UITestHTTPProtocol.served)"
        )
        .allowsHitTesting(false)
        if UITestGoogle.isWaiting {
          UITestSignal("tests.google.waiting").allowsHitTesting(false)
        }
      }
    }
  }
#endif

#if targetEnvironment(simulator)
  /// Carries fixture data in an identifier without adding product copy.
  struct UITestSignal: View {
    let identifier: String

    init(_ name: String, _ fields: String...) {
      identifier = ([name] + fields).joined(separator: ":")
    }

    var body: some View {
      Text(verbatim: identifier).foregroundStyle(.clear)
        .frame(width: 1, height: 1)
        .clipped()
        .accessibilityIdentifier(identifier)
    }
  }
#endif
