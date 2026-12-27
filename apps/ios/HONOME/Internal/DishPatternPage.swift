#if INTERNAL
  import HONOMEAPI
  import HONOMEDesign
  import HONOMEInternal
  import HONOMEShell
  import HONOMEStore
  import SwiftUI

  private struct DishPatternValues: Decodable {
    struct Start: Decodable {
      struct Words: Decodable {
        let name: String?
        let memo: String?
        let feeling: String?

        var draft: DishCardDraft {
          .init(
            name: name ?? "", memo: memo ?? "",
            feeling: feeling.flatMap(DishFeeling.init(rawValue:)))
        }
      }

      let writing: String?
      let before: Words?
      let discarding: Bool?
      let scrolled: Bool?
    }

    let meal: RecordPatternValues.Meal
    let editing: String?
    let dishMenu: String?
    let feelingOpen: String?
    let cardStart: Start?
    let cardTrouble: String?
  }

  /// Local in-memory values make the same parts operable independently of storage.
  struct DishPatternPage: View {
    let pattern: RecordPattern
    @State private var shell = ShellModel()
    @State private var fixture: DishPatternValues?
    @State private var prints: [RecordMealPrint] = []
    @State private var memos: [UUID: String] = [:]
    @State private var originals: [UUID: CGImage] = [:]
    @State private var card: DishCardRequest?
    @State private var initialFeeling: UUID?
    @State private var menu: UUID?
    @State private var photo: UUID?
    @State private var place: DishCardPlace?
    @State private var ready = false
    @State private var showingSheet = true
    @State private var mealID = UUID()
    @State private var endedFeelingRounds = 0
    @State private var feelingTimerReplayed = false

    private func hasOption(_ option: String) -> Bool {
      ProcessInfo.processInfo.arguments.contains(option)
    }

    var body: some View {
      Group {
        if let fixture {
          MainTabs(
            model: shell, showsPatternSettings: true, showsPatternMeal: showingSheet,
            pausesNotices: card != nil
          )
          .overlay {
            if showingSheet { sheet(fixture) }
            if let photo, let print = prints.first(where: { $0.id == photo }) {
              var full: RecordMealPrint {
                var copy = print
                copy.image = originals[photo] ?? print.image
                return copy
              }
              RecordMealViewer(print: full, close: { self.photo = nil })
            }
          }
        } else {
          PaperBackground()
        }
      }
      .background { DishCardPresentation(request: card) }
      .overlay(alignment: .top) {
        #if targetEnvironment(simulator)
          if feelingTimerReplayed {
            UITestSignal("tests.dish.feelingEndCount", String(endedFeelingRounds))
              .allowsHitTesting(false)
          }
        #endif
      }
      .task { await load() }
      .task {
        if hasOption("-dish-test-feeling-deadline") { await replayFeelingDeadline() }
      }
      .marksPatternShown(when: ready)
    }

    private func sheet(_ fixture: DishPatternValues) -> some View {
      let meal = fixture.meal
      let kind = String(localized: meal.now ? .mealNow : .mealEarlier)
      let count = JapaneseCounter.join(prints.count, counter: String(localized: .mealDishes))
      let caption = [kind, meal.day.label + " " + (prints.last?.time ?? ""), count].joined(
        separator: " · ")
      return RecordMealSheet(
        title: place?.label ?? meal.place.label, caption: caption, current: meal.now,
        muted: place?.muted ?? (meal.place.type == "none"),
        unsentCount: prints.filter(\.unsent).count, prints: prints, menuItem: menu,
        close: { showingSheet = false }, add: {}, changePlace: {},
        show: { photo = $0 }, remove: { _ in },
        dishActions: DishSheetActions(
          edit: { open($0, fixture: fixture) },
          beginFeeling: { item in
            guard let print = prints.first(where: { $0.id == item }) else { return .failure(.gone) }
            return .success(.fixture(item: item, initial: print.feeling))
          },
          writeFeeling: { round, feeling, _ in
            guard let index = prints.firstIndex(where: { $0.id == round.item }) else {
              return .gone
            }
            prints[index].feeling = feeling
            return .saved
          },
          endFeeling: { _ in }),
        initiallyOpenFeeling: initialFeeling)
    }

    private func load() async {
      guard fixture == nil,
        let url = Bundle.main.url(forResource: "RecordPatterns", withExtension: "json"),
        let fixture = try? RecordPatternFixture.decode(
          DishPatternValues.self, scene: pattern.rawValue, from: url)
      else { return }
      let meal = fixture.meal
      var tiles: [RecordMealPrint] = []
      var photos: [UUID: CGImage] = [:]
      for dish in meal.dishes {
        let id = UUID()
        let whole = await picture("record-fixture-" + dish.photo.key, pixels: 2048)
        let square = await picture("record-fixture-print-" + dish.photo.key, pixels: 400)
        photos[id] = whole
        memos[id] = dish.memo
        tiles.append(
          RecordMealPrint(
            id: id, time: dish.time, unsent: dish.sync == "waiting", name: dish.name ?? "",
            feeling: dish.feeling.flatMap(DishFeeling.init(rawValue:)), image: square ?? whole))
      }
      func item(_ key: String?) -> UUID? {
        guard let key, let index = meal.dishes.firstIndex(where: { $0.id == key }) else {
          return nil
        }
        return tiles[index].id
      }
      originals = photos
      prints = tiles
      place = DishCardPlace(label: meal.place.label, muted: meal.place.type == "none")
      initialFeeling = item(fixture.feelingOpen)
      menu = item(fixture.dishMenu)
      self.fixture = fixture
      if let editing = item(fixture.editing) {
        open(editing, fixture: fixture, atLaunch: true)
      } else {
        ready = true
      }
    }

    private func picture(_ name: String, pixels: Int) async -> CGImage? {
      guard let url = Bundle.main.url(forResource: name, withExtension: "jpg") else { return nil }
      return await RecordImages.thumbnail(url, maxPixels: pixels)
    }

    private func open(_ id: UUID, fixture: DishPatternValues, atLaunch: Bool = false) {
      guard let index = prints.firstIndex(where: { $0.id == id }) else { return }
      let meal = fixture.meal
      menu = nil
      var print = prints[index]
      print.image = originals[id] ?? print.image
      let start = atLaunch ? fixture.cardStart : nil
      var draft = DishCardDraft(
        name: print.name, memo: memos[id] ?? "", feeling: print.feeling,
        focus: start?.writing.map { $0 == "name" ? .name : .memo })
      var original = start?.before?.draft
      if hasOption("-dish-test-place-unavailable") {
        original = draft
        draft.place = DishCardPlace(
          label: String(localized: .placeHome),
          selection: .init(mealID: mealID, place: .home, parentDecisionID: nil))
      }
      let problem: DishCardProblem?
      switch atLaunch ? fixture.cardTrouble : nil {
      case "failed": problem = .failed
      case "gone": problem = .gone
      default: problem = start?.discarding == true ? .discard : nil
      }
      let observed = place ?? DishCardPlace(label: meal.place.label)
      let areaName = String(localized: .Development.dishPatternArea)
      var request = DishCardRequest(
        photo: print,
        when: meal.day.label + " " + print.time + String(localized: .mealTakenAt),
        initial: draft, observedPlace: observed, original: original,
        scrollToEnd: start?.scrolled == true, problem: problem,
        staticFixture: atLaunch, freezesMotion: atLaunch && LaunchOptions.freezesPatternMotion,
        startsAtPlace: atLaunch && pattern == .dishPlace,
        shown: { ready = true },
        save: { value, _ in
          if hasOption("-dish-test-place-unavailable"), value.place != nil {
            return .placeSelectionRequired
          }
          let result = try? JSONSerialization.data(withJSONObject: [
            "name": value.name, "memo": value.memo,
          ])
          if (result?.count ?? 0) > RecordLimits.operationBytes { return .tooLong }
          guard let index = prints.firstIndex(where: { $0.id == id }) else { return .gone }
          prints[index].name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
          memos[id] = value.memo
          prints[index].feeling = value.feeling
          if let selected = value.place { place = selected }
          if hasOption("-dish-test-queue-card"), atLaunch {
            memos[id] = "next draft"
            open(id, fixture: fixture)
            try? await Task.sleep(for: .milliseconds(250))
          }
          return .saved
        },
        discard: {
          if hasOption("-dish-test-slow-discard") {
            try await Task.sleep(for: .seconds(5))
          }
          if hasOption("-dish-discard-unavailable") { throw CocoaError(.fileWriteOutOfSpace) }
        },
        closed: { requestID, _ in
          if card?.id == requestID { card = nil }
        })
      if meal.now, !hasOption("-dish-test-place-unavailable") {
        request.placePicker = { selection, select, close in
          AnyView(
            RecordMealPlacePicker(
              count: meal.dishes.count, selected: selection.selection?.place,
              area: nil, catalog: nil, fixedAreaName: areaName,
              fixedAreaSelected: selection.selection?.place == .noPlace, close: close,
              select: { place in
                let home = place == .home
                select(
                  DishCardPlace(
                    label: home ? String(localized: .placeHome) : areaName,
                    selection: .init(mealID: mealID, place: place, parentDecisionID: nil)))
              }))
        }
      }
      card = request
    }

    /// Lets an already-awake deadline resume after leaving, even though its task was cancelled.
    private func replayFeelingDeadline() async {
      var awake: CheckedContinuation<Void, Never>?
      let model = DishFeelingPanelModel { _ in
        await withCheckedContinuation { awake = $0 }
      }
      let item = UUID()
      model.open(
        item: item, name: "",
        actions: .init(
          edit: { _ in },
          beginFeeling: { .success(.fixture(item: $0, initial: nil)) },
          writeFeeling: { _, _, _ in .saved },
          endFeeling: { _ in endedFeelingRounds += 1 }))
      while model.active == nil, !Task.isCancelled { await Task.yield() }
      guard let session = model.active else { return }
      try? await Task.sleep(for: FeelingRound<DishFeeling>.pressGuard + .milliseconds(10))
      guard !Task.isCancelled else { return }
      model.choose(.love, in: session)
      while awake == nil, !Task.isCancelled { await Task.yield() }
      let timer = session.timer
      model.leave()
      awake?.resume()
      await timer?.value
      // The two possible finish tasks run on the same actor after being queued.
      try? await Task.sleep(for: .milliseconds(50))
      feelingTimerReplayed = true
    }
  }
#endif
