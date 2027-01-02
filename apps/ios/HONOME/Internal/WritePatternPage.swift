#if INTERNAL
  import HONOMEAPI
  import HONOMEDomain
  import HONOMEStore
  import SwiftUI

  /// The stage 7 writing fixtures exercise the same page without opening a draft or asking iOS.
  struct WritePatternPage: View {
    @State private var state: RecordWritePageState
    @State private var nameFields = RecordNameFields()
    @State private var nameFieldKey = RecordNameFields.Key(.write, UUID())
    @State private var placeOptions: RecordPlacePanel.State?

    init(name: String) {
      guard let scene = Self.scenes[name] else { fatalError("Unknown write pattern: \(name)") }
      let options = scene.picker.map(scene.pickerState)
      _state = State(
        initialValue: .init(
          name: scene.name, meal: scene.meal.value, place: scene.place.value,
          placeNote: scene.note?.words, picker: options, alert: scene.alert?.value,
          focusName: scene.settled != true && options == nil))
      _placeOptions = State(initialValue: options)
    }

    var body: some View {
      RecordWritePage(
        state: state,
        actions: .init(
          changeName: { state.name = $0 },
          focusName: { state.focusName = $0 },
          selectNewMeal: selectMeal,
          changePlace: showPlace,
          closePlace: closePlace,
          selectPlace: choosePlace,
          close: {
            nameFields.commit(nameFieldKey)
            if isRecordable(photoCount: 0, name: state.name) {
              state.alert = .discard
            } else {
              state.focusName = false
            }
          },
          resume: dismissAlert, discard: clearName, retry: dismissAlert,
          copyFailed: dismissAlert),
        nameFields: nameFields, nameFieldKey: nameFieldKey,
        freezesMotion: LaunchOptions.freezesPatternMotion
      )
      #if targetEnvironment(simulator)
        .overlay(alignment: .topLeading) {
          if ProcessInfo.processInfo.arguments.contains("-write-test-input") {
            WriteInputTestControls(fields: nameFields, surface: .write)
          }
        }
      #endif
      .marksPatternShown(when: true)
    }

    private func selectMeal(_ new: Bool) {
      guard case .choose(let join?, _) = state.meal else { return }
      state.meal = .choose(join, joins: !new)
    }

    private func showPlace() {
      nameFields.commit(nameFieldKey)
      var options =
        placeOptions
        ?? .init(
          note: state.placeNote, showsSettings: state.placeNote == .placeNotAllowed)
      options.initialQuery = ""
      options.startsTyping = false
      state.focusName = false
      state.picker = options
    }

    private func closePlace() {
      state.picker = nil
      state.focusName = true
    }

    private func choosePlace(_ selection: RecordPlacePanel.Selection) {
      switch selection {
      case .place(.home): state.place = RecordWords.place(.home)
      case .place(.noPlace): state.place = RecordWords.place(.noPlace)
      case .place(.region(let region)): state.place = RecordWords.place(.region(region.label))
      case .newShop(let name), .place(.newShop(_, let name)):
        state.place = RecordWords.place(.shop(name))
      case .place(.shop(let id)):
        if let name = state.picker?.offers("")?.shops.first(where: { $0.id == id })?.name {
          state.place = RecordWords.place(.shop(name))
        }
      }
      placeOptions?.current = selection
      state.placeNote = nil
      closePlace()
    }

    private func dismissAlert() {
      state.alert = nil
      state.focusName = true
    }

    private func clearName() {
      state.name = ""
      state.alert = nil
      state.focusName = false
    }

    private static let scenes: [String: Scene] = {
      guard let url = Bundle.main.url(forResource: "WriteScenes", withExtension: "json") else {
        fatalError("Missing WriteScenes.json")
      }
      do {
        return try JSONDecoder().decode([String: Scene].self, from: Data(contentsOf: url))
      } catch {
        fatalError("Could not load the write patterns: \(error)")
      }
    }()

    private struct Scene: Decodable {
      let name: String
      let meal: Meal
      let place: Place
      let note: Note?
      let picker: Picker?
      let alert: Alert?
      let settled: Bool?

      func pickerState(_ picker: Picker) -> RecordPlacePanel.State {
        let shops = picker.shops.enumerated().map { index, name in
          RecordPlacePanel.State.Offers.Shop(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index))),
            name: name)
        }
        let area = place.name.flatMap { label -> RecordPlace? in
          guard place.kind == .area else { return nil }
          return .region(
            .init(
              datasetYear: 2026, areaCode: "000000", level: .town,
              originalName: label, label: label, dictionaryVersion: "fixture"))
        }
        return .init(
          current: .place(area ?? .noPlace), area: area, note: note?.words,
          showsSettings: note == .denied, initialQuery: picker.query ?? "",
          startsTyping: picker.query != nil,
          offers: { query in
            let matches = query.isEmpty ? shops : shops.filter { $0.name.contains(query) }
            let exact = matches.first(where: { $0.name == query })?.id
            return .init(
              shops: matches, exactMatch: exact,
              newName: query.isEmpty || exact != nil ? nil : query)
          })
      }

      struct Meal: Decodable {
        enum Kind: String, Decodable { case choose, addToCurrent, addToEarlier }
        let kind: Kind
        let count: Int?
        let joins: Bool?
        let earlier: Bool?
        let day: Day?

        var value: RecordWritePageState.Meal {
          switch kind {
          case .choose:
            .choose(count.map { .init(count: $0, earlier: earlier == true) }, joins: joins == true)
          case .addToCurrent: .addToCurrent
          case .addToEarlier: .addToEarlier(day: day?.words ?? "")
          }
        }

        enum Day: Decodable {
          case today, yesterday
          case date(month: Int, day: Int)
          private struct Date: Decodable {
            let month: Int
            let day: Int
          }

          init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            switch try? container.decode(String.self) {
            case "today": self = .today
            case "yesterday": self = .yesterday
            default:
              let date = try container.decode(Date.self)
              self = .date(month: date.month, day: date.day)
            }
          }

          var words: String {
            switch self {
            case .today: RecordWords.dayWords(.today)
            case .yesterday: RecordWords.dayWords(.yesterday)
            case .date(let month, let day):
              RecordWords.dayWords(RecordWords.sampleDay(month: month, day: day))
            }
          }
        }
      }

      struct Place: Decodable {
        let kind: RecordWords.PlaceKind
        let name: String?

        var value: RecordWords.Place {
          switch kind {
          case .shop, .area: .init(name: name ?? "", kind: kind)
          case .home: RecordWords.place(.home)
          case .locating: RecordWords.place(RecordDaysPlace.locating)
          case .none: RecordWords.place(.noPlace)
          }
        }
      }

      enum Note: String, Decodable {
        case denied, missing

        var words: LocalizedStringResource {
          self == .denied ? .placeNotAllowed : .placeNotFound
        }
      }

      struct Picker: Decodable {
        let shops: [String]
        let query: String?
      }

      enum Alert: String, Decodable {
        case discard, saveFailed

        var value: RecordWritePageState.Alert { self == .discard ? .discard : .saveFailed }
      }
    }
  }
#endif
