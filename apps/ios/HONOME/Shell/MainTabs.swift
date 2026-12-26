import HONOMEAccount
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
  @State private var coverFlow: RecordFlow?
  @State private var recordWorker: RecordSync?
  @State private var mealFlow: RecordMealFlow?
  #if INTERNAL && targetEnvironment(simulator)
    @Environment(\.recordWindowTest) private var windowTest
    @State private var evictedOriginal = false
    @State private var probedOriginal = false
  #endif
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
            let navigation = NavigationStack(path: $settingsPath) {
              TabHomePage(
                tab: tab, openSettings: mealFillsBook ? nil : { settingsPath.append(.settings) }
              )
              .navigationDestination(for: SettingsDestination.self) { destination in
                AccountSettings(model: account, path: $settingsPath, destination: destination)
              }
            }
            navigation.excludingMealBackground(mealFlow != nil)
          } else {
            let navigation = NavigationStack(path: model.path(of: tab)) {
              TabHomePage(
                tab: tab,
                openSettings: showsPatternSettings && tab == .days && !mealFillsBook ? {} : nil)
            }
            navigation.excludingMealBackground(mealFlow != nil)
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
        .excludingMealBackground(mealFlow != nil)
      }
    }
    .task(id: surfaceKey) {
      let surface = surfaceKey
      guard surface.admitted else {
        recordFlow = nil
        recordBand = nil
        mealFlow = nil
        recordWorker = nil
        return
      }
      guard let account, let storage = await account.openRecordStorage(), !Task.isCancelled
      else { return }
      #if INTERNAL && targetEnvironment(simulator)
        if RecordSyncUITestFixture.current?.zeroOriginalBudget == true {
          await storage.useEmptySimulatorOriginalBudget()
        }
      #endif
      let worker = await account.openRecordSync()
      guard !Task.isCancelled, account.generation == surface.generation, account.phase == .tabs
      else { return }
      let band = RecordBandModel(storage: storage, thumbnails: account.thumbnailsForRecords())
      let windows = account.recordWindows
      let recoverDrafts: @MainActor () async throws -> [RecordDraft] = {
        try await windows.recoverDrafts(in: storage, for: band)
      }
      band.usage = worker?.usage
      let generation = account.generation
      band.onSaved = { [weak account] _, execution in
        guard let account else {
          execution.end()
          return
        }
        await account.recordWasSaved(generation: generation, execution: execution)
      }
      recordWorker = worker
      #if INTERNAL && targetEnvironment(simulator)
        let windowTest = self.windowTest
        let flow = RecordFlow(
          band: band, resolver: BundledRecordRegions.shared, fixed: DeveloperCamera.fixture(),
          recoverDrafts: recoverDrafts,
          before: { operation in
            if operation == .protect { try windowTest?.checkProtection() }
          })
        windowTest?.track(flow)
      #else
        let flow = RecordFlow(
          band: band, resolver: BundledRecordRegions.shared, recoverDrafts: recoverDrafts)
      #endif
      flow.online = account.recordsOnline
      flow.reduceMotion = reduceMotion
      mealFlow = nil
      recordBand = band
      recordFlow = flow
      windows.attach(flow)
      windows.update(flow, foreground: scenePhase != .background, photos: [])
      defer { windows.detach(flow) }
      flow.setScene(scenePhase)
      let lifetime = AsyncStream<Void>.makeStream()
      defer { lifetime.continuation.finish() }
      for await _ in lifetime.stream {}
    }
    .task(
      id: ForegroundRecovery(
        flow: recordFlow.map(ObjectIdentifier.init), active: scenePhase == .active)
    ) {
      if scenePhase == .active, let recordFlow {
        account?.recordWindows.update(recordFlow, foreground: true, photos: visibility.photos)
        if !recordFlow.active, presentedCameraFlow === recordFlow {
          recordFlow.setScene(scenePhase)
        }
        await recordFlow.recover()
      }
    }
    .task(id: syncReady) {
      if syncReady { await observeRecordSync() }
    }
    .onChange(of: visibility, initial: true) { _, next in
      guard let recordFlow else { return }
      account?.recordWindows.update(
        recordFlow, foreground: next.foreground, photos: next.photos)
    }
    #if INTERNAL && targetEnvironment(simulator)
      .task {
        guard let fixture = RecordSyncUITestFixture.current else { return }
        for await event in fixture.events([
          "dismiss-camera", "trim-originals", "probe-eviction", "probe-original",
        ]) {
          switch event {
          case "dismiss-camera":
            presentedCameraFlow?.showingCamera = false
          case "trim-originals", "probe-eviction":
            if fixture.zeroOriginalBudget, let band = recordBand,
              let photo = band.snapshot?.meal?.items.first?.photoID
            {
              evictedOriginal =
                (try? await band.storage.simulatorOriginalWasEvicted(
                  photoID: photo, sweep: event == "trim-originals")) == true
            }
          default:
            if fixture.zeroOriginalBudget, let band = recordBand,
              let photo = band.snapshot?.meal?.items.first?.photoID
            {
              probedOriginal = (try? await band.storage.syncOriginalURL(photoID: photo)) != nil
            }
          }
        }
      }
    #endif
    .task(id: account?.recordConnection) {
      guard !Task.isCancelled, let connection = account?.recordConnection else { return }
      recordFlow?.online = connection.online
      await recordWorker?.updateNetwork(online: connection.online, interface: connection.interface)
    }
    .task(id: scenePhase) {
      presentedCameraFlow?.setScene(scenePhase)
    }
    .task(id: presentedCameraFlow.map(ObjectIdentifier.init)) {
      presentedCameraFlow?.setScene(scenePhase)
    }
    .onChange(of: reduceMotion) { _, value in recordFlow?.reduceMotion = value }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
    ) { _ in
      recordClockChange += 1
    }
    .accessibilityHidden(mealFlow != nil)
    .background(RecordTabAccessibility(excluded: mealFlow != nil))
    .fullScreenCover(
      isPresented: Binding(
        get: { presentedCameraFlow?.showingCamera ?? false },
        set: { presentedCameraFlow?.showingCamera = $0 }),
      onDismiss: {
        let dismissed = coverFlow
        coverFlow = nil
        dismissed?.cameraDismissed()
      }
    ) {
      if let recordFlow = presentedCameraFlow, let camera = recordFlow.camera {
        RecordCameraPage(flow: recordFlow, model: camera, borrowed: recordFlow !== self.recordFlow)
          .onAppear { coverFlow = recordFlow }
          #if INTERNAL && targetEnvironment(simulator)
            .overlay(alignment: .topLeading) { windowTest?.indicator }
          #endif
          .overlay(alignment: .bottomLeading) {
            #if INTERNAL && targetEnvironment(simulator)
              if let account, RecordSyncUITestFixture.current != nil {
                RecordFixtureConnectivity(model: account)
                if RecordSyncUITestFixture.current?.zeroOriginalBudget == true {
                  Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: evictedOriginal ? "1" : "0"))
                    .accessibilityIdentifier("tests.evictedOriginal")
                    .allowsHitTesting(false)
                    .onDisappear { evictedOriginal = false }
                }
              }
            #endif
          }
      }
    }
    .overlay {
      if let mealFlow {
        RecordMealPage(
          model: mealFlow, online: recordFlow?.online ?? true, clockChange: recordClockChange,
          close: { self.mealFlow = nil },
          add: {
            self.mealFlow = nil
            Task { await recordFlow?.openCamera() }
          })
      }
      if let recordFlow { RecordFlightLayer(flow: recordFlow) }
    }
    #if INTERNAL && targetEnvironment(simulator)
      .overlay(alignment: .bottomLeading) {
        if RecordSyncUITestFixture.current?.zeroOriginalBudget == true {
          Color.clear.frame(width: 1, height: 1)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: probedOriginal ? "1" : "0"))
          .accessibilityIdentifier("tests.originalPresent")
          .allowsHitTesting(false)
        }
      }
    #endif
    .statusBarHidden(mealFlow?.shownPhoto != nil)
    .task(id: observationKey) {
      guard scenePhase == .active, let recordBand else { return }
      await recordBand.observe(online: account?.recordsOnline ?? true)
    }
  }

  /// Opens the exact meal whose caption was tapped on the strip.
  private func openMeal(_ snapshot: RecordSnapshot) {
    guard let meal = snapshot.meal, let recordBand else { return }
    recordBand.clearNotice()
    mealFlow = RecordMealFlow(
      meal: meal, snapshot: snapshot, band: recordBand,
      resolver: BundledRecordRegions.shared)
    Task { await recordWorker?.wake(.sheetOpened) }
  }

  private var syncReady: Bool {
    recordFlow?.recoveryReady == true && account?.recordsCanSync == true
  }

  /// Presents a borrowed exposure only in the window that currently hosts its cover.
  private var presentedCameraFlow: RecordFlow? {
    guard let recordFlow else { return nil }
    guard let account else { return recordFlow }
    return account.recordWindows.cameraPresenter(for: recordFlow)
  }

  private struct ForegroundRecovery: Equatable {
    let flow: ObjectIdentifier?
    let active: Bool
  }

  private struct VisibleOriginals: Equatable {
    let foreground: Bool
    let owner: ObjectIdentifier?
    let photos: Set<UUID>
  }

  private var visibility: VisibleOriginals {
    let foreground = scenePhase != .background
    let photos: Set<UUID>
    if !foreground || presentedCameraFlow?.showingCamera == true {
      photos = []
    } else {
      photos = mealFlow?.visiblePhotos ?? recordBand?.visiblePhotos ?? []
    }
    return .init(
      foreground: foreground, owner: recordFlow.map(ObjectIdentifier.init), photos: photos)
  }

  private struct SurfaceKey: Equatable {
    let generation: Int?
    let admitted: Bool
  }

  private var surfaceKey: SurfaceKey {
    .init(generation: account?.generation, admitted: account?.phase == .tabs || account == nil)
  }

  /// Starts communication after recovery and binds both observations to this window's lifetime.
  private func observeRecordSync() async {
    guard let account, let band = recordBand else { return }
    let worker: RecordSync?
    if let recordWorker { worker = recordWorker } else { worker = await account.openRecordSync() }
    guard let worker, !Task.isCancelled else { return }
    recordWorker = worker
    band.usage = worker.usage
    band.receivingInitialRecords = true
    band.cancelTransfers = { ids in Task { await worker.cancelTransfers(ids) } }
    defer {
      band.cancelTransfers = nil
      if recordWorker === worker { recordWorker = nil }
    }
    await account.startRecordSync(worker, storage: band.storage)
    if mealFlow != nil { await worker.wake(.sheetOpened) }
    async let receipts: Void = observeReceipts(band)
    async let removals: Void = invalidateRemovedPrints(band)
    _ = await (receipts, removals)
  }

  /// Invalidates cached prints when this or another device removes a photo.
  private func invalidateRemovedPrints(_ band: RecordBandModel) async {
    var seen: Set<UUID> = []
    do {
      for try await photos in try await band.storage.observeRemovedRecordPhotos() {
        guard !Task.isCancelled else { return }
        for photo in photos.subtracting(seen) { await band.thumbnails.remove(photoID: photo) }
        seen = photos
      }
    } catch {}
  }

  /// Shows initial receipt progress from the authenticated store.
  private func observeReceipts(_ band: RecordBandModel) async {
    do {
      for try await status in try await band.storage.observeSyncStatus() {
        guard !Task.isCancelled else { return }
        band.receivingInitialRecords = status.restoring
      }
    } catch {}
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

extension View {
  /// Replaces a covered SwiftUI subtree's accessibility representation in place.
  @ViewBuilder
  func excludingMealBackground(_ excluded: Bool) -> some View {
    if excluded {
      accessibilityRepresentation { Color.clear.accessibilityHidden(true) }
    } else {
      self
    }
  }
}

/// Excludes the native tabs under the meal without moving the visible bar.
private struct RecordTabAccessibility: UIViewRepresentable {
  let excluded: Bool

  /// Inserts a noninteractive reader scoped to the current window.
  func makeUIView(context: Context) -> Reader {
    let reader = Reader()
    reader.isUserInteractionEnabled = false
    return reader
  }

  /// Updates accessibility after the tab controller is in the window.
  func updateUIView(_ view: Reader, context: Context) {
    view.update(excluded: excluded)
  }

  final class Reader: UIView {
    private var excludesTabs = false
    private weak var excludedView: UITabBar?
    private var originalElements: [Any]?
    private var originalHidden = false

    /// Updates the native tab scope when the reader is attached or removed.
    override func didMoveToWindow() {
      super.didMoveToWindow()
      update(excluded: excludesTabs)
    }

    /// Overrides the system tab container only for the duration of the overlay.
    func update(excluded: Bool) {
      excludesTabs = excluded
      let tabBar = excluded ? window?.rootViewController.flatMap(findTabs(in:))?.tabBar : nil
      if excludedView !== tabBar {
        excludedView?.accessibilityElements = originalElements
        excludedView?.accessibilityElementsHidden = originalHidden
        originalElements = tabBar?.accessibilityElements
        originalHidden = tabBar?.accessibilityElementsHidden ?? false
        excludedView = tabBar
      }
      tabBar?.accessibilityElements = []
      tabBar?.accessibilityElementsHidden = true
    }

    /// Finds the controller for the actual TabView in this window.
    private func findTabs(in controller: UIViewController) -> UITabBarController? {
      if let tabs = controller as? UITabBarController { return tabs }
      return controller.children.lazy.compactMap(findTabs(in:)).first
    }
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
