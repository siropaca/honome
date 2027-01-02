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
  private let daysContent: DaysContent?
  private let daysImage: DaysImage
  private let daysActions: DaysReviewActions
  private let daysInitialViewer: String?
  private let daysCommand: DaysNavigationCommand?
  private let daysCommandTab: TabKey
  private let daysCovered: Bool
  private let daysPageAbove: Bool
  private let patternNotice: AppNotice?
  var syncSettings: RecordSyncSettings?
  var syncNoticeAction: ((RecordSyncPresentation.Notice.Destination) -> Void)?
  var syncSignInAvailable: Bool
  @Environment(\.openReauthentication) private var openReauthentication
  @Environment(\.reauthenticationPresented) private var reauthenticationPresented
  @Environment(\.openURL) private var openURL
  @State private var partialUpdate = false
  @State private var muteRequest: RecordSyncScreen.MuteRequest?
  /// The dish to take apart from its menu, asked about before it changes.
  @State private var separation: (meal: UUID, members: [UUID], confirmation: ArrangeConfirmation)?
  @State private var confirmsSeparation = false
  private let showsPatternSettings: Bool
  private let showsPatternMeal: Bool
  private let pausesNotices: Bool
  @Binding var settingsPaths: [TabKey: [SettingsDestination]]
  @State private var signOutPrompt: RecordSignOutPrompt?
  @Environment(\.horizontalSizeClass) private var widthClass
  @State private var wide = false
  @State private var daysReselections = 0
  @State private var accessoryTop: CGFloat?
  @State private var accessoryAdd: CGPoint?
  @State private var daysShowingReview = false
  @State private var daysRailBack = false
  @State private var daysReviewKey: String?
  @State private var tabRegions = CameraRegions()
  @State private var tabSize = CGSize.zero
  @State private var reviewCommands: [TabKey: DaysNavigationCommand] = [:]
  @State private var recordClockChange = 0
  @State private var recordBand: RecordBandModel?
  @State private var recordFlow: RecordFlow?
  @State private var writeFlow: RecordWriteFlow?
  @State private var writeCover = false
  @State private var writeEntry: UUID?
  @State private var writeReview: (tab: TabKey, command: DaysNavigationCommand)?
  private let onWriteSaved: (RecordWriteCompletion) -> Void
  @State private var coverFlow: RecordFlow?
  @State private var recordWorker: RecordSync?
  @State private var mealFlow: RecordMealFlow?
  @State private var reviewPlace: RecordMealFlow?
  @State private var arrangement: RecordArrangementEntry?
  @State private var arrangementDestination: ArrangementDestination?
  @State private var lastArrangementNoticeID: UUID?
  @State private var mealEntryRequest: UUID?
  @State private var reviewRemoval = RecordReviewRemoval()
  @State private var dishWindow: RecordDishWindow?
  @State private var daysLive: DaysLive?
  @State private var liveReviewCommand: DaysNavigationCommand?
  @State private var reviewPlaces = ReviewPlaces()
  #if INTERNAL && targetEnvironment(simulator)
    @Environment(\.recordWindowTest) private var windowTest
    @State private var recoveryTest = RecordRecoveryTestHook()
    @State private var evictedOriginal = false
    @State private var probedOriginal = false
  #endif
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase

  init(
    model: ShellModel, account: AppModel? = nil,
    settingsPaths: Binding<[TabKey: [SettingsDestination]]> = .constant([:]),
    patternStrip: AnyView? = nil, patternNotice: AppNotice? = nil,
    showsPatternSettings: Bool = false, showsPatternMeal: Bool = false,
    pausesNotices: Bool = false, daysContent: DaysContent? = nil,
    daysImage: @escaping DaysImage = { _, _ in nil },
    daysActions: DaysReviewActions = .init(), daysInitialViewer: String? = nil,
    daysCommand: DaysNavigationCommand? = nil, daysCommandTab: TabKey = .days,
    daysCovered: Bool = false, daysPageAbove: Bool = false,
    syncSettings: RecordSyncSettings? = nil,
    syncNoticeAction: ((RecordSyncPresentation.Notice.Destination) -> Void)? = nil,
    syncSignInAvailable: Bool = false,
    onWriteSaved: @escaping (RecordWriteCompletion) -> Void = { _ in }
  ) {
    self.model = model
    self.account = account
    self.patternStrip = patternStrip
    self.daysContent = daysContent
    self.daysImage = daysImage
    self.daysActions = daysActions
    self.daysInitialViewer = daysInitialViewer
    self.daysCommand = daysCommand
    self.daysCommandTab = daysCommandTab
    self.daysCovered = daysCovered
    self.daysPageAbove = daysPageAbove
    self.syncSettings = syncSettings
    self.syncNoticeAction = syncNoticeAction
    self.syncSignInAvailable = syncSignInAvailable
    self.onWriteSaved = onWriteSaved
    self.patternNotice = patternNotice
    self.showsPatternSettings = showsPatternSettings
    self.showsPatternMeal = showsPatternMeal
    self.pausesNotices = pausesNotices
    self._settingsPaths = settingsPaths
    self._signOutPrompt = State(initialValue: account?.patternSignOutPrompt)
  }

  private var tabShell: some View {
    TabView(selection: tabSelection) {
      ForEach(TabKey.allCases, id: \.self) { tab in
        Tab(value: tab) {
          if tab == .days {
            daysTab
          } else if let account {
            NavigationStack(path: settingsPath(for: tab)) {
              TabHomePage(
                tab: tab, openSettings: daysSettingsInBand ? nil : settingsEntry(for: tab),
                settingsStays: settingsStays, band: daysSettingsInBand
              )
              .navigationDestination(item: reviewBinding(for: tab)) { reviewPage($0, tab: tab) }
              .navigationDestination(for: SettingsDestination.self) { destination in
                AccountSettings(
                  model: account, path: settingsPath(for: tab), destination: destination,
                  book: hasBookLayout, band: daysSettingsInBand, askSignOut: askSignOut,
                  sync: settingsSyncSection
                )
                .background { if daysSettingsInBand { SwipeBackWithoutBar() } }
                .toolbarVisibility(daysSettingsInBand ? .hidden : .automatic, for: .navigationBar)
              }
            }
          } else {
            NavigationStack(path: model.path(of: tab)) {
              TabHomePage(
                tab: tab, openSettings: daysSettingsInBand ? nil : settingsEntry(for: tab),
                settingsStays: settingsStays, band: daysSettingsInBand
              )
              .navigationDestination(item: reviewBinding(for: tab)) { reviewPage($0, tab: tab) }
            }
          }
        } label: {
          TabLabel(tab: tab)
        }
        .accessibilityIdentifier("tab.\(tab.rawValue)")
      }
    }
    .onChange(of: model.selectedTab) { _, tab in
      guard daysContent == nil else { return }
      let meal =
        tab == .days
        ? (arrangementDestination?.commandID == nil ? daysReviewKey : liveReviewCommand?.mealID)
          .flatMap(UUID.init(uuidString:))
        : reviewCommands[tab].flatMap {
          UUID(uuidString: $0.mealID)
        }
      daysLive?.setReview(meal, explicit: false)
    }
    .onChange(of: daysCommand) { _, command in
      if let command, daysCommandTab != .days { reviewCommands[daysCommandTab] = command }
    }
    .tabBarMinimizeBehavior(.never)
    .onGeometryChange(for: CGSize.self) {
      $0.size
    } action: {
      wide = $0.width > $0.height
      tabSize = $0
    }
    .background {
      CameraRegionReader { tabRegions = $0 }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
    .tabViewBottomAccessory(isEnabled: showsStrip) {
      Group {
        if let patternStrip {
          patternStrip
        } else {
          NowStrip(
            records: recordBand, openMeal: openMeal,
            recordingWays: stripRecordingWays,
            historyLoading: daysLive?.content.state == .loading,
            example: model.selectedTab == .days
              ? daysLive?.content.example?.first?.meals.first : nil,
            questionUncovered: questionUncovered)
        }
      }
      .onPreferenceChange(StripAddCenter.self) { point in
        Task { @MainActor in accessoryAdd = point }
      }
      .onGeometryChange(for: CGFloat.self) {
        $0.frame(in: .global).minY
      } action: { top in
        accessoryTop = top
      }
    }
  }

  private var recordTabs: some View {
    let recovery = RecordWindowFlows.ForegroundRecovery(
      flow: recordFlow, presenter: presentedCameraFlow, active: scenePhase == .active)
    return tabShell.task(id: surfaceKey) {
      let surface = surfaceKey
      guard surface.admitted else {
        clearRecordSurface()
        return
      }
      guard let account, let storage = await account.openRecordStorage(), !Task.isCancelled
      else { return }
      #if INTERNAL && targetEnvironment(simulator)
        if RecordSyncUITestFixture.current?.zeroOriginalBudget == true {
          await storage.useEmptySimulatorOriginalBudget()
        }
      #endif
      guard !Task.isCancelled, account.generation == surface.generation, account.underlying == .tabs
      else { return }
      let band = RecordBandModel(storage: storage, thumbnails: account.thumbnailsForRecords())
      let windows = account.recordWindows
      let recoverDrafts: @MainActor () async throws -> [RecordDraft] = {
        try await windows.recoverDrafts(in: storage, for: band)
      }
      let generation = account.generation
      band.onSaved = { [weak account] _, execution in
        guard let account else {
          execution.end()
          return
        }
        await account.recordWasSaved(generation: generation, execution: execution)
      }
      #if INTERNAL && targetEnvironment(simulator)
        let windowTest = self.windowTest
        let recoveryTest = self.recoveryTest
        let flow = RecordFlow(
          band: band, resolver: BundledRecordRegions.shared, fixed: DeveloperCamera.fixture(),
          recoverDrafts: recoverDrafts,
          before: { operation in
            if operation == .protect { try windowTest?.checkProtection() }
            if operation == .resumeLocation { try await recoveryTest.waitDuringRecovery() }
            if operation == .commit,
              ProcessInfo.processInfo.arguments.contains("-record-test-delay-save")
            {
              try await Task.sleep(for: .seconds(3))
            }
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
      daysLive = DaysLive(band: band, online: account.syncDisplayOnline)
      applyPhotoDelay()
      applySyncAvailability()
      recordFlow = flow
      windows.attach(flow)
      let writer = RecordWriteFlow(band: band, windows: windows, owner: flow)
      writeFlow = writer
      let dishes = RecordDishWindow(
        band: band, worker: nil, windows: windows,
        owner: flow, failSave: Self.failsFixtureDishSave)
      dishWindow = dishes
      windows.attachEditing(
        .init(
          busy: { dishes.isBusy || writer.isBusy },
          checkpoint: {
            await dishes.checkpoint()
            await writer.checkpoint()
          },
          park: {
            guard await writer.park() else { return false }
            return await dishes.prepare()
          },
          parkForRescue: {
            guard await writer.park() else { return false }
            return await dishes.prepare(forRescue: true)
          }), to: flow)
      windows.update(flow, foreground: scenePhase != .background, photos: [])
      defer {
        windows.detach(flow)
        if recordFlow === flow { clearRecordSurface() }
      }
      flow.setScene(scenePhase)
      let lifetime = AsyncStream<Void>.makeStream()
      defer { lifetime.continuation.finish() }
      for await _ in lifetime.stream {}
    }
    .task(id: recovery) {
      guard recovery.canRecover, !Task.isCancelled, let recordFlow else { return }
      account?.recordWindows.update(recordFlow, foreground: true, photos: visibility.photos)
      guard presentedCameraFlow === recordFlow else { return }
      if !recordFlow.active { recordFlow.setScene(.active) }
      await recordFlow.recover()
    }
    .onChange(of: dishRecovery, initial: true) { _, request in
      guard request.ready, let window = dishWindow else { return }
      Task { [window] in
        await window.restore(load: daysLive?.loader, writer: writeFlow) { [weak window] in
          guard let window else { return false }
          return dishWindow === window && mayPresentRecoveredEdit
        }
      }
    }
    .background { DishCardPresentation(request: dishWindow?.card ?? dishWindow?.mealMemo.card) }
    .task(id: syncReady ? recordBand.map(ObjectIdentifier.init) : nil) {
      if syncReady { await observeRecordSync() }
    }
    .task(id: recordBand.map(ObjectIdentifier.init)) {
      if let recordBand { await invalidateRemovedPrints(recordBand) }
    }
  }

  private func clearRecordSurface() {
    recordFlow = nil
    writeFlow = nil
    writeEntry = nil
    writeReview = nil
    recordBand = nil
    mealFlow = nil
    reviewPlace = nil
    arrangement = nil
    arrangementDestination = nil
    lastArrangementNoticeID = nil
    mealEntryRequest = nil
    reviewRemoval.clear()
    recordWorker = nil
    dishWindow = nil
    daysLive = nil
    daysReviewKey = nil
    liveReviewCommand = nil
    reviewPlaces.values = [:]
    if daysContent == nil { reviewCommands = [:] }
  }

  /// Carries the shared sync status into this window's list, strip and photo frames.
  private var syncedRecordTabs: some View {
    recordTabs
      .onChange(of: account?.syncScreen.status?.daysAvailability) { applySyncAvailability() }
      .onChange(of: account?.syncScreen.status?.restoring) { applySyncAvailability() }
      .onChange(of: account?.recordsCanSync) { applySyncAvailability() }
      .onChange(of: livePhotoDelay) { applyPhotoDelay() }
      .onChange(of: recordBand?.photoDelay) { daysLive?.refreshPhotoStates() }
  }

  private var accountTabs: some View {
    let live = daysLive
    let worker = recordWorker
    let active = scenePhase == .active
    let listVisible = daysListVisible
    return syncedRecordTabs.task(
      id: DaysObservationKey(
        band: live.map(ObjectIdentifier.init),
        worker: worker.map(ObjectIdentifier.init), active: active)
    ) {
      live?.setListVisible(listVisible)
      await live?.run(worker: worker, active: active)
    }
    .onChange(of: daysListVisible) { _, visible in daysLive?.setListVisible(visible) }
    .onChange(of: account?.syncDisplayOnline) { _, online in daysLive?.setOnline(online ?? true) }
    .onChange(of: daysLive?.content, initial: true) { reconcileReviewPlaces() }
    .onChange(of: recordBand?.receivingInitialRecords) { reconcileReviewPlaces() }
    .onReceive(
      NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(
        on: RunLoop.main)
    ) { _ in
      recordClockChange += 1
    }
    .onChange(of: recordClockChange) { _, _ in Task { await daysLive?.refreshClock() } }
    .onChange(of: recordBand?.snapshot?.band) { _, _ in Task { await daysLive?.refreshClock() } }
    .onChange(of: visibility, initial: true) { _, next in
      guard let recordFlow else { return }
      account?.recordWindows.update(
        recordFlow, foreground: next.foreground, photos: next.photos)
    }
    .onChange(of: mealFlow?.visiblePhotos, initial: true) { _, photos in
      daysLive?.setSheetPriority(photos ?? [])
    }
    .onChange(of: dishWindow?.previewPriority, initial: true) { _, photos in
      daysLive?.setCardPreviewPriority(photos ?? [])
    }
    .onChange(of: recordBand?.visiblePhotos, initial: true) { _, photos in
      daysLive?.setStripPriority(photos ?? [])
    }
    #if INTERNAL && targetEnvironment(simulator)
      .task { await runPhotoFixture() }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background, let storage = recordBand?.storage {
          Task { await RecordTestStorage.receiveFixtureMerge(in: storage) }
        }
      }
    #endif
    .task(id: account?.recordConnection) {
      guard !Task.isCancelled, let connection = account?.recordConnection else { return }
      recordFlow?.online = connection.online
      await recordWorker?.updateNetwork(
        online: connection.online, interface: connection.interface, path: connection.path)
    }
    .task(id: scenePhase) {
      presentedCameraFlow?.setScene(scenePhase)
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background {
        dishWindow?.stopObservation()
        if let surface = dishWindow?.feelings.active?.surface, surface.entry == .review {
          dishWindow?.feelings.leave(on: surface)
        }
      }
      if phase == .active {
        dishWindow?.resumeObservation()
        writeFlow?.refreshMeal()
      }
    }
    .task(id: presentedCameraFlow.map(ObjectIdentifier.init)) {
      presentedCameraFlow?.setScene(scenePhase)
    }
    .onChange(of: reduceMotion) { _, value in recordFlow?.reduceMotion = value }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
        .receive(on: RunLoop.main)
    ) { _ in
      recordClockChange += 1
    }
  }

  #if INTERNAL && targetEnvironment(simulator)
    private func runPhotoFixture() async {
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

  var body: some View {
    accountTabs
      .onChange(of: writeFlow?.saved) { _, saved in
        if saved?.completion.landing == .band { startWrittenFlight() }
      }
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
          RecordCameraPage(
            flow: recordFlow, model: camera, borrowed: recordFlow !== self.recordFlow
          )
          .opacity(recordFlow.fadingSavedCamera ? 0 : 1)
          .animation(.easeOut(duration: RecordMotionView.fade), value: recordFlow.fadingSavedCamera)
          .presentationBackground(.clear)
          .onAppear { coverFlow = recordFlow }
          #if INTERNAL && targetEnvironment(simulator)
            .overlay(alignment: .topLeading) { windowTest?.indicator }
          #endif
          .overlay(alignment: .bottomLeading) {
            #if INTERNAL && targetEnvironment(simulator)
              if let account, RecordSyncUITestFixture.current != nil {
                RecordFixtureConnectivity(model: account)
                if RecordSyncUITestFixture.current?.zeroOriginalBudget == true {
                  UITestSignal("tests.evictedOriginal", evictedOriginal ? "1" : "0")
                    .allowsHitTesting(false)
                    .onDisappear { evictedOriginal = false }
                }
              }
            #endif
          }
        }
      }
      .fullScreenCover(
        isPresented: Binding(get: { writeFlow?.showing == true }, set: { _ in }),
        onDismiss: finishWriting
      ) {
        if let writeFlow {
          RecordWritePresentation(flow: writeFlow)
            .opacity(writeFlow.fadingSavedPage ? 0 : 1)
            .animation(.easeOut(duration: RecordMotionView.fade), value: writeFlow.fadingSavedPage)
            .presentationBackground(.clear)
            .interactiveDismissDisabled()
            .onAppear { writeCover = true }
        }
      }
      .noticeAlert(
        Text(writeFlow?.problem ?? .dishFailed),
        isPresented: Binding(
          get: { writeFlow?.problem != nil && writeFlow?.showing != true && !writeCover },
          set: { if !$0 { writeFlow?.problem = nil } }),
        dismissRole: nil
      )
      .overlay {
        if daysSettingsInBand, !daysCovered, let back = railBack {
          GeometryReader { full in
            if let center = reviewRailCenter(in: full.size, row: railSettings == nil ? 0 : 1) {
              RoundGlassButton(icon: .back, action: back.go)
                .accessibilityIdentifier(back.identifier)
                .position(center)
            }
          }
          .ignoresSafeArea()
        }
        if daysSettingsInBand, !daysCovered, let settings = railSettings {
          GeometryReader { full in
            if let center = reviewRailCenter(in: full.size) {
              DaysSettingsButton(open: settings).position(center)
            }
          }
          .ignoresSafeArea()
        }
        railReviewMenu
        if let daysLive, let expanded = daysLive.expanded {
          RecordMealViewer(
            print: expanded.print, seed: nil, source: expanded.frame,
            returnFrame: expanded.returnFrame,
            removed: !daysLive.reviewLoading
              && daysLive.review?.dishes.contains(where: {
                UUID(uuidString: $0.id) == expanded.item
              }) != true,
            close: daysLive.closePhoto)
        }
        Color.clear.allowsHitTesting(false)
          .noticeAlert(
            item: reviewFeelingNotice, title: { Text($0.title) },
            message: { $0.note.map { Text($0) } })
        ZStack { liveReviewFeeling }
          .animation(FeelingPanel.fade, value: openReviewFeeling)
        if let recordBand {
          RecordReviewRemovalLayer(
            state: reviewRemoval, band: recordBand, online: recordFlow?.online ?? true)
        }
        if let mealFlow {
          RecordMealPage(
            model: mealFlow, online: recordFlow?.online ?? true, clockChange: recordClockChange,
            close: { self.mealFlow = nil },
            addWays: { sheetRecordingWays(mealFlow.id, origin: $0) },
            writing: writeEntry != nil || writeCover || writeFlow?.isBusy == true,
            dishes: dishWindow, openReview: openLiveReview,
            arrange: canArrange(
              mealFlow.id,
              hasSelection: mealFlow.meal.items.count > 1
                || mealFlow.meal.items.contains(where: \.isGrouped)
            ) ? { openArrangement(mealFlow.id) } : nil,
            arrangeDish: { openArrangement(mealFlow.id, dish: $0) },
            separateDish: { openArrangement(mealFlow.id, dish: $0, apart: true) })
        }
        if let reviewPlace {
          RecordReviewPlaceLayer(model: reviewPlace, online: recordFlow?.online ?? true) {
            self.reviewPlace = nil
          }
          .id(ObjectIdentifier(reviewPlace))
        }
        if let arrangement {
          ArrangeMeal(
            snapshot: arrangement.snapshot, start: arrangement.start,
            snapshotRevision: arrangement.revision,
            resultPlaced: arrangementDestination?.placed == true,
            commit: { _, operation in await commitArrangement(arrangement, operation) },
            close: closeArrangement)
        }
        if let account, let recordFlow {
          RecordDamagedPhotoAlert(
            windows: account.recordWindows, recorder: recordFlow,
            eligible: daysListVisible && questionUncovered && !reauthenticationPresented
              && !reviewRemoval.presenting)
        }
        if let recordFlow { RecordFlightLayer(flow: recordFlow) }

      }
      .overlay(alignment: .top) {
        TabNotice(
          account: account, band: recordBand, patternNotice: patternNotice,
          visible: scenePhase == .active && !reauthenticationPresented && !pausesNotices
            && !isShowingSettings && coverFlow == nil && !writeCover
            && dishWindow?.card == nil && dishWindow?.mealMemo.card == nil
            && presentedCameraFlow?.showingCamera != true
            && recordFlow?.rollFlow.askingPermission != true && mealFlow?.removal.presenting != true
            && !reviewRemoval.presenting
            && mealFlow?.problem == nil && signOutPrompt == nil
        )
      }
      #if INTERNAL && targetEnvironment(simulator)
        .overlay(alignment: .topLeading) { recoveryTest.indicator }
        .overlay(alignment: .bottomLeading) {
          if RecordSyncUITestFixture.current?.zeroOriginalBudget == true {
            UITestSignal("tests.originalPresent", probedOriginal ? "1" : "0")
            .allowsHitTesting(false)
          }
        }
      #endif
      .statusBarHidden(mealFlow?.shownPhoto != nil)
      .noticeAlert(
        Text(dishProblemTitle),
        isPresented: Binding(
          get: { dishWindow?.problem != nil || dishWindow?.mealMemo.problem != nil },
          set: {
            if !$0 {
              dishWindow?.problem = nil
              dishWindow?.mealMemo.problem = nil
            }
          }),
        message: dishProblemNote.map { Text($0) }, dismissRole: nil
      )
      .modifier(
        AccountSettingsAlerts(account: account, visible: isShowingSettings, prompt: $signOutPrompt)
      )
      .onChange(of: isShowingSettings) { _, shown in
        if !shown { signOutPrompt = nil }
      }
      .task(id: observationKey) {
        guard scenePhase == .active, let recordBand else { return }
        await recordBand.observe(online: account?.recordsOnline ?? true)
      }
      .allowsHitTesting(!partialUpdate)
      .overlay {
        if partialUpdate, let account {
          RecordPartialUpdate(
            close: { partialUpdate = false }, update: storeUpdateAction, version: account.version
          )
          .background { PaperBackground().ignoresSafeArea() }
        }
      }
      .confirmsArrangement(separation?.confirmation, isPresented: $confirmsSeparation) {
        separate($0)
      }
      .overlay {
        Color.clear.allowsHitTesting(false)
          .confirmAlert(
            Text(.syncElsewhereGoneAsk),
            isPresented: Binding(
              get: { muteRequest != nil }, set: { if !$0 { muteRequest = nil } }),
            presenting: muteRequest, message: { _ in Text(.syncElsewhereGoneNote) },
            cancelTitle: Text(.settingsCancel), confirmTitle: { _ in Text(.syncElsewhereGoneYes) },
            confirm: { request in Task { await account?.syncScreen.mute(request) } })
      }
  }

  private var reviewFeelingNotice: Binding<DishFeelingPanelModel.Notice?> {
    Binding(
      get: {
        guard scenePhase == .active, mealFlow == nil else { return nil }
        return dishWindow?.feelings.notice(for: .review)
      },
      set: {
        if $0 == nil, scenePhase == .active { dishWindow?.feelings.dismissFailure(on: .review) }
      }
    )
  }

  private final class ReviewPlaces {
    var values: [TabKey: DaysReviewBookmark] = [:]
  }

  /// Follows the meals open in the tabs to the meal or the dish they became part of.
  private func reconcileReviewPlaces() {
    guard daysContent == nil, let band = recordBand, !band.receivingInitialRecords,
      let live = daysLive, live.content.state != .unavailable, live.content.state != .loading
    else { return }
    let content = live.content
    var commands = reviewCommands
    for (tab, command) in reviewCommands where content.meal(id: command.mealID) == nil {
      let remembered = reviewPlaces.values[tab]
      let bookmark =
        remembered?.mealID == command.mealID
        ? remembered ?? command.bookmark
        : command.bookmark
      let destination = content.reviewDestination(bookmark)
      reviewPlaces.values[tab] = destination
      commands[tab] = destination.map {
        .init(mealID: $0.mealID, dishID: $0.dishID, kind: .restoring)
      }
    }
    guard commands != reviewCommands else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { reviewCommands = commands }
    let tab = model.selectedTab
    if tab != .days {
      live.setReview(commands[tab].flatMap { UUID(uuidString: $0.mealID) }, explicit: false)
    }
  }

  private var daysListVisible: Bool {
    model.selectedTab == .days && (hasBookLayout || !daysShowingReview)
      && mealFlow == nil && !isShowingSettings
  }

  private struct DaysObservationKey: Equatable {
    let band: ObjectIdentifier?
    let worker: ObjectIdentifier?
    let active: Bool
  }

  private func openLiveReview(_ meal: UUID) {
    mealFlow = nil
    let command = DaysNavigationCommand(mealID: meal.uuidString)
    let tab = model.selectedTab
    if tab == .days {
      liveReviewCommand = command
    } else {
      daysLive?.setReview(meal, explicit: true)
      reviewCommands[tab] = command
    }
  }

  private var liveReviewActions: DaysReviewActions {
    var action = DaysReviewActions()
    if let recordBand {
      action.removeDish = { [weak recordBand] meal, dish in
        guard let recordBand else { return }
        reviewRemoval.removeDish(dish, in: meal, band: recordBand)
      }
    }
    action.photo = { [weak daysLive] _, dish, frame, destination, selected in
      daysLive?.openPhoto(dish, frame: frame, returnFrame: destination, selected: selected)
    }
    action.edit = { [weak dishWindow] _, dish, field in
      guard let dishWindow, let item = UUID(uuidString: dish.id) else { return }
      let focus: RecordEditDraftPayload.Focus?
      switch field {
      case .name: focus = .name
      case .memo: focus = .memo
      case nil: focus = nil
      }
      Task { await dishWindow.open(item, focus: focus) }
    }
    action.memo = { [weak dishWindow, weak daysLive] meal, title in
      guard let dishWindow, !dishWindow.presentingEdit, let id = UUID(uuidString: meal.id)
      else { return }
      Task {
        await dishWindow.mealMemo.open(
          id,
          content: .init(
            title: title, place: meal.place, placeKind: meal.placeKind,
            photos: meal.dishes, load: daysLive?.loader))
      }
    }
    if let recordBand {
      let memo = action.memo
      let complete = !recordBand.receivingInitialRecords
      action.mealMenu = { meal in
        let id = UUID(uuidString: meal.id)
        let hasSelection =
          meal.dishes.count > 1
          || meal.dishes.contains(where: \.isGrouped)
        let show =
          id.map { canArrange($0, hasSelection: hasSelection, complete: complete) } ?? false
        return .init(
          add: id.map {
            let mealID = $0
            let current =
              recordBand.snapshot.map {
                $0.band == .current && $0.meal?.id == mealID
              } ?? meal.current
            return mealRecordingWays(mealID, current: current)
          },
          place: { if let id { openReviewPlace(id) } },
          memo: {
            let day = daysLive?.content.meal(id: meal.id)?.0.title ?? ""
            memo(meal, RecordWords.when(day: day, clock: meal.time, style: .review))
          },
          arrange: show ? { if let id { openArrangement(id) } } : nil,
          remove: { reviewRemoval.removeMeal(meal, band: recordBand) })
      }
      action.arrangeDish = { meal, dish in openDishArrangement(meal, dish: dish) }
      action.separateDish = { meal, dish in openDishArrangement(meal, dish: dish, apart: true) }
    }
    action.viewport = { [weak daysLive] in daysLive?.setReviewVisible($0) }
    action.feeling = { [weak daysLive, weak dishWindow] surface, _, dish, frame in
      guard let dishWindow, dishWindow.admitsEditing, let id = UUID(uuidString: dish.id)
      else { return }
      dishWindow.feelings.open(
        item: id, name: dish.name ?? "", actions: dishWindow.actions(surface: .reviewPhoto),
        surface: surface)
      daysLive?.setFeelingAnchor(frame, on: surface)
    }
    action.feelingItem = { [weak dishWindow] surface in
      guard let session = dishWindow?.feelings.active, session.surface == surface else {
        return nil
      }
      return session.item.uuidString
    }
    action.feelingSession = dishWindow?.feelings.active.map(ObjectIdentifier.init)
    action.feelingAnchor = { [weak daysLive] surface, frame in
      daysLive?.setFeelingAnchor(frame, on: surface)
    }
    action.closeFeeling = { [weak dishWindow] surface in dishWindow?.feelings.leave(on: surface) }
    action.retainFeelings = { [weak dishWindow] surface, items in
      dishWindow?.feelings.retainItems(Set(items.compactMap(UUID.init(uuidString:))), on: surface)
    }
    return action
  }

  private func canArrange(_ id: UUID, hasSelection: Bool, complete: Bool? = nil) -> Bool {
    if hasSelection { return true }
    guard let daysLive else { return false }
    let neighbors = daysLive.arrangementNeighbors(
      of: id, complete: complete ?? (recordBand?.receivingInitialRecords == false))
    return neighbors.previous != nil || neighbors.next != nil
  }

  private func openReviewPlace(_ id: UUID) {
    withMealEntry { band, stillOpen in
      let now = Date.now
      guard
        let snapshot = try? await band.storage.recordSnapshot(
          .init(
            nowMs: Int64(now.timeIntervalSince1970 * 1000),
            offsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60,
            online: recordFlow?.online ?? true, mealID: id)),
        let meal = snapshot.sheet, meal.id == id, stillOpen()
      else { return }
      let flow = RecordMealFlow(
        meal: meal, snapshot: snapshot, band: band, resolver: BundledRecordRegions.shared)
      flow.openPlace()
      reviewPlace = flow
    }
  }

  private func openDishArrangement(_ meal: DaysMeal, dish: DaysDish, apart: Bool = false) {
    guard let mealID = UUID(uuidString: meal.id), let dishID = UUID(uuidString: dish.id)
    else { return }
    openArrangement(mealID, dish: dishID, apart: apart)
  }

  /// Reopens the operation after clearing any previous arrangement notice.
  private func openArrangement(_ id: UUID, dish: UUID? = nil, apart: Bool = false) {
    withMealEntry { band, stillOpen in
      if let toast = band.toast, toast.id == lastArrangementNoticeID { band.dismissToast() }
      guard let entry = try? await readArrangement(id, dish: dish, band: band), stillOpen()
      else { return }
      if apart, let dish {
        guard
          let members = entry.source.items.first(where: { $0.id == dish })?.members.map(\.id),
          members.count > 1
        else { return }
        separation = (id, members, .apart(dish: dish, parts: members.count))
        confirmsSeparation = true
      } else {
        dishWindow?.feelings.leave()
        arrangement = entry
      }
    }
  }

  /// Takes the dish apart in place. Asks again when its members are no longer those it was asked for.
  private func separate(_ operation: ArrangeMealOperation) {
    guard let asked = separation, case .apart(let dish) = operation else { return }
    withMealEntry { band, stillOpen in
      guard let entry = try? await readArrangement(asked.meal, dish: dish, band: band), stillOpen(),
        let members = entry.source.items.first(where: { $0.id == dish })?.members.map(\.id),
        members.count > 1
      else { return }
      if members == asked.members {
        _ = await commitArrangement(entry, operation, inPlace: true)
      } else {
        separation = (asked.meal, members, .apart(dish: dish, parts: members.count))
        confirmsSeparation = true
      }
    }
  }

  private func readArrangement(
    _ id: UUID, dish: UUID? = nil, band: RecordBandModel,
    retry: (RecordArrangementSelectionChange, ArrangeMealOperation)? = nil
  ) async throws -> RecordArrangementEntry? {
    let source: RecordArrangementMeal
    if let opened = try await band.storage.mealSnapshot(id: id), opened.id == id {
      source = RecordArrangementMeal(opened)
    } else {
      guard retry != nil else { return nil }
      source = .init(id: id, items: [], place: .unknown)
    }
    let neighbors = daysLive?.arrangementNeighbors(
      of: id, complete: !band.receivingInitialRecords)
    var adjacent: [(ArrangeMealSnapshot.Neighbor.Side, RecordArrangementMeal)] = []
    for (side, neighbor) in [
      (ArrangeMealSnapshot.Neighbor.Side.before, neighbors?.previous),
      (.after, neighbors?.next),
    ] {
      if let neighbor, let read = try? await band.storage.mealSnapshot(id: neighbor),
        read.id == neighbor
      {
        adjacent.append((side, RecordArrangementMeal(read)))
      }
    }
    return .init(source: source, adjacent: adjacent, dish: dish, band: band, retry: retry)
  }

  private func withMealEntry(
    _ open: @escaping @MainActor (RecordBandModel, () -> Bool) async -> Void
  ) {
    guard let recordBand, mealEntryRequest == nil, reviewPlace == nil, arrangement == nil,
      !reviewRemoval.presenting, dishWindow?.presentingEdit != true,
      dishWindow?.mealMemo.presenting != true
    else { return }
    let token = UUID()
    let tab = model.selectedTab
    let sheet = mealFlow?.id
    mealEntryRequest = token
    Task {
      defer { if mealEntryRequest == token { mealEntryRequest = nil } }
      await open(recordBand) {
        mealEntryRequest == token && self.recordBand === recordBand
          && model.selectedTab == tab && mealFlow?.id == sheet
      }
    }
  }

  private struct ArrangementDestination {
    /// A superseded navigation closes the sheet in place and still shows the save notice.
    let commandID: UUID?
    let operation: ArrangeMealOperation
    let count: Int
    var placed = false
  }

  /// Saves the change and shows a notice after the destination has settled.
  private func commitArrangement(
    _ entry: RecordArrangementEntry, _ operation: ArrangeMealOperation, inPlace: Bool = false
  ) async -> Bool {
    guard let band = recordBand, let live = daysLive, let action = entry.action(for: operation),
      inPlace || arrangement?.revision == entry.revision
    else { return false }
    if let toast = band.toast, toast.id == lastArrangementNoticeID { band.dismissToast() }
    let worker = recordWorker
    let originalReview = live.reviewID
    do {
      let usage = await band.usage?.editUsageConsent()
      guard recordBand === band else { return false }
      let result = try await band.storage.commitArrangement(
        from: entry.source, action: action, atMs: RecordClock.milliseconds(), usage: usage)
      switch result {
      case .saved(let saved):
        await worker?.wake(.committed)
        let reviewedMeal = inPlace ? originalReview : saved.mealID
        let showDestination: Bool
        switch await live.refreshSavedRecord(mealID: reviewedMeal, replacing: originalReview) {
        case .loaded(let id):
          showDestination = live.reviewID == id
        case .superseded:
          showDestination = false
        case .failed:
          await live.refreshClock()
          showDestination = live.reviewID == originalReview
        }
        guard recordBand === band else { return true }
        if inPlace {
          showArrangementNotice(operation.notice(count: saved.itemCount), on: band)
        } else if !showDestination {
          arrangementDestination = .init(
            commandID: nil, operation: operation, count: saved.itemCount, placed: true)
        } else {
          let intended = DaysReviewBookmark(
            mealID: saved.mealID.uuidString,
            dishID: operation.opensHeading ? nil : saved.itemID.uuidString)
          let target = live.content.reviewDestination(intended) ?? intended
          let command = DaysNavigationCommand(
            mealID: target.mealID, dishID: target.dishID, kind: .savedRecord)
          if let id = UUID(uuidString: target.mealID), live.reviewID != id {
            live.setReview(id, explicit: false)
          }
          arrangementDestination = .init(
            commandID: command.id, operation: operation, count: saved.itemCount)
          liveReviewCommand = command
          settingsPath(for: .days).wrappedValue = []
          model.selectedTab = .days
        }
        return true
      case .chooseAgain(let change):
        await live.refreshClock()
        guard recordBand === band else { return false }
        if inPlace {
          showArrangementNotice(AppNotice(message: .dishFailed), on: band)
        } else if let updated = try await readArrangement(
          entry.source.id, band: band, retry: (change, operation)),
          arrangement?.revision == entry.revision
        {
          arrangement = updated
        }
      case .insufficientSpace, .operationTooLarge:
        if recordBand === band { showArrangementNotice(AppNotice(message: .dishFailed), on: band) }
      }
    } catch {
      if recordBand === band { showArrangementNotice(AppNotice(message: .dishFailed), on: band) }
    }
    return false
  }

  private func savedRecordPlaced(_ command: UUID) {
    if writeReview?.command.id == command {
      writeReview = nil
      if liveReviewCommand?.id == command { liveReviewCommand = nil }
      recordBand?.toast = RecordWords.writeAddedNotice(count: 1)
      return
    }
    guard arrangementDestination?.commandID == command, arrangementDestination?.placed == false
    else { return }
    mealFlow = nil
    arrangementDestination?.placed = true
  }

  private func closeArrangement() {
    if let result = arrangementDestination {
      if let band = recordBand {
        showArrangementNotice(result.operation.notice(count: result.count), on: band)
      }
      if let command = result.commandID, liveReviewCommand?.id == command {
        liveReviewCommand = nil
      }
    }
    arrangementDestination = nil
    arrangement = nil
  }

  /// Associates the notice with the next attempt to arrange a meal.
  private func showArrangementNotice(_ notice: AppNotice, on band: RecordBandModel) {
    lastArrangementNoticeID = notice.id
    band.toast = notice
  }

  private var openReviewFeeling: ObjectIdentifier? {
    guard let session = dishWindow?.feelings.active, session.surface?.entry == .review
    else { return nil }
    return ObjectIdentifier(session)
  }

  @ViewBuilder private var liveReviewFeeling: some View {
    if let dishWindow, let session = dishWindow.feelings.active,
      let surface = session.surface, surface.entry == .review,
      let line = daysLive?.feelingFrame(on: surface), mealFlow == nil
    {
      GeometryReader { geometry in
        let global = geometry.frame(in: .global)
        let band = hasBookLayout || daysSettingsInBand ? RailPlace.width : 0
        let usable = max(0, geometry.size.width - band)
        let pages = AccountSpread(contentWidth: usable, screenWidth: geometry.size.width)
        let page = CGRect(
          x: hasBookLayout ? pages.rightStart : 0, y: 0,
          width: hasBookLayout ? pages.right : usable, height: geometry.size.height)
        FeelingPanel(
          session: session, model: dishWindow.feelings,
          line: line.offsetBy(dx: -global.minX, dy: -global.minY),
          page: page, safeBottom: geometry.safeAreaInsets.bottom
        ) { _ in dishWindow.feelings.leave(on: surface) }
      }
      .ignoresSafeArea()
      .id(ObjectIdentifier(session))
      .transition(.opacity)
    }
  }

  private var questionUncovered: Bool {
    showsStrip && !isShowingSettings && scenePhase == .active
      && !daysCovered && !showsPatternMeal && mealFlow == nil
      && arrangement == nil && reviewPlace == nil
      && coverFlow == nil && !writeCover && writeFlow?.showing != true
      && presentedCameraFlow?.showingCamera != true
      && dishWindow?.presentingEdit != true && dishWindow?.mealMemo.presenting != true
      && dishWindow?.problem == nil && dishWindow?.mealMemo.problem == nil
      && dishWindow?.feelings.active == nil && daysLive?.expanded == nil
      && recordFlow?.rollFlow.askingPermission != true && signOutPrompt == nil
  }

  /// Opens the exact meal whose caption was tapped on the strip.
  private func openMeal(_ snapshot: RecordSnapshot) {
    guard let meal = snapshot.meal, let recordBand else { return }
    let opening = recordBand.takeMealOpening(for: meal.id)
    recordBand.clearSaveConfirmation()
    mealFlow = RecordMealFlow(
      meal: meal, snapshot: snapshot, band: recordBand,
      resolver: BundledRecordRegions.shared, questionOpening: opening)
    Task { await recordWorker?.wake(.sheetOpened) }
  }

  private func mealRecordingWays(_ meal: UUID, current: Bool) -> RecordWayRows {
    RecordWayRows(origin: current ? .currentMeal : .earlierMeal) { way in
      switch way {
      case .shoot: Task { await openCamera(fromReview: meal) }
      case .pick: break
      case .write: Task { await openWriting(addingTo: meal) }
      }
    }
  }

  /// The sheet has already left when the camera is chosen, so only its flow remains to be closed.
  private func sheetRecordingWays(_ meal: UUID, origin: RecordWayRows.Origin) -> RecordWayRows {
    RecordWayRows(origin: origin) { way in
      switch way {
      case .shoot:
        mealFlow = nil
        Task { await recordFlow?.openCamera() }
      case .pick: break
      case .write: Task { await openWriting(addingTo: meal, fromSheet: true) }
      }
    }
  }

  private var stripRecordingWays: RecordWayRows? {
    guard let recordFlow else { return nil }
    return RecordWayRows(origin: .strip) { way in
      switch way {
      case .shoot: Task { await recordFlow.openCamera() }
      case .pick: break
      case .write: Task { await openWriting() }
      }
    }
  }

  private func reviewIsOpen(_ meal: UUID, on tab: TabKey) -> Bool {
    let shown = tab == .days ? daysReviewKey : reviewCommands[tab]?.mealID
    return shown.flatMap(UUID.init(uuidString:)) == meal
  }

  /// Rechecks the current meal because the native menu can outlive the band state it opened with.
  private func openCamera(fromReview meal: UUID) async {
    let tab = model.selectedTab
    guard let flow = recordFlow, let band = recordBand, reviewIsOpen(meal, on: tab),
      writeEntry == nil, writeFlow?.isBusy == false, !writeCover, dishWindow?.isBusy == false
    else { return }
    let now = Date.now
    let snapshot = try? await band.storage.recordSnapshot(
      .init(
        nowMs: RecordClock.milliseconds(now),
        offsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60, online: flow.online))
    guard snapshot?.band == .current, snapshot?.meal?.id == meal, recordFlow === flow,
      model.selectedTab == tab, reviewIsOpen(meal, on: tab), writeEntry == nil,
      writeFlow?.isBusy == false, !writeCover, dishWindow?.isBusy == false
    else { return }
    await flow.openCamera()
  }

  /// Holds the entry through recovery and rechecks the surface after every suspended read.
  private func openWriting(addingTo mealID: UUID? = nil, fromSheet: Bool = false) async {
    let openedAt = Date.now
    guard let recordFlow, let writeFlow, writeEntry == nil, dishWindow?.isBusy == false
    else { return }
    let entry = UUID()
    let tab = model.selectedTab
    let sheet = fromSheet ? mealFlow : nil
    writeEntry = entry
    defer { if writeEntry == entry { writeEntry = nil } }

    func canPresent() -> Bool {
      guard writeEntry == entry, self.recordFlow === recordFlow, model.selectedTab == tab,
        mayPresentRecoveredEdit, dishWindow?.isBusy == false
      else { return false }
      guard let mealID else { return mealFlow == nil }
      if fromSheet {
        return sheet?.id == mealID && sheet?.closed == false && mealFlow === sheet
      }
      return mealFlow == nil && reviewIsOpen(mealID, on: tab)
    }

    if !recordFlow.recoveryReady { await recordFlow.recover() }
    guard canPresent() else { return }
    await writeFlow.open(addingTo: mealID, at: openedAt, canPresent: canPresent)
  }

  /// Uses the fading cover's last measured square while the accessory comes back into view.
  private func startWrittenFlight() {
    guard let flow = recordFlow, let saved = writeFlow?.takeSaved() else { return }
    let result = saved.completion
    if !flow.reduceMotion { flow.band.inFlight.insert(result.itemID) }
    onWriteSaved(result)
    Task { await landWrittenDish(result, from: saved.origin, flow: flow) }
  }

  /// Reveals additions after the cover has released the underlying review or sheet.
  private func finishWriting() {
    writeCover = false
    guard let flow = recordFlow, let saved = writeFlow?.saved else { return }
    if saved.completion.landing == .band {
      startWrittenFlight()
      return
    }
    guard let result = writeFlow?.takeSaved()?.completion else { return }
    onWriteSaved(result)
    if result.landing == .meal {
      mealFlow = nil
      let tab = model.selectedTab
      Task { await showWrittenDish(result, tab: tab, flow: flow) }
    } else {
      flow.band.toast = AppNotice(message: .stripKept, timed: true)
    }
  }

  private func landWrittenDish(
    _ result: RecordWriteCompletion, from origin: CGRect, flow: RecordFlow
  )
    async
  {
    let now = Date.now
    let snapshot = try? await flow.band.storage.recordSnapshot(
      .init(
        nowMs: RecordClock.milliseconds(now),
        offsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60, online: flow.online))
    guard recordFlow === flow, snapshot?.meal?.id == result.mealID,
      snapshot?.meal?.items.contains(where: { $0.id == result.itemID }) == true
    else {
      flow.band.inFlight.remove(result.itemID)
      if recordFlow === flow { flow.band.toast = AppNotice(message: .stripKept, timed: true) }
      return
    }
    flow.band.keptPlaceChanged = result.bandChanged
    flow.flyPrint(.slip(name: result.name), id: result.itemID, from: origin) {
      flow.band.inFlight.remove(result.itemID)
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
      flow.band.say(.kept)
    }
  }

  private func showWrittenDish(_ result: RecordWriteCompletion, tab: TabKey, flow: RecordFlow)
    async
  {
    guard let live = daysLive else { return }
    let refresh = await live.refreshSavedRecord(mealID: result.mealID, replacing: live.reviewID)
    guard recordFlow === flow else { return }
    guard model.selectedTab == tab, case .loaded(let id) = refresh, id == result.mealID else {
      flow.band.toast = RecordWords.writeAddedNotice(count: 1)
      return
    }
    let command = DaysNavigationCommand(
      mealID: result.mealID.uuidString, dishID: result.itemID.uuidString, kind: .addedDish)
    writeReview = (tab, command)
    if tab == .days {
      liveReviewCommand = command
    } else if !reviewIsOpen(result.mealID, on: tab) {
      reviewCommands[tab] = command
    }
  }

  private static var failsFixtureDishSave: Bool {
    #if INTERNAL && targetEnvironment(simulator)
      RecordTestStorage.id != nil
        && ProcessInfo.processInfo.arguments.contains("-record-test-edit-failure")
    #else
      false
    #endif
  }

  private var dishProblemTitle: LocalizedStringResource {
    switch dishWindow?.problem ?? dishWindow?.mealMemo.problem {
    case .gone: dishWindow?.mealMemo.problem == .gone ? .daysMemoGone : .dishGone
    case .busy: .dishEditingElsewhere
    default: .dishFailed
    }
  }

  private var dishProblemNote: LocalizedStringResource? {
    switch dishWindow?.problem {
    case .gone: .dishGoneNoteFeeling
    case .failed: .dishFailedNoteFeeling
    default: nil
    }
  }

  private struct DishRecovery: Equatable {
    let ready: Bool
    let generation: Int?
  }

  private var dishRecovery: DishRecovery {
    .init(
      ready: mayPresentRecoveredEdit && dishWindow?.canRestore == true
        && dishWindow?.presentingEdit == false,
      generation: account?.recordWindows.editRecoveryGeneration)
  }

  private var mayPresentRecoveredEdit: Bool {
    scenePhase == .active && recordFlow?.recoveryReady == true && coverFlow == nil
      && presentedCameraFlow?.showingCamera != true && !writeCover && writeFlow?.showing != true
      && writeFlow?.problem == nil
      && (!daysListVisible || account?.recordWindows.nextDamagedPhoto == nil)
  }

  private var syncReady: Bool {
    recordFlow?.syncRecoveryReady == true && account?.recordsCanSync == true
  }

  /// Presents a borrowed exposure only in the window that currently hosts its cover.
  private var presentedCameraFlow: RecordFlow? {
    guard let recordFlow else { return nil }
    guard let account else { return recordFlow }
    return account.recordWindows.cameraPresenter(for: recordFlow)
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
    } else if dishWindow?.card != nil {
      photos = dishWindow?.visiblePhoto.map { [$0] } ?? []
    } else {
      photos = (mealFlow?.visiblePhotos ?? recordBand?.visiblePhotos ?? [])
        .union(daysLive?.visiblePhotos ?? [])
    }
    return .init(
      foreground: foreground, owner: recordFlow.map(ObjectIdentifier.init), photos: photos)
  }

  private struct SurfaceKey: Equatable {
    let generation: Int?
    let admitted: Bool
  }

  private var surfaceKey: SurfaceKey {
    .init(generation: account?.generation, admitted: account?.underlying == .tabs || account == nil)
  }

  /// Starts communication after recovery and binds both observations to this window's lifetime.
  private func observeRecordSync() async {
    guard let account, let band = recordBand else { return }
    guard let worker = await account.openRecordSync(), !Task.isCancelled, recordBand === band
    else { return }
    let dishes = dishWindow
    recordWorker = worker
    dishes?.worker = worker
    band.usage = worker.usage
    band.onRemovalCommitted = { ids in
      Task {
        if ids.isEmpty {
          await worker.wake(.committed)
        } else {
          await worker.cancelTransfers(ids)
        }
      }
    }
    defer {
      if recordWorker === worker {
        recordWorker = nil
        dishes?.worker = nil
        band.usage = nil
        band.onRemovalCommitted = nil
      }
    }
    await account.startRecordSync(worker, storage: band.storage)
    if mealFlow != nil { await worker.wake(.sheetOpened) }
    let lifetime = AsyncStream<Void>.makeStream()
    defer { lifetime.continuation.finish() }
    for await _ in lifetime.stream {}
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

  private var livePhotoDelay: DaysPhoto.State? {
    account.flatMap { $0.syncScreen.photoDelay(path: $0.recordConnection.path) }
  }

  /// Gives every photo frame the connection reason that the notice above the list explains.
  private func applyPhotoDelay() {
    recordBand?.photoDelay =
      switch livePhotoDelay {
      case .offline: .offline
      case .down: .down
      default: nil
      }
  }

  private func applySyncAvailability() {
    guard let account, let status = account.syncScreen.status else { return }
    daysLive?.setAvailability(status.daysAvailability)
    recordBand?.receivingInitialRecords =
      status.restoring && (account.recordsCanSync || account.isSessionExpired)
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
    hasBookLayout && (mealFlow != nil || showsPatternMeal)
  }

  private var hasBookLayout: Bool { wide && widthClass == .regular }

  private var tabSelection: Binding<TabKey> {
    Binding(
      get: { model.selectedTab },
      set: { tab in
        if tab == .days, model.selectedTab == .days { daysReselections += 1 }
        model.selectedTab = tab
      })
  }

  private var daysSettingsInBand: Bool {
    hasBookLayout || tabRegions.posture(size: tabSize, regular: widthClass == .regular) == .outer
  }

  /// The iPhone Duo always shows the settings button on the first page of a tab: in the band
  /// where it has one, and over the page while it is held open upright.
  private var settingsStays: Bool {
    tabRegions.posture(size: tabSize, regular: widthClass == .regular) == .innerUpright
  }

  private var liveDaysContent: DaysContent {
    var content = daysLive?.content ?? .unavailable
    guard let account else { return content }
    let photoDelay =
      content.state == .records
      ? account.syncScreen.photoDelay(path: account.recordConnection.path) : nil
    content.applySync(
      account.syncScreen.presentation(
        expired: account.isSessionExpired, path: account.recordConnection.path,
        photoDelay: photoDelay),
      photoDelay: photoDelay)
    return content
  }

  private var settingsSyncSection: RecordSyncSettings? {
    if let syncSettings { return syncSettings }
    guard let account, let state = account.syncPresentation else { return nil }
    let pending =
      recordBand.map { band in
        account.syncScreen.pending.map {
          RecordMealPrint(
            itemID: $0.id, photoID: $0.photoID, band: band, name: $0.name ?? "",
            sourceItemID: $0.sourceItemID, photoAbsent: $0.isWrittenWithoutPhoto)
        }
      } ?? []
    let signIn: (() -> Void)?
    let retry: (() -> Void)?
    if account.isSessionExpired {
      signIn = { openReauthentication() }
    } else {
      signIn = nil
    }
    if state.allowsRetry == true {
      retry = { _ = Task { await account.syncScreen.retry() } }
    } else {
      retry = nil
    }
    return RecordSyncSettings(
      state: state, pending: pending,
      signIn: signIn, retry: retry,
      update: storeUpdateAction,
      mute: {
        _ = Task { muteRequest = await account.syncScreen.waitingPhotosToMute() }
      })
  }

  private var storeUpdateAction: (() -> Void)? {
    guard let url = account?.appStoreUpdateURL else { return nil }
    return { _ = openURL(url) }
  }

  private func openSyncNotice(_ destination: RecordSyncPresentation.Notice.Destination) {
    switch destination {
    case .signIn: openReauthentication()
    case .settings: settingsPath(for: .days).wrappedValue = [.settings]
    case .update: partialUpdate = true
    }
  }

  private var daysTab: some View {
    let path = settingsPath(for: .days)
    let screens: [AnyView]
    if account != nil || syncSettings != nil, hasBookLayout, !path.wrappedValue.isEmpty {
      screens = [
        AnyView(
          AccountSettings(
            model: account, path: path, destination: .settings, book: true, band: true,
            askSignOut: askSignOut, sync: settingsSyncSection))
      ]
    } else if account != nil || syncSettings != nil {
      screens = path.wrappedValue.map { destination in
        AnyView(
          AccountSettings(
            model: account, path: path, destination: destination, book: false,
            band: daysSettingsInBand,
            askSignOut: askSignOut, sync: settingsSyncSection))
      }
    } else {
      screens = []
    }
    return DaysNavigation(
      content: daysContent ?? liveDaysContent,
      image: daysContent == nil ? DaysExample.image : daysImage,
      load: daysContent == nil ? daysLive?.loader : nil,
      appearanceSource: daysLive, liveReview: daysLive?.review,
      viewportChanged: { [weak daysLive] in daysLive?.setViewport($0) },
      selected: { [weak daysLive, weak model, selection = $daysReviewKey] id, explicit in
        selection.wrappedValue = id
        if model?.selectedTab == .days {
          daysLive?.setReview(id.flatMap(UUID.init(uuidString:)), explicit: explicit)
        }
      },
      monthJumped: { [weak recordBand] in Task { await recordBand?.usage?.monthJump() } },
      book: hasBookLayout,
      settingsInBand: daysSettingsInBand, settingsStays: settingsStays,
      settings: settingsEntry(for: .days),
      syncNoticeAction: syncNoticeAction ?? openSyncNotice,
      syncSignInAvailable: syncSignInAvailable || account?.isSessionExpired == true,
      settingsScreens: screens,
      settingsDidPop: { count in path.wrappedValue = Array(path.wrappedValue.prefix(count)) },
      command: daysContent == nil
        ? liveReviewCommand : (daysCommandTab == .days ? daysCommand : nil),
      savedRecordPlaced: savedRecordPlaced,
      rememberReview: { if daysContent == nil { reviewPlaces.values[.days] = $0 } },
      canRepairMissingReview: recordBand?.receivingInitialRecords != true,
      reselected: daysReselections,
      covered: daysCovered || mealFlow != nil || showsPatternMeal || reviewRemoval.presenting
        || arrangement != nil || reviewPlace != nil,
      hasPageAbove: arrangement != nil || daysPageAbove,
      actions: daysContent == nil ? liveReviewActions : daysActions,
      reviewVisibilityChanged: { [visible = $daysShowingReview] in visible.wrappedValue = $0 },
      railBackChanged: { [visible = $daysRailBack] in visible.wrappedValue = $0 },
      initialViewer: daysInitialViewer,
      accessoryAdd: accessoryAdd,
      accessoryTop: showsStrip ? accessoryTop : nil
    )
    .ignoresSafeArea(
      .container, edges: hasBookLayout && !screens.isEmpty ? .all : .vertical
    )
    // The keyboard belongs to the card over the page. The page must not shrink behind it.
    .ignoresSafeArea(.keyboard)
    .background { PaperBackground() }
    #if INTERNAL && targetEnvironment(simulator)
      .overlay(alignment: .topLeading) {
        RecordViewIdentityProbe(name: "tests.record.pageIdentity")
      }
    #endif
  }

  private func reviewBinding(for tab: TabKey) -> Binding<DaysNavigationCommand?> {
    Binding(
      get: { reviewCommands[tab] },
      set: { selection in
        reviewCommands[tab] = selection
        if selection == nil, daysContent == nil, model.selectedTab == tab {
          reviewPlaces.values[tab] = nil
          daysLive?.setReview(nil, explicit: false)
        }
      })
  }

  private func reviewPage(_ command: DaysNavigationCommand, tab: TabKey) -> some View {
    let entry = (daysContent ?? daysLive?.content)?.meal(id: command.mealID)
    let initial = entry.map { DaysTabReview.Source(day: $0.0, meal: $0.1) }
    let live: DaysTabReview.Source? = entry.flatMap { day, meal in
      daysLive?.review.flatMap { $0.id == meal.id ? .init(day: day, meal: $0) : nil }
    }
    return DaysTabReview(
      source: daysContent == nil ? live : initial, initialSource: initial, image: daysImage,
      actions: daysContent == nil ? liveReviewActions : daysActions,
      load: daysContent == nil ? daysLive?.loader : nil,
      accessoryTop: showsStrip ? accessoryTop : nil,
      outerRail: daysSettingsInBand, startDish: command.dishID,
      savedRecord: writeReview.flatMap { $0.tab == tab ? $0.command : nil },
      savedRecordPlaced: savedRecordPlaced,
      rememberReview: { bookmark in
        if daysContent == nil, reviewCommands[tab]?.mealID == bookmark.mealID {
          reviewPlaces.values[tab] = bookmark
        }
      }
    )
    .ignoresSafeArea(.container, edges: .vertical)
    .ignoresSafeArea(.keyboard)
    .background {
      PaperBackground()
      if daysSettingsInBand { SwipeBackWithoutBar() }
    }
    .navigationBarTitleDisplayMode(.inline)
    .toolbarVisibility(
      daysSettingsInBand ? .hidden : .automatic, for: .navigationBar)
  }

  private func settingsPath(for tab: TabKey) -> Binding<[SettingsDestination]> {
    let paths = $settingsPaths
    return Binding(
      get: { paths.wrappedValue[tab] ?? [] },
      set: { paths.wrappedValue[tab] = $0.isEmpty ? nil : $0 })
  }

  private func settingsEntry(for tab: TabKey) -> (() -> Void)? {
    guard !mealFillsBook else { return nil }
    if account != nil || (tab == .days && syncSettings != nil) {
      let path = settingsPath(for: tab)
      return { path.wrappedValue = [.settings] }
    }
    return showsPatternSettings ? {} : nil
  }

  private var showsStrip: Bool {
    !mealFillsBook && !isShowingSettings
  }

  private var railSettings: (() -> Void)? {
    guard !isShowingSettings else { return nil }
    let tab = model.selectedTab
    if tab == .days {
      guard hasBookLayout || (!daysShowingReview && !daysRailBack) else { return nil }
    } else if reviewCommands[tab] != nil {
      return nil
    }
    return settingsEntry(for: tab)
  }

  /// Places each rail button after the preceding button and clears reserved regions.
  private func reviewRailCenter(in size: CGSize, row: Int = 0) -> CGPoint? {
    RailPlace.center(in: size, placement: .duo, occlusions: tabRegions.occlusions, row: row)
  }

  @ViewBuilder private var railReviewMenu: some View {
    let tab = model.selectedTab
    let id = tab == .days ? daysReviewKey : reviewCommands[tab]?.mealID
    let actions = daysContent == nil ? liveReviewActions : daysActions
    let open = daysContent == nil ? actions.showMealMenu : actions.showRailMealMenu
    if daysSettingsInBand, !daysCovered, !isShowingSettings, !mealFillsBook,
      !reviewRemoval.presenting, arrangement == nil, reviewPlace == nil, let id,
      let meal = daysLive?.review.flatMap({ $0.id == id ? $0 : nil })
        ?? (daysContent ?? daysLive?.content)?.meal(id: id)?.1,
      open != nil || actions.mealMenu != nil
    {
      GeometryReader { full in
        let row = (railSettings == nil ? 0 : 1) + (railBack == nil ? 0 : 1)
        if let center = reviewRailCenter(in: full.size, row: row) {
          let edge = Tokens.Touch.touchLeast
          let origin = full.frame(in: .global).origin
          let frame = CGRect(
            x: origin.x + center.x - edge / 2, y: origin.y + center.y - edge / 2,
            width: edge, height: edge)
          Group {
            if let menu = actions.mealMenu?(meal) {
              RecordMealEditMenu(heading: meal.place, actions: menu)
            } else {
              #if INTERNAL
                if let open {
                  RecordMealMenuButton { open(meal, .init(frame: frame, onRail: true)) }
                }
              #endif
            }
          }
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
          } action: { frame in
            actions.mealMenuAnchor?(.init(frame: frame, onRail: true))
          }
          .position(center)
        }
      }
      .ignoresSafeArea()
    }
  }

  /// The way back from the page on screen, where the iPhone Duo has it in the band. The open book
  /// shows settings with a close button of its own.
  private var railBack: (identifier: String, go: () -> Void)? {
    guard !mealFillsBook else { return nil }
    let tab = model.selectedTab
    if isShowingSettings {
      let path = settingsPath(for: tab)
      return hasBookLayout ? nil : ("settings.back", { path.wrappedValue.removeLast() })
    }
    if tab == .days { return daysRailBack ? ("days.review.back", { daysReselections += 1 }) : nil }
    guard reviewCommands[tab] != nil else { return nil }
    let review = reviewBinding(for: tab)
    return ("days.review.back", { review.wrappedValue = nil })
  }

  private var isShowingSettings: Bool {
    settingsPaths[model.selectedTab]?.isEmpty == false
  }

  /// Ignores a summary that arrives after Settings has been dismissed.
  private func askSignOut(_ prompt: RecordSignOutPrompt) {
    if isShowingSettings { signOutPrompt = prompt }
  }
}

