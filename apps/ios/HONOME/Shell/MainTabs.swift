import HONOMEDesign
import HONOMEShell
import HONOMEStore
import SwiftUI

/// The four tabs and いまの食事の帯, as the OS draws them (docs/tech/ios.md "画面"): the
/// TabView's bar and its bottom accessory. The OS moves them into the side band of the iPhone
/// Duo, gives them their glass, and sizes them. The chosen tab takes the paper's gold.
struct MainTabs: View {
  @Bindable var model: ShellModel
  var account: AppModel?
  var patternStrip: AnyView?
  private let showsPatternSettings: Bool
  private let showsPatternMeal: Bool
  @Binding var settingsPath: [SettingsDestination]
  @Environment(\.horizontalSizeClass) private var widthClass
  @State private var wide = false
  @State private var recordClockChange = 0
  @State private var recordBand: RecordBandModel?
  @State private var recordFlow: RecordFlow?
  @State private var mealFlow: RecordMealFlow?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase

  init(
    model: ShellModel, account: AppModel? = nil,
    settingsPath: Binding<[SettingsDestination]> = .constant([]),
    patternStrip: AnyView? = nil, showsPatternSettings: Bool = false, showsPatternMeal: Bool = false
  ) {
    self.model = model
    self.account = account
    self.patternStrip = patternStrip
    self.showsPatternSettings = showsPatternSettings
    self.showsPatternMeal = showsPatternMeal
    self._settingsPath = settingsPath
  }

  var body: some View {
    TabView(selection: $model.selectedTab) {
      ForEach(TabKey.allCases, id: \.self) { tab in
        Tab(value: tab) {
          if tab == .days, let account {
            NavigationStack(path: $settingsPath) {
              TabHomePage(
                tab: tab, openSettings: mealFillsBook ? nil : { settingsPath.append(.settings) }
              )
              .navigationDestination(for: SettingsDestination.self) { destination in
                AccountSettings(model: account, path: $settingsPath, destination: destination)
              }
            }
          } else {
            NavigationStack(path: model.path(of: tab)) {
              TabHomePage(
                tab: tab,
                openSettings: showsPatternSettings && tab == .days && !mealFillsBook ? {} : nil)
            }
          }
        } label: {
          TabLabel(tab: tab)
        }
      }
    }
    .tint(.gold)
    .onGeometryChange(for: Bool.self) {
      $0.size.width > $0.size.height
    } action: {
      wide = $0
    }
    .tabViewBottomAccessory(isEnabled: showsStrip) {
      if let patternStrip {
        patternStrip
      } else {
        NowStrip(
          email: account?.noticeEmail, created: account?.signInCreated ?? false,
          records: recordBand,
          openMeal: openMeal
        )
      }
    }
    .task(id: account?.generation) {
      guard let storage = await account?.openRecordStorage(), !Task.isCancelled else { return }
      let band = RecordBandModel(storage: storage)
      #if INTERNAL && targetEnvironment(simulator)
        let flow = RecordFlow(
          band: band, resolver: BundledRecordRegions.shared, fixed: DeveloperCamera.fixture())
      #else
        let flow = RecordFlow(band: band, resolver: BundledRecordRegions.shared)
      #endif
      flow.online = account?.recordsOnline ?? true
      flow.reduceMotion = reduceMotion
      mealFlow = nil
      recordBand = band
      recordFlow = flow
      flow.setScene(scenePhase)
      await flow.recover()
    }
    .onChange(of: scenePhase) { _, phase in recordFlow?.setScene(phase) }
    .onChange(of: account?.recordsOnline) { _, value in recordFlow?.online = value ?? true }
    .onChange(of: reduceMotion) { _, value in recordFlow?.reduceMotion = value }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
    ) { _ in
      recordClockChange += 1
    }
    .accessibilityHidden(mealFlow != nil)
    .fullScreenCover(
      isPresented: Binding(
        get: { recordFlow?.showingCamera ?? false },
        set: { recordFlow?.showingCamera = $0 }),
      onDismiss: { recordFlow?.cameraDismissed() }
    ) {
      if let recordFlow, let camera = recordFlow.camera {
        RecordCameraPage(flow: recordFlow, model: camera)
      }
    }
    .overlay {
      if let mealFlow {
        RecordMealPage(
          model: mealFlow, online: recordFlow?.online ?? true,
          close: { self.mealFlow = nil },
          add: {
            self.mealFlow = nil
            Task { await recordFlow?.openCamera() }
          })
      }
      if let recordFlow { RecordFlightLayer(flow: recordFlow) }
    }
    .statusBarHidden(mealFlow?.shownPhoto != nil)
    .task(id: observationKey) {
      guard scenePhase == .active, let recordBand else { return }
      await recordBand.observe(online: account?.recordsOnline ?? true)
    }
  }

  /// Opens the exact meal whose caption was tapped on the strip.
  private func openMeal(_ snapshot: RecordSnapshot) {
    guard let meal = snapshot.meal, let recordBand, let recordFlow else { return }
    recordBand.clearNotice()
    mealFlow = RecordMealFlow(
      meal: meal, snapshot: snapshot, band: recordBand, roll: recordFlow.rollFlow,
      resolver: BundledRecordRegions.shared)
  }

  /// Reissues the band observation when its storage, foreground or connection changes.
  private var observationKey: BandObservationKey {
    BandObservationKey(
      storage: recordBand.map { ObjectIdentifier($0) },
      active: scenePhase == .active, online: account?.recordsOnline ?? true,
      clock: recordClockChange)
  }

  private struct BandObservationKey: Equatable {
    let storage: ObjectIdentifier?
    let active: Bool
    let online: Bool
    let clock: Int
  }

  private var mealFillsBook: Bool {
    wide && widthClass == .regular && (mealFlow != nil || showsPatternMeal)
  }

  private var showsStrip: Bool {
    !mealFillsBook
      && !(wide && widthClass == .regular && model.selectedTab == .days && !settingsPath.isEmpty)
  }
}

