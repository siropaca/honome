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
    @Environment(\.scenePhase) private var scenePhase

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
              photos: Self.photos(around: library.among ?? library.chosen + (library.beside ?? [])),
              chosen: library.chosen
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
      } else if let page = library.page {
        PickPatternPage(name: page)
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
          leaveOut: { sample.leaveOut($0) },
          joinSimilar: { sample.askToJoin($0) },
          takeApart: { sample.askToTakeApart($0) },
          confirmArrangement: { sample.confirmed($0) },
          save: {
            sample.state.alert = nil
            sample.askToSaveWithout()
          },
          saveWithout: { _ in sample.state.asksToSaveWithout = false },
          dismissNotice: { sample.state.notice = nil },
          close: { if sample.changed { sample.state.alert = .discard } },
          resume: { sample.state.alert = nil }, discard: { sample.state.alert = nil },
          keepDraftAndClose: { sample.state.alert = nil }),
        nameFields: sample.nameFields, startMeal: sample.startMeal,
        freezesMotion: LaunchOptions.freezesPatternMotion,
        shown: { sample.pageShown = true }
      )
      .overlay {
        if let arrangement = sample.arrangement {
          ArrangeMeal(
            snapshot: arrangement.snapshot, start: arrangement.start, commit: { _, _ in true },
            close: { sample.arrangement = nil }, shown: { sample.arrangementShown = true })
        } else if let enlarged = sample.enlarged {
          RecordPickViewer(
            meals: sample.state.meals, opening: enlarged,
            focusedDish: sample.state.focusedDish, nameFields: sample.nameFields,
            freezesMotion: LaunchOptions.freezesPatternMotion,
            actions: .init(
              changeName: { sample.rename($0, to: $1) }, focusName: { sample.focus($0, $1) }),
            close: { _ in
              sample.state.focusedDish = nil
              sample.enlarged = nil
            })
        }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background {
          sample.nameFields.commitActive(
            on: sample.enlarged == nil ? .pickPage : .pickViewer,
            focusedDish: sample.state.focusedDish)
        }
      }
      #if targetEnvironment(simulator)
        .overlay(alignment: .topLeading) {
          if ProcessInfo.processInfo.arguments.contains("-write-test-input") {
            WriteInputTestControls(
              fields: sample.nameFields, surface: sample.enlarged == nil ? .pickPage : .pickViewer)
          }
        }
      #endif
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
    /// The photos beside those chosen.
    let beside: [String]?
    /// All of them in the library's order, when some between them are not chosen.
    let among: [String]?
    let over: String?
    /// The page of the photos chosen before, which it opens over again.
    let page: String?
  }

  private struct PickScene: Decodable {
    let content: DaysContent
    let startMeal: String?
    let arranging: StageSixArrangeFixture?
    let arrangements: [String: StageSixArrangeFixture]
    let outcome: ArrangeOutcomeFixture?
    enum AddsToMeal: String, Decodable { case found, asked }
    let addsToMeal: AddsToMeal?
    let began: String?
    let undated: String?
    let recorded: [String]?
    /// Each dish that looks like another, with the other.
    let similar: [String: String]?
    struct Unread: Decodable {
      let number: Int
      let failed: Bool
      let photo: String?
    }
    let unread: [Unread]?
    let asksToSaveWithout: Bool?
    enum Alert: String, Decodable { case discard, saveFailed }
    let alert: Alert?
    /// The meals of the day that are recorded, and not on the page.
    let recordedBeside: [String]?
    /// Each asks about this dish: whether to join it with the one like it, or to take it apart.
    let asksToJoin: String?
    /// The other photos of a dish that has several.
    let morePhotos: [String: [String]]?
    let writing: String?
    let enlarged: String?
    /// Which of its photos is open, when it has several.
    let enlargedPhoto: Int?
  }

  @Observable
  private final class PickSample {
    var state: RecordPickPageState
    let nameFields = RecordNameFields()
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
    private var leftOut: Set<UUID> = []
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
          day.meals.filter { scene.recordedBeside?.contains($0.id) != true }.map { meal in
            Self.meal(
              meal, on: day.id, scene: scene, key: { keys[$0] ?? UUID() },
              image: { photos.load($0, print: true)?.cgImage })
          }
        },
        focusedDish: scene.writing.flatMap { keys[$0] },
        notice: scene.outcome?.notice,
        unread: (scene.unread ?? []).map { photo in
          .init(
            id: photo.number, standing: photo.failed ? .failed : .loading,
            print: photo.photo.map {
              .init(
                id: UUID(),
                image: photos.load(.init(id: $0, state: .ready, aspectRatio: 1), print: true)?
                  .cgImage)
            })
        },
        asksToSaveWithout: scene.asksToSaveWithout == true,
        alert: scene.alert.map { $0 == .discard ? .discard : .saveFailed })
      enlarged = scene.enlarged.flatMap { keys[$0] }.flatMap { id in
        state.chosen.first { $0.id == id }?.photos[scene.enlargedPhoto ?? 0].id
      }
      if let dish = scene.asksToJoin { askToJoin(key(dish)) }
      if let arranging = scene.arranging, let snapshot = snapshot(arranging) {
        arrangement = (snapshot, arranging.start(snapshot, key: key))
      }
    }

    private func key(_ id: String) -> UUID { keys[id] ?? UUID() }

    private func snapshot(_ fixture: StageSixArrangeFixture) -> ArrangeMealSnapshot? {
      let all = fixture.snapshot(content: scene.content, key: key, image: photos.load)
      guard let all else { return nil }
      guard let addsToMeal = scene.addsToMeal else {
        return .init(
          meal: withoutLeftOut(all.meal),
          neighbors: all.neighbors.compactMap { neighbor in
            let meal = withoutLeftOut(neighbor.meal)
            guard !meal.dishes.isEmpty else { return nil }
            return .init(
              side: neighbor.side, meal: meal, asksForPlace: neighbor.asksForPlace,
              recorded: neighbor.recorded)
          }, leaving: all.leaving, names: all.names)
      }
      // What is recorded already stays where it is, so only the photos chosen are here.
      let chosen = Set(state.chosen.map(\.id))
      return .init(
        meal: .init(
          id: all.meal.id, place: all.meal.place, placeKind: all.meal.placeKind,
          dishes: all.meal.dishes.filter { chosen.contains($0.id) }),
        neighbors: addsToMeal == .found ? all.neighbors : [],
        leaving: addsToMeal == .found ? .all : .none, names: all.names)
    }

    private func withoutLeftOut(_ meal: ArrangeMealSnapshot.Meal) -> ArrangeMealSnapshot.Meal {
      .init(
        id: meal.id, place: meal.place, placeKind: meal.placeKind,
        dishes: meal.dishes.filter { !leftOut.contains($0.id) })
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
        if scene.addsToMeal != nil, meal.current {
          .current
        } else if scene.addsToMeal != nil, let heading {
          .earlier(day: RecordWords.dayWords(heading))
        } else {
          .fresh(day: heading == .today ? nil : heading.map(RecordWords.dayWords))
        }
      return .init(
        id: key(meal.id), title: title,
        place: .init(name: meal.place, kind: meal.placeKind),
        placeNote: scene.undated != meal.id
          ? nil : scene.addsToMeal == nil ? .pickUndated : .pickUndatedNow,
        time: scene.began ?? meal.time,
        dishes: meal.dishes.map { dish in
          .init(
            print: print(dish),
            more: (scene.morePhotos?[dish.id] ?? []).map {
              .init(
                id: UUID(), image: image(.init(id: $0, state: .ready, aspectRatio: 1)))
            },
            name: dish.name ?? "",
            standing: scene.recorded?.contains(dish.id) == true ? .recorded : .chosen,
            similar: scene.similar?[dish.id].flatMap { other in
              meal.dishes.first { $0.id == other }.map(print)
            })
        },
        canMoveOut: scene.addsToMeal == .found
          || (scene.addsToMeal == nil && (entry?.before != nil || entry?.after != nil)))
    }

    /// Whether × has something to lose besides the photos chosen.
    var changed: Bool {
      scene.outcome != nil
        || state.meals.flatMap(\.dishes).contains { !$0.name.isEmpty }
    }

    func askToSaveWithout() { state.asksToSaveWithout = !state.unread.isEmpty }

    func askToJoin(_ id: UUID) {
      guard let similar = state.chosen.first(where: { $0.id == id })?.similar else { return }
      state.arrangement = .pair(dishes: [similar.id, id], nameFrom: nil)
    }

    func askToTakeApart(_ id: UUID) {
      guard let dish = state.chosen.first(where: { $0.id == id }) else { return }
      state.arrangement = .apart(dish: id, parts: dish.photos.count)
    }

    /// Does what the page asked about, as the photos themselves are not read here.
    func confirmed(_ operation: ArrangeMealOperation?) {
      state.arrangement = nil
      for meal in state.meals.indices {
        let dishes = state.meals[meal].dishes
        switch operation {
        case .pair(let ids, _):
          guard let first = dishes.firstIndex(where: { $0.id == ids.first }) else { continue }
          let others = dishes.filter { ids.dropFirst().contains($0.id) }
          state.meals[meal].dishes[first].more += others.flatMap(\.photos)
          state.meals[meal].dishes.removeAll { dish in others.contains { $0.id == dish.id } }
        case .apart(let id):
          guard let index = dishes.firstIndex(where: { $0.id == id }) else { continue }
          state.meals[meal].dishes[index].more = []
          state.meals[meal].dishes.insert(
            contentsOf: dishes[index].more.map { .init(print: $0) }, at: index + 1)
        default: break
        }
      }
    }

    func leaveOut(_ id: UUID) {
      leftOut.insert(id)
      for meal in state.meals.indices {
        state.meals[meal].dishes.removeAll { $0.id == id }
        for dish in state.meals[meal].dishes.indices
        where state.meals[meal].dishes[dish].similar?.id == id {
          state.meals[meal].dishes[dish].similar = nil
        }
      }
      state.meals.removeAll { $0.dishes.isEmpty }
    }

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