/// Observes notices without updating the tab bar or its recording menu when a toast expires.
private struct TabNotice: View {
  let account: AppModel?
  let band: RecordBandModel?
  let patternNotice: AppNotice?
  let visible: Bool
  @State private var dismissedPattern: UUID?
  @Environment(\.horizontalSizeClass) private var widthClass
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var latest: AppNotice? {
    [band?.toast, account?.signInToast, patternNotice].compactMap { $0 }
      .filter { $0.id != dismissedPattern }
      .max { $0.writtenAt < $1.writtenAt }
  }

  var body: some View {
    GeometryReader { geometry in
      let book = widthClass == .regular && geometry.size.width > geometry.size.height
      let edges = geometry.safeAreaInsets
      let spread = AccountSpread(
        contentWidth: geometry.size.width,
        screenWidth: geometry.size.width + edges.leading + edges.trailing)
      ZStack(alignment: .topLeading) {
        if visible, let toast = latest {
          TopToast(notice: toast) {
            dismiss(toast)
          }
          .frame(maxWidth: Tokens.Layout.controlMaxWidth)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(
            .top,
            AccountTopInset.padding(
              Tokens.Space.space2, at: geometry.frame(in: .global).minY)
          )
          // On a book it stands over the right page, as where signing in tells.
          .frame(width: book ? spread.right : geometry.size.width)
          .offset(x: book ? spread.rightStart : 0)
          .id(toast.id)
          .transition(TopToast.transition(reduced: reduced))
        }
      }
      .animation(TopToast.animation, value: visible ? latest?.id : nil)
    }
    .onChange(of: latest?.id) {
      if let record = band?.toast, let login = account?.signInToast {
        dismiss(record.writtenAt >= login.writtenAt ? login : record)
      }
    }
  }

