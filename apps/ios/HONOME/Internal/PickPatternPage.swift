#if INTERNAL
  import HONOMEDesign
  import HONOMEDomain
  import HONOMEShell
  import SwiftUI

  /// The stage 8 patterns of choosing photos: the page of the photos chosen, over the same page the
  /// live flow is to use, and the stand-in for iOS's picker. Nothing is read or saved.
  struct PickPatternPage: View {
    private let chosen: [String]?
    @State private var sample: PickSample?
    @State private var choosing = true

    init(name: String) {
      guard let fixtures = Self.fixtures else { fatalError("Could not load the pick patterns") }
      chosen = fixtures.libraries[name]
      let scene = fixtures.picks[name]
      guard chosen != nil || scene != nil else { fatalError("Unknown pick pattern: \(name)") }
      _sample = State(initialValue: scene.map(PickSample.init))
    }

    var body: some View {
      if let chosen {
        DaysPatternPage(stage: 8, path: "/days/pick-from-days")
          .sheet(isPresented: $choosing) {
            PickLibraryStandIn(photos: Self.library(around: chosen), chosen: Set(chosen))
              .interactiveDismissDisabled()
              .marksPatternShown()
          }
      } else if let sample {
        page(sample)
      }
    }

    private func page(_ sample: PickSample) -> some View {
      RecordPickPage(
        state: sample.state,
        actions: .init(
          changeName: { sample.rename($0, to: $1) },
          focusName: { sample.focus($0, $1) },
          arrange: { sample.arrange($0, dish: $1) },
          dismissNotice: { sample.state.notice = nil }),
        startMeal: sample.startMeal, freezesMotion: LaunchOptions.freezesPatternMotion,
        shown: { sample.pageShown = true }
      )
      .overlay {
        if let arrangement = sample.arrangement {
          ArrangeMeal(
            snapshot: arrangement.snapshot, start: arrangement.start, commit: { _, _ in true },
            close: { sample.arrangement = nil }, shown: { sample.arrangementShown = true })
        }
      }
      .marksPatternShown(
        when: sample.pageShown && (sample.arrangement == nil || sample.arrangementShown))
    }

    /// The photos around those chosen, which stand clear of the buttons over the last row.
    private static func library(around chosen: [String]) -> [(key: String, image: UIImage?)] {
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
      let libraries: [String: [String]]
    }

    private static let fixtures = try? JSONDecoder().decode(
      Fixtures.self, from: Data(DaysPatternData.stageEightJSON.utf8))
  }

  private struct PickScene: Decodable {
    let content: DaysContent
    let startMeal: String?
    let arranging: StageSixArrangeFixture?
    let arrangements: [String: StageSixArrangeFixture]
    let outcome: ArrangeOutcomeFixture?
    let startTimes: Bool?
    let titleOpensArrange: Bool?
  }

  @Observable
  private final class PickSample {
    var state: RecordPickPageState
    let startMeal: UUID?
    var arrangement: (snapshot: ArrangeMealSnapshot, start: ArrangeMealStart)?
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
        notice: scene.outcome?.notice)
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
      return .init(
        id: key(meal.id),
        title: .fresh(day: heading == .today ? nil : heading.map(RecordWords.dayWords)),
        place: .init(name: meal.place, kind: meal.placeKind),
        time: scene.startTimes == true ? meal.time : nil,
        dishes: meal.dishes.map { dish in
          .init(print: .init(id: key(dish.id), image: image(dish.photo)), name: dish.name ?? "")
        },
        canArrange: meal.dishes.count > 1 || entry?.before != nil || entry?.after != nil)
    }

    func rename(_ id: UUID, to name: String) {
      for meal in state.meals.indices {
        for dish in state.meals[meal].dishes.indices where state.meals[meal].dishes[dish].id == id {
          state.meals[meal].dishes[dish].name = name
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
