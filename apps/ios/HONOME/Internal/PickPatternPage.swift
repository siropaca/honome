#if INTERNAL
  import HONOMEDesign
  import HONOMEDomain
  import HONOMEShell
  import SwiftUI

  /// The stage 8 patterns of choosing photos: the page of the photos chosen, over the same page the
  /// live flow is to use, and the stand-in for iOS's picker. Nothing is read or saved.
  struct PickPatternPage: View {
    private let library: PickLibrary?
    @State private var sample: PickSample?
    @State private var choosing = true

    init(name: String) {
      guard let fixtures = Self.fixtures else { fatalError("Could not load the pick patterns") }
      library = fixtures.libraries[name]
      let scene = fixtures.picks[name]
      guard library != nil || scene != nil else { fatalError("Unknown pick pattern: \(name)") }
      _sample = State(initialValue: scene.map(PickSample.init))
    }

    var body: some View {
      if let library {
        behind(library)
          .sheet(isPresented: $choosing) {
            PickLibraryStandIn(
              photos: Self.photos(around: library.chosen), chosen: library.chosen
            )
            .interactiveDismissDisabled()
            .marksPatternShown()
          }
      } else if let sample {
        page(sample)
      }
    }

    /// What the picker rises over: the page it was opened from, or the paper of a dish's card.
    @ViewBuilder private func behind(_ library: PickLibrary) -> some View {
      if let over = library.over {
        DaysPatternPage(stage: 8, path: "/days/\(over)")
      } else {
        PaperBackground().ignoresSafeArea()
      }
    }

    private func page(_ sample: PickSample) -> some View {
      RecordPickPage(
        state: sample.pageState,
        actions: .init(
          changeName: { sample.rename($0, to: $1) },
          focusName: { sample.focus($0, $1) },
          enlarge: { sample.enlarged = $0 },
          arrange: { sample.arrange($0, dish: $1) },
          leaveOut: { sample.change($0) { $0.standing = .leftOut } },
          putBack: { sample.change($0) { $0.standing = .chosen } },
          save: { sample.askToSaveWithout() },
          saveWithout: { _ in sample.state.asksToSaveWithout = false },
          dismissNotice: { sample.state.notice = nil }),
        startMeal: sample.startMeal, freezesMotion: LaunchOptions.freezesPatternMotion,
        shown: { sample.pageShown = true }
      )
      .overlay {
        if let arrangement = sample.arrangement {
          ArrangeMeal(
            snapshot: arrangement.snapshot, start: arrangement.start, commit: { _, _ in true },
            close: { sample.arrangement = nil }, shown: { sample.arrangementShown = true })
        } else if let enlarged = sample.enlarged {
          RecordPickViewer(
            dishes: sample.state.chosen, opening: enlarged,
            focusedDish: sample.state.focusedDish,
            freezesMotion: LaunchOptions.freezesPatternMotion,
            actions: .init(
              changeName: { sample.rename($0, to: $1) }, focusName: { sample.focus($0, $1) }),
            close: { _ in
              sample.state.focusedDish = nil
              sample.enlarged = nil
            })
        }
      }
      .marksPatternShown(
        when: sample.pageShown && (sample.arrangement == nil || sample.arrangementShown))
    }

    /// The photos around those chosen, which stand clear of the buttons over the last row.
    private static func photos(around chosen: [String]) -> [(key: String, image: UIImage?)] {
      let photos = DaysFixturePhotos()
      let others = [
        "ramen", "gyoza", "sashimi", "redWine", "fruit", "herbCocktail", "yakitori", "izakaya",
        "spritz", "beer", "pouredWine", "tea", "wineByLamp", "whisky", "latte", "udon", "coffee",
      ].filter { !chosen.contains($0) }
      let before = max(0, 15 - chosen.count)
      return (others.prefix(before) + chosen + others.dropFirst(before)).prefix(18).map { key in
        (key, photos.load(.init(id: key, state: .ready, aspectRatio: 1), print: true))
      }
    }

    private struct Fixtures: Decodable {
      let picks: [String: PickScene]
      let libraries: [String: PickLibrary]
    }

    private static let fixtures = try? JSONDecoder().decode(
      Fixtures.self, from: Data(DaysPatternData.stageEightJSON.utf8))
  }

  private struct PickLibrary: Decodable {
    let chosen: [String]
    let over: String?
  }

  private struct PickScene: Decodable {
    let content: DaysContent
    let startMeal: String?
    let arranging: StageSixArrangeFixture?
    let arrangements: [String: StageSixArrangeFixture]
    let outcome: ArrangeOutcomeFixture?
    let startTimes: Bool?
    let titleOpensArrange: Bool?
    let addsToMeal: Bool?
    let undated: String?
    let leftOut: [String]?
    let recorded: [String]?
    /// Each dish that looks like another, with the other.
    let similar: [String: String]?
    let loading: Int?
    let unread: Int?
    let asksToSaveWithout: Bool?
    /// The other photos of a dish that has several.
    let morePhotos: [String: [String]]?
    let writing: String?
    let enlarged: String?
  }

  @Observable
  private final class PickSample {
    var state: RecordPickPageState
    let startMeal: UUID?
    var arrangement: (snapshot: ArrangeMealSnapshot, start: ArrangeMealStart)?
    var enlarged: UUID?
    /// The name being written is the one under the large photo while one is open.
    var pageState: RecordPickPageState {
      var page = state
      if enlarged != nil { page.focusedDish = nil }
      return page
    }
    var pageShown = false
    var arrangementShown = false
    private let scene: PickScene
    private let keys: [String: UUID]
    private let photos = DaysFixturePhotos()

    init(_ scene: PickScene) {
      self.scene = scene
      let meals = scene.content.days.flatMap(\.meals)
      let keys = Dictionary(
        uniqueKeysWithValues: meals.flatMap { [$0.id] + $0.dishes.map(\.id) }.map { ($0, UUID()) })
      self.keys = keys
      let photos = photos
      startMeal = scene.startMeal.flatMap { keys[$0] }
      state = .init(
        meals: scene.content.days.flatMap { day in
          day.meals.map { meal in
            Self.meal(
              meal, on: day.id, scene: scene, key: { keys[$0] ?? UUID() },
              image: { photos.load($0, print: true)?.cgImage })
          }
        },
        arrangeFrom: scene.titleOpensArrange == true ? .title : .line,
        focusedDish: scene.writing.flatMap { keys[$0] },
        notice: scene.outcome?.notice, loading: scene.loading ?? 0, unread: scene.unread ?? 0,
        asksToSaveWithout: scene.asksToSaveWithout == true)
      enlarged = scene.enlarged.flatMap { keys[$0] }
      if let arranging = scene.arranging, let snapshot = snapshot(arranging) {
        arrangement = (snapshot, arranging.start(snapshot, key: key))
      }
    }

    private func key(_ id: String) -> UUID { keys[id] ?? UUID() }

    private func snapshot(_ fixture: StageSixArrangeFixture) -> ArrangeMealSnapshot? {
      fixture.snapshot(content: scene.content, key: key, image: photos.load)
    }

    private static func meal(
      _ meal: DaysMeal, on day: String, scene: PickScene, key: (String) -> UUID,
      image: (DaysPhoto) -> CGImage?
    ) -> RecordPickPageState.Meal {
      let entry = scene.arrangements[meal.id]
      let heading = RecordWords.dayKey(day).map {
        dayHeading($0, today: DayKey(y: 2026, m: 12, d: 28))
      }
      func print(_ dish: DaysDish) -> RecordMealPrint {
        RecordMealPrint(id: key(dish.id), image: image(dish.photo))
      }
      let title: RecordPickPageState.Title =
        if scene.addsToMeal == true, let heading {
          .earlier(day: RecordWords.dayWords(heading))
        } else {
          .fresh(day: heading == .today ? nil : heading.map(RecordWords.dayWords))
        }
      return .init(
        id: key(meal.id), title: title,
        place: .init(name: meal.place, kind: meal.placeKind),
        placeNote: scene.undated == meal.id ? .pickUndated : nil,
        time: scene.startTimes == true ? meal.time : nil,
        dishes: meal.dishes.map { dish in
          .init(
            print: print(dish),
            more: (scene.morePhotos?[dish.id] ?? []).map {
              .init(
                id: UUID(), image: image(.init(id: $0, state: .ready, aspectRatio: 1)))
            },
            name: dish.name ?? "",
            standing: scene.leftOut?.contains(dish.id) == true
              ? .leftOut : scene.recorded?.contains(dish.id) == true ? .recorded : .chosen,
            similar: scene.similar?[dish.id].flatMap { other in
              meal.dishes.first { $0.id == other }.map(print)
            })
        },
        canArrange: scene.addsToMeal != true
          && (meal.dishes.count > 1 || entry?.before != nil || entry?.after != nil))
    }

    func askToSaveWithout() { state.asksToSaveWithout = state.loading + state.unread > 0 }

    func rename(_ id: UUID, to name: String) { change(id) { $0.name = name } }

    func change(_ id: UUID, _ edit: (inout RecordPickPageState.Dish) -> Void) {
      for meal in state.meals.indices {
        for dish in state.meals[meal].dishes.indices where state.meals[meal].dishes[dish].id == id {
          edit(&state.meals[meal].dishes[dish])
        }
      }
    }

    func focus(_ id: UUID, _ focused: Bool) {
      if focused {
        state.focusedDish = id
      } else if state.focusedDish == id {
        state.focusedDish = nil
      }
    }

    func arrange(_ meal: UUID, dish: UUID?) {
      guard let id = keys.first(where: { $0.value == meal })?.key,
        let fixture = scene.arrangements[id], let snapshot = snapshot(fixture)
      else { return }
      arrangementShown = false
      arrangement = (snapshot, .init(selected: dish.map { [$0] } ?? [], scrollTo: dish))
    }
  }
#endif