  /// Clears only the event whose own close button, gesture, or timer fired.
  private func dismiss(_ toast: AppNotice) {
    if toast.id == account?.signInToast?.id {
      account?.dismissSignInToast()
    } else if toast.id == band?.toast?.id {
      band?.dismissToast()
    } else if toast.id == patternNotice?.id {
      dismissedPattern = toast.id
    }
  }
}

/// A tab's symbol and its name (docs/ux/navigation.md "タブ"). The bar shows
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
      Image(uiImage: tab.icon.nativeImage(configuration: .init(weight: .light)) ?? UIImage())
    }
  }
}

extension TabKey {
  /// The tab's name, shown under the symbol at the accessibility text sizes.
  var name: LocalizedStringResource {
    switch self {
    case .days: .tabsDays
    case .library: .tabsLibrary
    case .friends: .tabsFriends
    case .search: .tabsSearch
    }
  }

  /// The title of the tab's first page.
  var pageTitle: LocalizedStringResource? {
    switch self {
    case .days: nil
    case .library: .titlesLibrary
    case .friends: .titlesFriends
    case .search: .titlesSearch
    }
  }

  /// The tab's symbol: 時計, 本の棚, 2 人, 虫めがね (packages/design icons.ts).
  var icon: HonomeIconName {
    switch self {
    case .days: .days
    case .library: .library
    case .friends: .friends
    case .search: .search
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