/// A tab's symbol, and its name, which is read out (docs/ux/navigation.md "タブ"). The bar shows
/// the symbols alone, except at the accessibility text sizes: there the OS's long press would
/// show a symbol alone without its name, so the names stand under the symbols instead.
struct TabLabel: View {
  let tab: TabKey
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    if dynamicTypeSize.isAccessibilitySize {
      label
    } else {
      label.labelStyle(.iconOnly)
    }
  }

  private var label: some View {
    Label {
      Text(tab.name)
    } icon: {
      Image(tabSymbol: tab.symbol)
    }
  }
}

extension TabKey {
  /// The tab's name, read out and shown under the symbol at the accessibility text sizes.
  var name: LocalizedStringResource {
    switch self {
    case .days: .tabsDays
    case .library: .tabsLibrary
    case .friends: .tabsFriends
    case .search: .tabsSearch
    }
  }

  /// The title of the tab's first page.
  var pageTitle: LocalizedStringResource {
    switch self {
    case .days: .titlesDays
    case .library: .titlesLibrary
    case .friends: .titlesFriends
    case .search: .titlesSearch
    }
  }

  /// The tab's symbol: 時計, 本の棚, 2 人, 虫めがね (packages/design icons.ts).
  var symbol: CustomSymbol {
    switch self {
    case .days: .tabDays
    case .library: .tabLibrary
    case .friends: .tabFriends
    case .search: .tabSearch
    }
  }
}

extension Image {
  /// A custom symbol as the tab bar takes it: an image at the Light weight. The bar sizes it
  /// (18pt, large scale), and draws it in its own colors.
  /// - Parameter symbol: The symbol.
  init(tabSymbol symbol: CustomSymbol) {
    let light = UIImage.SymbolConfiguration(weight: .light)
    if let image = UIImage(named: symbol.rawValue, in: .main, with: light) {
      self.init(uiImage: image)
    } else {
      self.init(symbol)
    }
  }
}

#Preview("The tabs") {
  MainTabs(model: ShellModel())
}

#Preview("The tabs, at an accessibility text size") {
  MainTabs(model: ShellModel(selectedTab: .friends))
    .dynamicTypeSize(.accessibility3)
}
