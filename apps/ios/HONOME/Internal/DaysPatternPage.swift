#if INTERNAL
  import HONOMEDesign
  import HONOMEDomain
  import HONOMEInternal
  import HONOMEStore
  import HONOMEShell
  import SwiftUI

  private struct StagedDaysScene: Decodable {
    struct PlacePicker: Decodable {
      let mealID: String
      let fromSheet: Bool
      let shops: [String]
      let area: String?
    }

    struct CardStart: Decodable {
      struct Written: Decodable {
        let name: String?
        let memo: String?
        let feeling: DishFeeling?
        let declined: Bool?

        var draft: DishCardDraft {
          .init(name: name ?? "", memo: memo ?? "", feeling: declined == true ? .declined : feeling)
        }
      }

      let before: Written?
      let discarding: Bool?
      /// The photo just chosen for a dish recorded without one.
      let picked: String?
      /// The photo chosen has not come, or is a dish already.
      enum Refused: String, Decodable { case loading, failed, recorded }
      let refused: Refused?
    }

    var content: DaysContent
    let waitingFor: String?
    let bandMealID: String?
    let arranging: StageSixArrangeFixture?
    let arrangementEntries: [String: StageSixArrangeFixture]
    struct ExtraPhoto: Decodable {
      let id: String
    }
    let morePhotos: [String: [ExtraPhoto]]?
    let photoIndex: Int?
    let placePicker: PlacePicker?
    let cardStart: CardStart?
    let outcome: ArrangeOutcomeFixture?
    enum WriteResult: String, Decodable { case added, kept }
    let writeResult: WriteResult?
    /// How many dishes were just saved. One unless given.
    let addedCount: Int?
    /// How many meals they made. One unless given.
    let addedMeals: Int?
  }

  struct DaysPatternPage: View {
    private let benchmark: Bool
    @State private var shell = ShellModel()
    @State private var sample: DaysSample?
    @State private var settingsPaths: [TabKey: [SettingsDestination]]
    @State private var partialUpdate: Bool
    @State private var asksElsewhere: Bool
    @State private var unsavedLost: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize

    private struct Fixtures: Decodable {
      let scenes: [String: DaysContent]
      let example: [DaysDate]
      let settings: [String: DaysContent]
    }

    private static let fixtures = try? JSONDecoder().decode(
      Fixtures.self, from: Data(DaysPatternData.json.utf8))

    private struct StagedFixtures: Decodable {
      let scenes: [String: StagedDaysScene]
    }

    private static let stagedFixtures = [
      6: DaysPatternData.stageSixJSON,
      7: DaysPatternData.stageSevenJSON,
      8: DaysPatternData.stageEightJSON,
    ]

    init(pattern: RecordPattern) {
      let settings = pattern.rawValue.hasPrefix("/settings/")
      let update = pattern == .syncUpdateCover
      let scene = Self.fixtures.flatMap { fixtures -> DaysContent? in
        let initial: DaysContent?
        if settings {
          initial = fixtures.settings[String(pattern.rawValue.dropFirst("/settings/".count))]
        } else if update {
          initial = fixtures.scenes["sync-update"]
        } else {
          initial = fixtures.scenes[String(pattern.rawValue.dropFirst("/days/".count))]
        }
        guard var scene = initial else { return nil }
        scene.example = fixtures.example
        return scene
      }
      self.init(
        scene: scene, benchmark: pattern == .daysBenchmark, settings: settings, update: update)
    }

    init(stage: Int, path: String) {
      guard let json = Self.stagedFixtures[stage],
        let fixtures = try? JSONDecoder().decode(StagedFixtures.self, from: Data(json.utf8)),
        var fixture = fixtures.scenes[path]
      else {
        fatalError("Unknown stage \(stage) days pattern: \(path)")
      }
      if let missing = fixture.waitingFor {
        fatalError("Stage \(stage) days pattern \(path) needs \(missing)")
      }
      fixture.content.example = Self.fixtures?.example
      self.init(
        scene: fixture.content, settings: path.hasPrefix("/settings/"), staged: fixture,
        stage: stage)
    }

    private init(
      scene: DaysContent?, benchmark: Bool = false, settings: Bool = false,
      update: Bool = false, staged: StagedDaysScene? = nil, stage: Int = 0
    ) {
      self.benchmark = benchmark
      _settingsPaths = State(initialValue: settings ? [.days: [.settings]] : [:])
      _partialUpdate = State(initialValue: update)
      _asksElsewhere = State(initialValue: scene?.sync?.asksElsewhere == true)
      _unsavedLost = State(initialValue: scene?.sync?.unsavedLost == true)
      let today = Self.fixtures?.scenes["list"]?.days.first
      _sample = State(
        initialValue: scene.map {
          DaysSample(content: $0, today: today?.id, staged: staged, stage: stage)
        })
    }

    var body: some View {
      if benchmark {
        DaysBenchmark()
      } else if let sample {
        let startsInCard = sample.content.start.editing != nil || sample.content.start.memo != nil
        let startsInSheetFeeling =
          sample.content.start.sheet == true
          && sample.content.start.feeling != nil
        let ready =
          (!startsInCard || sample.firstCardShown)
          && (!startsInSheetFeeling || sample.sheetFeelings.active != nil)
          && (sample.arrangement == nil || sample.firstArrangementShown)
        MainTabs(
          model: shell, settingsPaths: $settingsPaths, patternStrip: AnyView(strip(sample)),
          patternNotice: sample.notice,
          showsPatternSettings: true,
          showsPatternMeal: sample.sheet != nil, pausesNotices: sample.card != nil,
          daysContent: sample.content, daysImage: sample.photos.load,
          daysActions: sample.reviewActions, daysInitialViewer: sample.content.start.viewer,
          daysCommand: sample.command, daysCommandTab: sample.commandTab,
          daysCovered: sample.covered || partialUpdate,
          daysPageAbove: sample.arrangement != nil,
          syncSettings: syncSection(sample),
          syncNoticeAction: { destination in
            switch destination {
            case .settings: settingsPaths[.days] = [.settings]
            case .update: partialUpdate = true
            case .signIn: break
            }
          },
          syncSignInAvailable: true
        )
        .overlay(alignment: .bottomTrailing) {
        }
        .overlay { reviewFeeling(sample) }
        .overlay { if let sheet = sample.sheet { mealSheet(sheet, sample) } }
        .overlay { removalLayer(sample) }
        .overlay {
          if partialUpdate {
            RecordPartialUpdate(
              close: { partialUpdate = false },
              update: {
                sample.content.sync?.incompatible = nil
                partialUpdate = false
              }, version: DaysPatternData.updateVersion)
          }
        }
        .noticeAlert(
          Text(.syncUnsavedLostTitle), isPresented: $unsavedLost,
          message: Text(.syncUnsavedLostNote)
        )
        .confirmAlert(
          Text(.syncElsewhereGoneAsk), isPresented: $asksElsewhere,
          message: Text(.syncElsewhereGoneNote), cancelTitle: Text(.settingsCancel),
          confirmTitle: Text(.syncElsewhereGoneYes)
        ) {
          sample.content.sync?.elsewhere?.muted = true
        }
        .overlay {
          if let viewer = sample.viewer {
            RecordMealViewer(
              print: viewer.print, seed: viewer.print.image, source: viewer.source,
              returnFrame: viewer.returnFrame, close: { sample.viewer = nil })
          }
          if let meal = sample.placeMeal {
            RecordMealPlacePicker(
              current: false, count: meal.dishes.count, selected: nil, area: nil, catalog: nil,
              fixedShops: sample.fixturePlacePicker?.shops ?? [meal.place],
              fixedAreaName: sample.fixturePlacePicker?.area ?? meal.place,
              fixedShop: sample.fixturePlacePicker?.shops.first { $0 == meal.place },
              close: { sample.closePlacePicker() },
              select: { place in
                sample.choosePlace(place, meal: meal)
                sample.closePlacePicker()
              })
          }
        }
        .background { DishCardPresentation(request: sample.card) }
        .overlay {
          if let arrangement = sample.arrangement {
            ArrangeMeal(
              snapshot: arrangement.snapshot, start: arrangement.start,
              commit: { _, _ in true },
              close: { sample.arrangement = nil },
              shown: { sample.firstArrangementShown = true })
          }
        }
        .confirmAlert(
          Text(.mealRemoveAsk),
          isPresented: Binding(
            get: { sample.itemRemoval != nil },
            set: { if !$0 { sample.itemRemoval = nil } }),
          presenting: sample.itemRemoval,
          message: { Text(verbatim: $0.confirmation.note) },
          confirmTitle: { _ in Text(.mealRemoveYes) }, destructive: true
        ) { pending in
          sample.remove(pending.item, from: pending.meal)
        }
        .onChange(of: phase) { _, phase in
          if phase == .background { sample.reviewFeelings.leave() }
        }
        .onChange(of: shell.selectedTab) { _, _ in
          sample.reviewFeelings.leave()
        }
        .marksPatternShown(when: ready)
      }
    }

    private func syncSection(_ sample: DaysSample) -> RecordSyncSettings? {
      guard let sync = sample.content.sync else { return nil }
      return RecordSyncSettings(
        state: sync, pending: sample.content.pendingDishes.map { sample.print($0) },
        previewsSignIn: true, freezesMotion: LaunchOptions.freezesPatternMotion,
        retry: {
          sample.content.sync?.progress = .init(kind: .running)
          Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard sample.content.sync?.progress?.kind == .running else { return }
            sample.finishSync()
          }
        },
        update: { partialUpdate = true }, mute: { asksElsewhere = true })
    }

    @ViewBuilder
    private func removalLayer(_ sample: DaysSample) -> some View {
      if let removal = sample.wholeRemoval, let (_, meal) = sample.content.meal(id: removal.mealId)
      {
        if removal.layer == .confirm {
          RecordRemoveMealSheet(
            prints: sample.removalPrints(meal), itemCount: meal.dishes.count,
            close: { sample.wholeRemoval = nil },
            remove: { dismiss in
              Task {
                await dismiss()
                sample.removeMeal(meal.id)
              }
            }
          )
          .id(meal.id)
        } else {
          RecordMealRemovalPopover(
            heading: meal.place, anchor: sample.mealMenuFrame,
            close: { sample.wholeRemoval = nil },
            remove: { sample.wholeRemoval = .init(mealId: meal.id, layer: .confirm) })
        }
      }
    }

    private func reviewFeeling(_ sample: DaysSample) -> some View {
      GeometryReader { geometry in
        if let session = sample.reviewFeelings.active,
          let surface = session.surface, sample.feelingSurface == surface,
          let frame = sample.feelingFrame
        {
          let size = geometry.size
          let global = geometry.frame(in: .global)
          let book = widthClass == .regular && size.width > size.height
          let spread = AccountSpread(contentWidth: size.width, screenWidth: nil)
          let x = book ? spread.rightStart : 0
          let page = CGRect(x: x, y: 0, width: size.width - x, height: size.height)
          let line = frame.offsetBy(dx: -global.minX, dy: -global.minY)
          FeelingPanel(
            session: session, model: sample.reviewFeelings, line: line, page: page,
            safeBottom: geometry.safeAreaInsets.bottom + 52,
            outside: { _ in sample.reviewFeelings.leave(on: surface) })
        }
      }
      .allowsHitTesting(sample.reviewFeelings.active != nil)
    }

    /// Presents the sample meal with the same sheet as live records.
    private func mealSheet(_ meal: DaysMeal, _ sample: DaysSample) -> some View {
      RecordMealSheet(
        title: meal.place, current: meal.current, muted: meal.placeKind.isMuted,
        unsentCount: sample.content.sync == nil
          ? 0 : meal.dishes.filter { $0.unsent == true }.count,
        prints: meal.dishes.reversed().map { sample.print($0) },
        menuItem: sample.content.start.sheet == true
          ? sample.content.start.menu.map(sample.key) : nil,
        allowsItemRemoval: sample.content.start.removalEnabled,
        expand: { print, _, source in
          sample.openPhoto(print.id, at: source, returnFrame: { nil })
        },
        close: { sample.sheetID = nil },
        addWays: RecordWayRows(
          origin: meal.current ? .currentMeal : .earlierMeal, offersPicking: sample.offersPicking
        ) { way in
          if way == .shoot { sample.sheetID = nil }
        },
        changePlace: { sample.placeMeal = meal },
        show: { sample.openPhoto($0, at: nil, returnFrame: { nil }) },
        remove: { sample.requestRemoval($0, from: meal.id) },
        dishActions: sample.actions(for: meal),
        openReview: {
          sample.sheetID = nil
          sample.commandTab = shell.selectedTab
          sample.command = .init(mealID: meal.id)
        },
        arrange: sample.canArrange(meal) ? { sample.openArrangement(meal) } : nil,
        arrangeDish: sample.usesStagedControls
          ? { item in
            if let dish = meal.dishes.first(where: { sample.key($0.id) == item }) {
              sample.openArrangement(meal, dish: dish)
            }
          } : nil,
        separateDish: sample.usesStagedControls ? { _ in } : nil,
        initiallyOpenFeeling: sample.sheetAutoFeeling,
        autoOpenSingle: sample.autoOpenSingle,
        feelings: sample.sheetFeelings
      )
    }

    /// Displays the sample band through the live caption formatting.
    private func strip(_ sample: DaysSample) -> some View {
      GeometryReader { geometry in
        let size = geometry.size.height - AddButton.inset
        HStack(spacing: Tokens.Space.space2) {
          if let meal = sample.bandMeal {
            let caption = sample.bandCaption(meal)
            let printed = meal.dishes
            let question = sample.bandQuestion(meal)
            let count =
              meal.asks == true
              ? RecordStripPrintLayout.questionCount(
                printed.count,
                room: geometry.size.width - Tokens.Layout.CapsuleInset.regular
                  - AddButton.inset / 2 - size - Tokens.Space.space2,
                place: question.place, suffix: question.suffix, textSize: textSize)
              : RecordStripPrintLayout.count(
                printed.count, width: geometry.size.width, name: meal.place,
                caption: caption, kept: sample.keptDetail(meal), textSize: textSize)
            Button {
              sample.openBandMeal(meal)
            } label: {
              HStack(spacing: count == 0 ? 0 : 10) {
                RecordStripPrintStack(items: Array(printed.suffix(count).reversed()), id: \.id) {
                  dish, overlaps in
                  RecordStripPrint(
                    pixels: sample.photos.load(dish.photo, print: true)?.cgImage,
                    overlaps: overlaps,
                    photoAbsent: dish.photo.state == .none, name: dish.name
                  )
                }
                if meal.asks == true {
                  RecordStripQuestionWords(place: question.place, suffix: question.suffix)
                } else if let detail = sample.keptDetail(meal) {
                  VStack(alignment: .leading, spacing: 0) {
                    RecordStripName(
                      text: Text(verbatim: RecordWords.kept(meals: sample.addedMeals)))
                    if !detail.isEmpty { RecordStripCaption(value: detail) }
                  }
                } else {
                  VStack(alignment: .leading, spacing: 0) {
                    RecordStripCaption(value: caption)
                    RecordStripName(
                      text: Text(verbatim: meal.place), muted: meal.placeKind.isMuted)
                  }
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("record.meal.open")
          } else if sample.content.state == .empty,
            let example = sample.content.example?.first?.meals.first
          {
            HStack(spacing: Tokens.Space.space2) {
              if let photo = example.dishes.first?.photo,
                let image = sample.photos.load(photo, print: true)
              {
                Image(uiImage: image).resizable().scaledToFill()
                  .frame(width: size, height: size)
                  .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
              }
              VStack(alignment: .leading, spacing: 0) {
                RecordStripCaption(
                  value: RecordWords.stripCaption(current: true, when: example.time))
                RecordStripName(text: Text(verbatim: example.place))
              }
              Spacer(minLength: 0)
            }
            .opacity(Tokens.Opacity.exampleRecord)
          } else {
            RecordStripEmpty(
              restoring: sample.content.state == .loading, staticFixture: true,
              waitingForConnection: sample.content.sync?.listDelay != nil
            )
            .accessibilityIdentifier(
              sample.content.state == .loading ? "days.loading" : "days.emptyStrip")
            Spacer(minLength: 0)
          }
          AddButton(stripHeight: geometry.size.height, ways: sample.ways(for: .strip))
        }
        .frame(maxHeight: .infinity)
        .padding(.leading, Tokens.Layout.CapsuleInset.regular)
        .padding(.trailing, AddButton.inset / 2)
        .allowsHitTesting(sample.card == nil)
      }
    }
  }

  @Observable
  private final class DaysSample {
    struct Viewer {
      let print: RecordMealPrint
      let source: CGRect?
      let returnFrame: () -> CGRect?
    }

    struct ItemRemoval {
      let item: UUID
      let meal: String
      let confirmation: RecordItemRemovalConfirmation
    }

    var content: DaysContent
    private let today: DayKey?
    private let fixtureBandMealID: String?
    let usesStagedControls: Bool
    /// The stage whose ways of recording the menus offer.
    private let stage: Int
    private let writeResult: StagedDaysScene.WriteResult?
    private let addedCount: Int
    let addedMeals: Int
    private let arrangementEntries: [String: StageSixArrangeFixture]
    var fixturePlacePicker: StagedDaysScene.PlacePicker?
    let photos = DaysFixturePhotos()
    let reviewFeelings = DishFeelingPanelModel()
    let sheetFeelings = DishFeelingPanelModel()
    var feelingFrame: CGRect?
    var feelingSurface: DishFeelingSurface?
    var sheetID: String?
    var sheetAutoFeeling: UUID?
    var autoOpenSingle = false
    var command: DaysNavigationCommand?
    var commandTab: TabKey = .days
    var placeMeal: DaysMeal?
    var viewer: Viewer?
    var card: DishCardRequest?
    var firstCardShown = false
    var arrangement: (snapshot: ArrangeMealSnapshot, start: ArrangeMealStart)?
    var firstArrangementShown = false
    var notice: AppNotice?
    var mealMenuFrame: RecordMealMenuAnchor?
    var wholeRemoval: DaysContent.Start.MealRemoval?
    var itemRemoval: ItemRemoval?
    private var keys: [String: UUID] = [:]

    /// Loads a sample scene and formats its days relative to the sample clock.
    init(
      content: DaysContent, today: String?, staged: StagedDaysScene? = nil, stage: Int
    ) {
      self.content = content
      self.today = today.flatMap(RecordWords.dayKey)
      fixtureBandMealID = staged?.bandMealID
      self.usesStagedControls = staged != nil
      self.stage = stage
      writeResult = staged?.writeResult
      addedCount = staged?.addedCount ?? 1
      addedMeals = staged?.addedMeals ?? 1
      arrangementEntries = staged?.arrangementEntries ?? [:]
      for index in self.content.days.indices {
        if let day = RecordWords.dayKey(self.content.days[index].id) {
          self.content.days[index].title = RecordWords.dayTitle(day, today: self.today)
        }
      }
      let mixedTestRatios = ProcessInfo.processInfo.arguments.contains(
        "-record-test-mixed-photo-ratios")
      if let staged {
        for day in self.content.days.indices {
          for meal in self.content.days[day].meals.indices {
            for dish in self.content.days[day].meals[meal].dishes.indices {
              var entry = self.content.days[day].meals[meal].dishes[dish]
              let id = entry.id
              if entry.photo.state == .none {
                entry.photo = DaysPhoto(id: id, state: .none, aspectRatio: 1)
              }
              if let parts = staged.morePhotos?[id] {
                if mixedTestRatios, content.start.dishID == id {
                  entry.photo = DaysPhoto(
                    id: "mixed-ratio-wide", state: .ready, aspectRatio: 4.0 / 3)
                  entry.additionalPhotos = [
                    DaysPhoto(id: "mixed-ratio-tall", state: .ready, aspectRatio: 3.0 / 4)
                  ]
                } else {
                  entry.additionalPhotos = parts.enumerated().map { index, part in
                    DaysPhoto(
                      id: id + ":photo:" + String(index + 1), state: .ready,
                      aspectRatio: entry.photo.aspectRatio, fixtureAsset: part.id)
                  }
                }
                entry.photoCount = entry.photos.count
                if content.start.dishID == id, let index = staged.photoIndex,
                  entry.photos.indices.contains(index)
                {
                  entry.photoSelection = entry.photos[index].id
                }
              }
              self.content.days[day].meals[meal].dishes[dish] = entry
            }
            if mixedTestRatios, let id = content.start.dishID,
              self.content.days[day].meals[meal].id == content.start.mealID
            {
              self.content.days[day].meals[meal].dishes.removeAll { $0.id != id }
            }
          }
        }
      }
      for day in content.days {
        for meal in day.meals {
          keys[meal.id] = UUID()
          for dish in meal.dishes { keys[dish.id] = UUID() }
        }
      }
      if let arranging = staged?.arranging,
        let snapshot = arranging.snapshot(content: self.content, key: key, image: photos.load)
      {
        arrangement = (snapshot, arranging.start(snapshot, key: key))
      }
      if content.start.sheet == true {
        sheetID = bandMeal?.id
        sheetAutoFeeling = content.start.feeling.map(key)
      }
      if !self.usesStagedControls || content.start.mealRemoval?.layer != .menu {
        wholeRemoval = content.start.mealRemoval
      }
      if content.start.removedMeal == true { notice = .init(message: .stripRemoved) }
      if let outcome = staged?.outcome { notice = outcome.notice }
      if writeResult == .added, let meal = content.start.mealID {
        command = .init(mealID: meal, dishID: content.start.dishID, kind: .addedDish)
        notice = RecordWords.writeAddedNotice(count: addedCount, timed: false)
      }
      if let picker = staged?.placePicker {
        fixturePlacePicker = picker
        placeMeal = content.meal(id: picker.mealID)?.1
      }
      if let removing = content.start.removing, let (meal, _) = findDish(removing) {
        requestRemoval(key(removing), from: meal.id)
      }
      if let id = content.start.mealID, let start = content.start.memo,
        let (day, meal) = self.content.meal(id: id)
      {
        editMemo(
          meal, title: RecordWords.when(day: day.title, clock: meal.time, style: .review),
          start: start)
      }
      if let id = content.start.editing, let (meal, dish) = findDish(id) {
        let field: DaysField? =
          switch content.start.field {
          case "name": .name
          case "memo": .memo
          default: nil
          }
        edit(meal, dish, field: field, atLaunch: true, fixture: staged?.cardStart)
      }
    }

    var bandMeal: DaysMeal? {
      fixtureBandMealID.flatMap { content.meal(id: $0)?.1 }
        ?? content.currentMeal ?? content.days.first?.meals.first
    }

    /// Uses the same date and sync ordering as the live band.
    func bandCaption(_ meal: DaysMeal) -> String {
      RecordWords.stripCaption(
        current: meal.current, when: bandWhen(meal), status: bandStatus(meal))
    }

    var offersPicking: Bool { stage >= 8 }

    func ways(for origin: RecordWayRows.Origin) -> RecordWayRows? {
      guard stage >= 7 else { return nil }
      return RecordWayRows(origin: origin, offersPicking: offersPicking, choose: { _ in })
    }

    func keptDetail(_ meal: DaysMeal) -> String? {
      guard writeResult == .kept else { return nil }
      if addedMeals > 1 { return "" }
      return RecordWords.keptDetail(
        place: meal.place, count: meal.dishes.count, saved: addedCount, placeChanged: false,
        status: bandStatus(meal))
    }

    /// Uses the band's compact date alongside a meal's time.
    private func bandWhen(_ meal: DaysMeal) -> String {
      RecordWords.bandWhen(
        clock: meal.time,
        day: content.meal(id: meal.id).flatMap { RecordWords.dayKey($0.0.id) }, today: today)
    }

    /// Keeps the question's time and pending status together.
    func bandQuestion(_ meal: DaysMeal) -> (place: String, suffix: String) {
      let place = RecordWords.questionPlace(name: meal.place, kind: meal.placeKind)
      let status =
        meal.dishes.contains { $0.unsent == true } ? String(localized: .mealUnsent) : nil
      let suffix = RecordWords.line([bandWhen(meal), status])
      return (place, suffix.isEmpty ? "" : RecordWords.separator + suffix)
    }

    /// Reads the sync status for the sample's ordinary band.
    private func bandStatus(_ meal: DaysMeal) -> String? {
      guard let sync = content.sync, meal.dishes.contains(where: { $0.unsent == true })
      else { return nil }
      return String(localized: sync.bandStatus(question: false))
    }

    func finishSync() {
      for day in content.days.indices {
        for meal in content.days[day].meals.indices {
          for dish in content.days[day].meals[meal].dishes.indices {
            content.days[day].meals[meal].dishes[dish].unsent = nil
          }
        }
      }
      content.sync?.progress = .init(kind: .done)
      content.sync?.canChangePhone =
        content.sync?.elsewhere == nil && content.sync?.incompatible == nil
    }

    func openBandMeal(_ meal: DaysMeal) {
      reviewFeelings.leave()
      sheetAutoFeeling = nil
      autoOpenSingle = meal.asks == true && meal.dishes.count == 1
      if autoOpenSingle, let dish = meal.dishes.first { sheetAutoFeeling = key(dish.id) }
      if let (day, index) = mealIndices(meal.id) { content.days[day].meals[index].asks = nil }
      sheetID = meal.id
    }

    var sheet: DaysMeal? { sheetID.flatMap { content.meal(id: $0)?.1 } }
    var covered: Bool {
      sheet != nil || card != nil || viewer != nil || reviewFeelings.active != nil
        || arrangement != nil
    }

    var reviewActions: DaysReviewActions {
      var actions = DaysReviewActions(
        photo: { [weak self] _, dish, source, returnFrame, selected in
          self?.openPhoto(dish, at: source, returnFrame: returnFrame, selected: selected)
        },
        edit: { [weak self] meal, dish, field in
          self?.reviewFeelings.leave()
          self?.edit(meal, dish, field: field)
        },
        memo: { [weak self] meal, title in self?.editMemo(meal, title: title) },
        feeling: { [weak self] surface, meal, dish, frame in
          guard let self else { return }
          feelingSurface = surface
          feelingFrame = frame
          reviewFeelings.open(
            item: key(dish.id), name: dish.name ?? "", actions: actions(for: meal),
            surface: surface)
        },
        feelingItem: { [weak self] surface in
          guard let self, let active = reviewFeelings.active, active.surface == surface else {
            return nil
          }
          return keys.first { $0.value == active.item }?.key
        },
        feelingSession: reviewFeelings.active.map(ObjectIdentifier.init),
        feelingAnchor: { [weak self] surface, frame in
          guard let self, feelingSurface == surface else { return }
          if feelingFrame != frame { feelingFrame = frame }
        },
        closeFeeling: { [weak self] in self?.reviewFeelings.leave(on: $0) },
        retainFeelings: { [weak self] surface, ids in
          guard let self else { return }
          reviewFeelings.retainItems(Set(ids.compactMap { keys[$0] }), on: surface)
        },
        fixtureNativeDishMenu: usesStagedControls ? content.start.menu : nil,
        fixtureMenu: usesStagedControls || content.start.sheet == true ? nil : content.start.menu,
        fixtureFeeling: content.start.sheet == true ? nil : content.start.feeling,
        removeDish: content.start.removalEnabled == true
          ? { [weak self] meal, dish in
            guard let self else { return }
            requestRemoval(key(dish.id), from: meal.id)
          } : nil,
        mealMenuAnchor: { [weak self] frame in self?.mealMenuFrame = frame })
      if usesStagedControls {
        actions.mealMenu = { [weak self] meal in
          .init(
            add: self?.ways(for: meal.current ? .currentMeal : .earlierMeal),
            place: { self?.placeMeal = meal },
            memo: {
              let day = self?.content.meal(id: meal.id)?.0.title
              let title = RecordWords.when(day: day, clock: meal.time, style: .review)
              self?.editMemo(meal, title: title)
            },
            arrange: self?.canArrange(meal) == true ? { self?.openArrangement(meal) } : nil,
            remove: { self?.wholeRemoval = .init(mealId: meal.id, layer: .confirm) })
        }
        actions.arrangeDish = { [weak self] meal, dish in self?.openArrangement(meal, dish: dish) }
        actions.separateDish = { _, _ in }
        return actions
      }
      let show: (DaysMeal, RecordMealMenuAnchor) -> Void = { [weak self] meal, anchor in
        self?.openMealMenu(meal, anchor: anchor)
      }
      if content.start.removalEnabled == true { actions.showMealMenu = show }
      if wholeRemoval?.layer != .confirm { actions.showRailMealMenu = show }
      return actions
    }

    func canArrange(_ meal: DaysMeal) -> Bool {
      guard let entry = arrangementEntries[meal.id] else { return false }
      return meal.dishes.count > 1 || meal.dishes.contains(where: \.isGrouped)
        || entry.before != nil || entry.after != nil
    }

    func openArrangement(_ meal: DaysMeal, dish: DaysDish? = nil) {
      guard let entry = arrangementEntries[meal.id],
        let snapshot = entry.snapshot(content: content, key: key, image: photos.load)
      else { return }
      firstArrangementShown = false
      reviewFeelings.leave()
      sheetFeelings.leave()
      let id = dish.map { key($0.id) }
      arrangement = (snapshot, .init(selected: id.map { [$0] } ?? [], scrollTo: id))
    }

    private func openMealMenu(_ meal: DaysMeal, anchor: RecordMealMenuAnchor) {
      mealMenuFrame = anchor
      wholeRemoval = .init(mealId: meal.id, layer: .menu)
    }

    func actions(for meal: DaysMeal) -> DishSheetActions {
      .init(
        edit: { [weak self] id in
          guard let self, let (_, dish) = findDish(id) else { return }
          edit(meal, dish, field: nil)
        },
        beginFeeling: { [weak self] id in
          guard let self, let (_, dish) = findDish(id) else { return .failure(.gone) }
          return .success(.fixture(item: id, initial: dish.feeling))
        },
        writeFeeling: { [weak self] round, feeling, _ in
          guard let self, let (_, dish) = findDish(round.item) else { return .gone }
          changeDish(dish.id, meal: meal.id) { $0.feeling = feeling }
          return .saved
        },
        endFeeling: { _ in },
        editName: { [weak self] id in
          guard let self, let (_, dish) = findDish(id) else { return }
          edit(meal, dish, field: .name)
        })
    }

    /// Makes a print from a sample dish and its first photo.
    func print(_ dish: DaysDish, full: Bool = false) -> RecordMealPrint {
      .init(
        id: key(dish.id), photoAbsent: dish.photo.state == .none,
        isGrouped: dish.isGrouped,
        photoWait: dish.photo.state == .ready ? nil : dish.photo.state,
        unsent: dish.unsent == true,
        name: dish.name ?? "", feeling: dish.feeling,
        image: photos.load(dish.photo, print: !full)?.cgImage)
    }

    func openPhoto(_ id: UUID, at source: CGRect?, returnFrame: @escaping () -> CGRect?) {
      guard let (_, dish) = findDish(id) else { return }
      openPhoto(dish, at: source, returnFrame: returnFrame)
    }

    private func openPhoto(
      _ dish: DaysDish, at source: CGRect?, returnFrame: @escaping () -> CGRect?,
      selected: ((String) -> Void)? = nil
    ) {
      var print = photoPrint(dish, photo: dish.selectedPhoto, full: true)
      print.gallery = gallery(dish)
      if let selected {
        let ids = Dictionary(
          uniqueKeysWithValues: zip(print.gallery.map(\.id), dish.photos.map(\.id)))
        print.gallerySelected = { id in
          if let photo = ids[id] { selected(photo) }
        }
      }
      viewer = .init(print: print, source: source, returnFrame: returnFrame)
    }

    /// Makes a print from the selected photo of a sample dish.
    private func photoPrint(_ dish: DaysDish, photo: DaysPhoto, full: Bool) -> RecordMealPrint {
      RecordMealPrint(
        id: key(dish.id + ":" + photo.id), photoWait: photo.state,
        name: dish.name ?? "", image: photos.load(photo, print: !full)?.cgImage)
    }

    func removalPrints(_ meal: DaysMeal) -> [RecordRemoveMealSheet.Print] {
      meal.dishes.flatMap { dish -> [RecordRemoveMealSheet.Print] in
        if dish.photos.isEmpty {
          return [.init(photo: print(dish), inRoll: false, hasPhotoLink: false)]
        }
        return dish.photos.map { photo in
          .init(photo: photoPrint(dish, photo: photo, full: false), inRoll: dish.inRoll == true)
        }
      }
    }

    private func gallery(_ dish: DaysDish) -> [RecordMealPrint] {
      guard dish.photos.count > 1 else { return [] }
      return dish.photos.map { photoPrint(dish, photo: $0, full: true) }
    }

    private func cardPrint(_ dish: DaysDish) -> RecordMealPrint {
      var result = print(dish, full: true)
      result.gallery = gallery(dish)
      return result
    }

    func requestRemoval(_ id: UUID, from mealID: String) {
      guard content.start.removalEnabled == true else {
        remove(id, from: mealID)
        return
      }
      guard let (meal, dish) = findDish(id), meal.id == mealID else { return }
      content.start.menu = nil
      itemRemoval = .init(
        item: id, meal: mealID,
        confirmation: .init(
          inRoll: dish.inRoll == true, removesMealMemo: meal.dishes.count == 1 && meal.memo != nil,
          photoCount: dish.photos.count,
          writtenGroupCount: dish.hasWrittenWithoutPhoto == true ? dish.memberCount : nil))
    }

    func remove(_ id: UUID, from mealID: String) {
      guard let (_, dish) = findDish(id), let (day, index) = mealIndices(mealID) else { return }
      content.days[day].meals[index].dishes.removeAll { $0.id == dish.id }
      if content.days[day].meals[index].dishes.isEmpty { removeMeal(mealID) }
    }

    func removeMeal(_ mealID: String) {
      guard let (day, index) = mealIndices(mealID) else { return }
      wholeRemoval = nil
      itemRemoval = nil
      if content.start.removalEnabled == true {
        notice = AppNotice(message: .stripRemoved, timed: true)
      }
      content.days[day].meals.remove(at: index)
      if content.days[day].meals.isEmpty { content.days.remove(at: day) }
      if sheetID == mealID { sheetID = nil }
      if content.days.isEmpty { content.state = .empty }
    }

    func choosePlace(_ place: RecordPlace, meal: DaysMeal) {
      guard let (day, index) = mealIndices(meal.id) else { return }
      switch place {
      case .home:
        content.days[day].meals[index].place = RecordWords.place(.home).name
        content.days[day].meals[index].placeKind = .home
      case .noPlace:
        content.days[day].meals[index].place = RecordWords.place(.noPlace).name
        content.days[day].meals[index].placeKind = .none
      default: break
      }
    }

    func closePlacePicker() {
      if fixturePlacePicker?.fromSheet == true { sheetID = fixturePlacePicker?.mealID }
      fixturePlacePicker = nil
      placeMeal = nil
    }

    private func editMemo(_ meal: DaysMeal, title: String, start: String? = nil) {
      guard card == nil else { return }
      let original = meal.memo ?? ""
      let words =
        start == "discarding"
        ? String(original.unicodeScalars.prefix { $0.value != 0x3001 }) : original
      card = DishCardRequest(
        mealMemo: .init(
          title: title, place: meal.place, placeKind: meal.placeKind,
          photos: meal.dishes, image: photos.load),
        initial: .init(memo: words, focus: start == "writing" ? .memo : nil),
        original: .init(memo: original), problem: start == "discarding" ? .discard : nil,
        staticFixture: start != nil,
        freezesMotion: start != nil && LaunchOptions.freezesPatternMotion,
        shown: { [weak self] in self?.firstCardShown = true },
        save: { [weak self] draft, _ in
          guard let self, let (day, index) = mealIndices(meal.id) else { return .gone }
          do {
            let words = try normalizeMealMemo(draft.memo)
            content.days[day].meals[index].memo = words
            content.days[day].meals[index].memoExcerpt = mealMemoExcerpt(words)
            return .saved
          } catch {
            return .failed
          }
        },
        discard: {},
        closed: { [weak self] id, _ in
          if self?.card?.id == id { self?.card = nil }
        })
    }

    private func edit(
      _ meal: DaysMeal, _ dish: DaysDish, field: DaysField?, atLaunch: Bool = false,
      fixture: StagedDaysScene.CardStart? = nil
    ) {
      guard card == nil else { return }
      let draft = DishCardDraft(
        name: dish.name ?? "", memo: dish.memo ?? "", feeling: dish.feeling,
        focus: field.map { $0 == .name ? .name : .memo })
      var shown = dish
      if let picked = fixture?.picked {
        shown.photo = .init(id: picked, state: .ready, aspectRatio: 1)
      }
      let request = DishCardRequest(
        photo: cardPrint(shown),
        initial: draft,
        original: fixture?.before?.draft,
        scrollToEnd: atLaunch && content.start.cardScrollEnd == true,
        problem: fixture?.discarding == true ? .discard : nil,
        staticFixture: atLaunch, freezesMotion: atLaunch && LaunchOptions.freezesPatternMotion,
        choosePhoto: stage >= 8 && dish.photo.state == .none ? {} : nil,
        photoPicked: fixture?.picked != nil,
        photoChoiceWait: fixture?.refused == .loading
          ? .loading : fixture?.refused == .failed ? .failed : nil,
        notice: fixture?.refused == .recorded ? AppNotice(message: .pickRecorded) : nil,
        dismissNotice: { [weak self] in self?.card?.notice = nil },
        shown: { [weak self] in self?.firstCardShown = true },
        save: { [weak self] value, _ in
          guard let self, findDish(dish.id) != nil else { return .gone }
          changeDish(dish.id, meal: meal.id) {
            $0.name = value.name
            $0.memo = value.memo
            $0.feeling = value.feeling
          }
          return .saved
        }, discard: {},
        closed: { [weak self] id, _ in
          if self?.card?.id == id { self?.card = nil }
        })
      card = request
    }

    func key(_ id: String) -> UUID {
      if let key = keys[id] { return key }
      let key = UUID()
      keys[id] = key
      return key
    }

    private func findDish(_ id: UUID) -> (DaysMeal, DaysDish)? {
      keys.first { $0.value == id }.flatMap { findDish($0.key) }
    }

    private func findDish(_ id: String) -> (DaysMeal, DaysDish)? {
      for day in content.days {
        for meal in day.meals {
          if let dish = meal.dishes.first(where: { $0.id == id }) { return (meal, dish) }
        }
      }
      return nil
    }

    private func mealIndices(_ mealID: String) -> (Int, Int)? {
      for (day, date) in content.days.enumerated() {
        if let index = date.meals.firstIndex(where: { $0.id == mealID }) { return (day, index) }
      }
      return nil
    }

    private func changeDish(_ id: String, meal: String, change: (inout DaysDish) -> Void) {
      guard let (day, row) = mealIndices(meal),
        let item = content.days[day].meals[row].dishes.firstIndex(where: { $0.id == id })
      else { return }
      change(&content.days[day].meals[row].dishes[item])
    }
  }

  /// The sample photos of the patterns, from the folder that is kept out of git.
  final class DaysFixturePhotos {
    private let cache: NSCache<NSString, UIImage> = {
      let cache = NSCache<NSString, UIImage>()
      cache.totalCostLimit = 56 * 1_024 * 1_024
      return cache
    }()

    func load(_ photo: DaysPhoto, print: Bool) -> UIImage? {
      guard photo.state == .ready else { return nil }
      let name = "record-fixture-" + (print ? "print-" : "") + (photo.fixtureAsset ?? photo.id)
      if let image = cache.object(forKey: name as NSString) { return image }
      let image =
        Bundle.main.url(forResource: name, withExtension: "jpg")
        .flatMap { UIImage(contentsOfFile: $0.path) }
        ?? plain(
          print: print, ratio: photo.id.hasPrefix("mixed-ratio-") ? photo.aspectRatio : 0.75)
      let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
      cache.setObject(image, forKey: name as NSString, cost: bytes)
      return image
    }

    /// Stands in for a photo that is not on this Mac. The photos are kept out of git, so a fresh
    /// checkout (CI) has none, and the screens would wait for them forever.
    private func plain(print: Bool, ratio: CGFloat) -> UIImage {
      let size = print ? CGSize(width: 360, height: 360) : CGSize(width: 900, height: 900 / ratio)
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      return UIGraphicsImageRenderer(size: size, format: format).image { context in
        UIColor(Color.inkSecondary).setFill()
        context.fill(CGRect(origin: .zero, size: size))
      }
    }
  }
  /// Draws the menu in the static review fixture, where an OS menu cannot be held open.
  struct DaysReviewFixtureMenu: View {
    let edit: () -> Void
    var remove: (() -> Void)?

    var body: some View {
      if let remove {
        DrawnMenu(style: .shownRemoval, edit: edit, remove: remove)
          .frame(width: 224)
          .offset(y: 104)
      } else {
        Button(action: edit) {
          Label {
            Text(.dishEdit)
          } icon: {
            HonomeIcon(.edit, size: .row)
          }
          .textStyle(Tokens.Typography.body)
          .foregroundStyle(.ink)
          .padding(.horizontal, Tokens.Space.space5)
          .frame(width: 174, height: 48, alignment: .leading)
          .modifier(GlassPanel(ground: .page, capsule: true))
        }
        .buttonStyle(.plain)
        .offset(y: 48)
      }
    }
  }
#endif
