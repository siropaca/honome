#if INTERNAL
  import HONOMECamera
  import HONOMEDesign
  import HONOMEDomain
  import HONOMEInternal
  import HONOMEShell
  import HONOMEStore
  import ImageIO
  import SwiftUI

  /// The stage's visible sample values. Their JSON comes from the spec's recording scenes.
  nonisolated struct RecordPatternValues: Decodable, Sendable {
    struct Photo: Decodable {
      let key: String
      let source: String?
    }
    struct Place: Decodable {
      let type: String
      var name: String?

      /// Returns the fixture name or the shared place copy.
      var label: String {
        name ?? RecordWords.place(type == "home" ? .home : .noPlace).name
      }
    }
    struct Dish: Decodable {
      let id: String?
      let inRoll: Bool?
      let photo: Photo
      let time: String
      let sync: String
      let movedMeal: Bool?
      let name: String?
      let memo: String?
      let feeling: String?
    }
    struct Meal: Decodable {
      let now: Bool
      let day: Day
      let place: Place
      let dishes: [Dish]
      let locating: Bool?
    }
    struct Draft: Decodable {
      let place: Place
      let alone: Bool
      let resumed: Bool
      let earlier: Bool
      let time: String
      let day: Day
    }
    struct Carried: Decodable {
      let place: Place
      let alone: Bool
    }
    struct Day: Decodable {
      let relative: String?
      let month: Int?
      let day: Int?

      /// Recognizes the mock's relative day or its numeric calendar day.
      init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
          relative = text
          month = nil
          day = nil
        } else {
          let fields = try container.decode([String: Int].self)
          relative = nil
          month = fields["month"]
          day = fields["day"]
        }
      }

      /// Reads a relative or numeric day from the sample.
      var label: DayLabel? {
        if relative == "today" { return .today }
        if relative == "yesterday" { return .yesterday }
        guard let month, let day else { return nil }
        return RecordWords.sampleDay(month: month, day: day)
      }
    }

    let photo: Photo
    let selectedMeal: String
    let hasJoinOption: Bool
    let firstShotNote: Bool
    let shownPlace: Place
    let area: String?
    let query: String?
    let meal: Meal?
    let draft: Draft?
    let carried: Carried?
    let said: String?
    let restoring: Bool?
    let position: String?
    let storageFull: Bool?
    let shops: [String]?
    let recentShops: [String]?
    let photoSaid: String?
    let dishShown: String?
    let dishMenu: String?
    let removing: String?
    let removeFailed: Bool?
    let placeFailed: Bool?
  }

  nonisolated enum RecordPatternFixture {
    static func decode<Value: Decodable>(
      _ type: Value.Type, scene name: String, from url: URL
    ) throws -> Value? {
      let data = try Data(contentsOf: url)
      let scenes = try JSONSerialization.jsonObject(with: data) as? [String: Any]
      guard let scene = scenes?[name] else { return nil }
      return try JSONDecoder().decode(
        Value.self, from: JSONSerialization.data(withJSONObject: scene))
    }
  }

  /// Shows the requested fixture through the same tab accessory and camera layout as live records.
  struct RecordPatternPage: View {
    let pattern: RecordPattern
    @State private var shell = ShellModel()
    @State private var values: RecordPatternValues?
    @State private var fixtureNotice: AppNotice?
    @State private var camera: CameraModel?
    @State private var prints: [String: CGImage] = [:]
    @State private var originals: [String: CGImage] = [:]
    @State private var patternPhoto: UUID?
    @State private var patternAlert = false
    @State private var typedShop = ""
    @State private var keyboardTop: CGFloat?
    @State private var placeTravel = SheetTravel()
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private var family: String { String(pattern.rawValue.split(separator: "/")[0]) }
    private var pose: String { String(pattern.rawValue.split(separator: "/")[1]) }

    var body: some View {
      if pattern.rawValue.hasPrefix("/settings/") || pattern == .syncUpdateCover {
        DaysPatternPage(pattern: pattern)
      } else {
        recordBody
      }
    }

    private var recordBody: some View {
      Group {
        if let values {
          if family == "strip" {
            MainTabs(
              model: shell, patternStrip: AnyView(band(values)), patternNotice: fixtureNotice,
              showsPatternSettings: true
            )
            .overlay(alignment: .bottomTrailing) {
              if pose == "menu" {
                let label = RecordWayRows.Way.shoot.label
                patternMenu(label.title, icon: label.icon)
                  .padding(.trailing, 20).padding(.bottom, 116)
              }
            }
          } else if family == "meal" {
            MainTabs(
              model: shell, patternStrip: AnyView(band(values)), patternNotice: fixtureNotice,
              showsPatternSettings: true,
              showsPatternMeal: true
            )
            .overlay { mealSheet(values) }
            // Set here only: on the whole page it would undo the camera's own.
            .statusBarHidden(pose == "photo" || patternPhoto != nil)
          } else if let camera {
            capture(values, camera: camera)
          }
        } else {
          Color.paper
        }
      }
      .task { await load() }
      .onReceive(
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
          .receive(on: RunLoop.main)
      ) { event in
        keyboardTop = (event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY
      }
      .marksPatternShown(
        when: values != nil && (family == "strip" || family == "meal" || camera != nil)
      )
      .preferredColorScheme(family == "strip" || family == "meal" ? nil : .dark)
    }

    /// Loads the scene and its offline thumbnails before signalling the screenshot tool.
    private func load() async {
      guard let url = Bundle.main.url(forResource: "RecordPatterns", withExtension: "json") else {
        return
      }
      let name = pattern.rawValue
      guard
        let scene = await Task.detached(operation: {
          try? RecordPatternFixture.decode(RecordPatternValues.self, scene: name, from: url)
        }).value
      else { return }
      var image: CGImage?
      #if targetEnvironment(simulator)
        let fixed = DeveloperCamera.fixture()
        let data = fixed.bytes
        image = await Task.detached {
          guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil as CGImage?
          }
          return CGImageSourceCreateImageAtIndex(
            source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }.value
        if let provided = await picture(scene.photo) { image = provided }
        if let meal = scene.meal {
          let showOriginals = family == "meal"
          let dishes = showOriginals ? meal.dishes : Array(meal.dishes.prefix(3))
          for dish in dishes where prints[dish.photo.key] == nil {
            prints[dish.photo.key] = await picture(dish.photo, printCut: true) ?? image
            if showOriginals { originals[dish.photo.key] = await picture(dish.photo) ?? image }
          }
        }
        if family != "strip" && family != "meal" {
          let model = CameraModel(protector: PatternSink(), fixed: fixed)
          let frozen = family == "place" || family == "preview"
          let phase: CameraModel.Phase
          switch pattern {
          case .cameraAsk:
            phase = .loading
            image = nil
          case .cameraDenied: phase = .denied
          case .cameraFull: phase = .full
          case .previewUnwritten: phase = .protectionFailed
          default: phase = frozen ? .finished : .ready
          }
          model.showRecordPattern(image, phase: phase, frozen: frozen)
          camera = model
        }
      #endif
      typedShop = scene.query ?? ""
      switch scene.said {
      case "removed": fixtureNotice = RecordBandModel.Notice.removed.makeToast(timed: false)
      case "removedInRoll":
        fixtureNotice = RecordBandModel.Notice.removedInRoll.makeToast(timed: false)
      case "rollFailed": fixtureNotice = RecordBandModel.Notice.rollFailed.makeToast(timed: false)
      default: fixtureNotice = nil
      }
      values = scene
    }

    /// Loads an optional local copy of the exact photo used by the mock.
    private func picture(_ photo: RecordPatternValues.Photo, printCut: Bool = false) async
      -> CGImage?
    {
      let resource = "record-fixture-" + photo.key
      let printURL =
        printCut
        ? Bundle.main.url(forResource: "record-fixture-print-" + photo.key, withExtension: "jpg")
        : nil
      guard let url = printURL ?? Bundle.main.url(forResource: resource, withExtension: "jpg")
      else { return nil }
      return await RecordImages.thumbnail(url, maxPixels: printCut ? 360 : 2048)
    }

    /// Draws the fixed meal and notice inside the OS accessory.
    private func band(_ values: RecordPatternValues) -> some View {
      GeometryReader { geometry in
        HStack(spacing: 10) {
          if let meal = values.meal {
            let count = RecordStripPrintLayout.count(
              meal.dishes.count, width: geometry.size.width, name: placeLabel(meal),
              caption: stripCaption(meal),
              kept: values.said == "kept" ? keptDetail(meal) : nil, textSize: textSize)
            let rows = Array(meal.dishes.prefix(count).enumerated().reversed())
            if count > 0 {
              ZStack(alignment: .leading) {
                ForEach(rows, id: \.offset) { index, dish in
                  RecordStripPrint(pixels: prints[dish.photo.key], overlaps: index < count - 1)
                    .offset(x: CGFloat(index) * 10)
                }
              }
              .frame(width: 32 + CGFloat(count - 1) * 10, alignment: .leading)
            }
          }
          bandWords(values)
            .frame(maxWidth: .infinity, alignment: .leading)
          AddButton(stripHeight: geometry.size.height)
        }
        .padding(.leading, Tokens.Layout.CapsuleInset.regular).padding(.trailing, 6)
        .frame(maxHeight: .infinity)
      }
    }

    /// Displays the same pending place as the mock after the first save.
    private func placeLabel(_ meal: RecordPatternValues.Meal) -> String {
      meal.locating == true && meal.place.type == "none"
        ? RecordWords.place(RecordDaysPlace.locating).name : meal.place.label
    }

    /// Presents the same sheet with fixed labels, original images and per-item states from the mock.
    @ViewBuilder
    private func mealSheet(_ values: RecordPatternValues) -> some View {
      if let meal = values.meal {
        let prints = meal.dishes.enumerated().map { index, dish in
          RecordMealPrint(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index))),
            unsent: dish.sync == "waiting",
            image: self.prints[dish.photo.key])
        }
        if pose == "place" {
          RecordMealPlacePicker(
            current: true, count: meal.dishes.count, selected: nil, area: nil, catalog: nil,
            fixedShops: values.shops ?? [], fixedAreaName: values.area ?? meal.place.label,
            close: {}, select: { _ in })
        } else {
          let menu = meal.dishes.firstIndex(where: {
            $0.id == values.dishMenu && values.dishMenu != nil
          })
          let enlarged = meal.dishes.firstIndex(where: {
            $0.id == values.dishShown && values.dishShown != nil
          })
          let remove = meal.dishes.first(where: {
            $0.id == values.removing && values.removing != nil
          })
          RecordMealSheet(
            title: placeLabel(meal), current: meal.now,
            muted: meal.place.type == "none",
            unsentCount: prints.filter(\.unsent).count, prints: prints,
            menuItem: menu.map { prints[$0].id }, close: {},
            addWays: RecordWayRows(origin: meal.now ? .currentMeal : .earlierMeal) { _ in },
            changePlace: {},
            show: { patternPhoto = $0 }, remove: { _ in patternAlert = true }
          )
          .overlay {
            if let index = prints.firstIndex(where: { $0.id == patternPhoto }) ?? enlarged {
              var item: RecordMealPrint {
                var print = prints[index]
                print.image = originals[meal.dishes[index].photo.key]
                return print
              }
              RecordMealViewer(print: item, close: { patternPhoto = nil })
            }
          }
          .onAppear {
            patternAlert =
              remove != nil || values.removeFailed == true || values.placeFailed == true
          }
          .confirmAlert(
            Text(.mealRemoveAsk),
            isPresented: Binding(
              get: { patternAlert && remove != nil }, set: { patternAlert = $0 }),
            message: Text(remove?.inRoll == true ? .mealRemoveNoteInRoll : .mealRemoveNote),
            confirmTitle: Text(.mealRemoveYes), destructive: true, confirm: {}
          )
          .noticeAlert(
            Text(values.removeFailed == true ? .mealRemoveFailed : .mealPlaceFailed),
            isPresented: Binding(
              get: { patternAlert && remove == nil }, set: { patternAlert = $0 }),
            message: Text(
              values.removeFailed == true ? .mealRemoveFailedNote : .mealPlaceFailedNote),
            dismissRole: nil)
        }
      }
    }

    /// Mirrors the mock's saved detail, including the moved count and unsent state.
    private func keptDetail(_ meal: RecordPatternValues.Meal) -> String {
      let moved = meal.dishes.first?.movedMeal == true
      return RecordWords.line([
        meal.dishes.count == 1 || moved ? placeLabel(meal) : "",
        moved
          ? JapaneseCounter.join(meal.dishes.count, counter: String(localized: .mealDishes)) : "",
        meal.dishes.contains(where: { $0.sync == "waiting" }) ? String(localized: .mealUnsent) : "",
      ])
    }

    /// Keeps the time and the unsent state on the caption line.
    private func stripCaption(_ meal: RecordPatternValues.Meal) -> String {
      let time = RecordWords.bandWhen(meal.day.label, clock: meal.dishes.last?.time)
      let pending = meal.dishes.contains { $0.sync == "waiting" }
      return RecordWords.stripCaption(
        current: meal.now, when: time, status: pending ? String(localized: .mealUnsent) : nil)
    }

    /// Shows the recorded meal or save confirmation inside the band.
    @ViewBuilder
    private func bandWords(_ values: RecordPatternValues) -> some View {
      if let meal = values.meal {
        VStack(alignment: .leading, spacing: 0) {
          if values.said == "kept" {
            RecordStripName(text: Text(verbatim: RecordWords.kept()))
            let detail = keptDetail(meal)
            if !detail.isEmpty { RecordStripCaption(value: detail) }
          } else {
            RecordStripCaption(value: stripCaption(meal))
            RecordStripName(
              text: Text(verbatim: placeLabel(meal)), muted: meal.place.type == "none")
          }
        }
      } else {
        RecordStripEmpty(restoring: values.restoring == true, staticFixture: true)
      }
    }

    /// Draws the same photo geometry with the mock's fixed control values.
    private func capture(_ values: RecordPatternValues, camera: CameraModel) -> some View {
      CameraScreen(
        model: camera,
        preview: { layout, menuCenter in
          AnyView(preview(values, layout: layout, menuCenter: menuCenter))
        },
        extra: { layout in AnyView(overlays(values, layout: layout)) }, staticFixture: true,
        showsFirstShotNote: values.firstShotNote,
        meal: {
          RecordMealControl(
            title: values.draft?.earlier == true ? .mealEarlier : .mealNow,
            count: values.hasJoinOption ? values.meal.map { $0.dishes.count + 1 } : nil,
            joins: values.selectedMeal == "join", select: { _ in })
        },
        place: {
          if values.firstShotNote {
            RecordFirstShot(fresh: values.meal == nil)
          } else {
            let empty = values.shownPlace.type == "none"
            let locating = empty && values.position == "locating"
            RecordPlaceLabel(
              name: locating
                ? RecordWords.place(RecordDaysPlace.locating).name : values.shownPlace.label,
              locating: locating, empty: empty, staticFixture: true)
          }
        })
    }

    /// Shows the preview answers, menu and sample notice on the captured photo.
    @ViewBuilder
    private func preview(_ values: RecordPatternValues, layout: CameraLayout, menuCenter: CGPoint?)
      -> some View
    {
      if pattern == .previewUnwritten {
        RecordProtectionFailure(layout: layout, retake: {}, retry: {})
      } else {
        RecordShotAnswers(layout: layout, retake: {}, answer: {})
      }
      if let menuCenter { RoundGlassFace(icon: .more, ground: .photo).position(menuCenter) }
      if pattern == .previewKeepFailed {
        RecordTroubleCard(title: .previewKeepFailed, note: .previewKeepFailedNote, layout: layout)
      } else if let notice = notice(values) {
        notice.recordNoticePosition(in: layout)
      }
    }

    /// Reuses the shared copy and action placement for each fixed notice.
    private func notice(_ values: RecordPatternValues) -> RecordPhotoNotice? {
      switch values.photoSaid {
      case "downloaded": return .init(title: .previewDownloaded)
      case "downloadDenied":
        return .init(title: .previewDownloadDenied, action: .cameraOpenSettings)
      case "downloadFailed": return .init(title: .previewDownloadFailed, action: .previewRetry)
      default: break
      }
      if let draft = values.draft, draft.resumed {
        return .init(
          title: .previewResumed,
          detail: draft.day.label.map { RecordWords.takenAt($0, clock: draft.time) })
      }
      return nil
    }

    /// Draws the fixed location sample over the same photo rectangle.
    @ViewBuilder
    private func overlays(_ values: RecordPatternValues, layout: CameraLayout) -> some View {
      if family == "place" || pattern == .cameraPlace {
        PaperSheet(
          photo: .init(layout: layout, expanded: pose == "typing", keyboardTop: keyboardTop),
          dimsBackdrop: false, travel: placeTravel,
          content: { _, _, _ in
            VStack(alignment: .leading, spacing: 0) {
              VStack(alignment: .leading, spacing: gap(Tokens.Space.space4)) {
                placeExplanation(values)
                RecordShopField(query: $typedShop) { field in
                  field.focused($typing).tint(.clear).autocorrectionDisabled()
                    .onAppear { typing = pose == "typing" }
                }
                if pose != "typing" {
                  HStack(spacing: gap(Tokens.Space.space3)) {
                    RecordPlaceTileLabel(
                      name: Text(.placeHome), icon: .home,
                      selected: values.shownPlace.type == "home")
                    RecordPlaceTileLabel(
                      name: areaTile(values), icon: .pin,
                      selected: ["area", "none"].contains(values.shownPlace.type)
                        && values.position != "locating",
                      waiting: values.position == "locating")
                  }
                }
              }
              if pose == "typing" {
                RecordShopRow(name: Text(verbatim: typedShop), icon: .plus, detail: .placeAddNote)
                  .padding(.top, gap(Tokens.Space.space2))
              } else if let shops = values.recentShops ?? values.shops {
                VStack(alignment: .leading, spacing: 0) {
                  Text(.placeRecorded).textStyle(Tokens.Typography.footnote)
                    .foregroundStyle(.inkSecondary)
                  ForEach(shops, id: \.self) { name in
                    RecordShopRow(
                      name: Text(verbatim: name), icon: .shop,
                      selected: values.shownPlace.type == "shop" && values.shownPlace.name == name)
                  }
                }
                .padding(.top, gap(Tokens.Space.space6))
              }
              Spacer(minLength: 0)
            }
            .textStyle(Tokens.Typography.body, placeCap: 1.35)
            .frame(maxWidth: 480)
            .padding(.horizontal, Tokens.Layout.screenMargin)
          })
      } else if pattern == .previewMenu {
        patternMenu(.previewDownload, icon: .download)
          .position(x: max(112, layout.flashCenter.x + 22 - 112), y: layout.flashCenter.y + 61)
      }
    }

    /// Shows the menu item in a fixed route; the live screens use the native Menu control.
    private func patternMenu(_ label: LocalizedStringResource, icon: HonomeIconName) -> some View {
      HStack(spacing: gap(Tokens.Space.space3)) {
        HonomeIcon(icon, size: .row).frame(width: Tokens.Symbol.row)
        Text(label).textStyle(Tokens.Typography.body)
      }
      .padding(.horizontal, gap(Tokens.Space.space5))
      .padding(.vertical, gap(Tokens.Space.space2))
      .frame(minWidth: 224, minHeight: 46, alignment: .leading)
      .padding(.vertical, gap(Tokens.Space.space2))
      .modifier(GlassPanel(ground: .page))
    }

    /// Describes the fixture's available measurement or the effect on its existing meal.
    @ViewBuilder
    private func placeExplanation(_ values: RecordPatternValues) -> some View {
      if let meal = values.meal, meal.now, values.draft?.alone != true {
        let locked = ["shop", "home"].contains(meal.place.type) ? meal.place.label : nil
        RecordPlaceEffect(
          meal: String(localized: .mealNow), count: meal.dishes.count + 1, locked: locked)
      } else if pose == "denied" || pose == "missing" {
        Text(.placeNoPosition)
          .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
          .foregroundStyle(.inkSecondary)
        if pose == "denied" {
          Text(.placeOpenSettings).textStyle(Tokens.Typography.subheadMedium)
            .foregroundStyle(.gold).frame(minHeight: 44)
            .padding(.top, -gap(Tokens.Space.space4)).padding(.bottom, -gap(Tokens.Space.space2))
        }
      }
    }

    /// Uses the independently measured area even when the shot is assigned to a named shop.
    private func areaTile(_ values: RecordPatternValues) -> Text {
      if values.position == "locating" { return Text(.placeAreaLocating) }
      if let area = values.area, values.position == "known" { return Text(verbatim: area) }
      return Text(.placeNone)
    }

    /// Scales the spacing in fixed routes with the same rule as the live sheet.
    private func gap(_ space: CGFloat) -> CGFloat {
      Tokens.Space.scaled(space, at: textSize)
    }

  }

  private struct PatternSink: CaptureProtecting {
    /// The static fixture never persists a capture.
    func protect(_ photo: CapturedPhoto) async throws {}
  }
#endif
