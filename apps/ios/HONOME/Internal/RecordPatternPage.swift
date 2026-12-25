#if INTERNAL
  import HONOMECamera
  import HONOMEDesign
  import HONOMEInternal
  import HONOMEShell
  import ImageIO
  import SwiftUI

  /// The stage's visible sample values. Their JSON comes from the spec's recording scenes.
  nonisolated struct RecordPatternValues: Decodable, Sendable {
    struct Photo: Decodable {
      let key: String
      let source: String
    }
    struct Place: Decodable {
      let type: String
      var name: String?

      /// Returns the fixture name or the shared place copy.
      var label: String {
        name ?? String(localized: type == "home" ? .placeHome : .placeNone)
      }
    }
    struct Dish: Decodable {
      let photo: Photo
      let time: String
      let sync: String
      let movedMeal: Bool?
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

      /// Writes the day in the same order as the band.
      var label: String {
        if relative == "today" { return String(localized: .mealToday) }
        if relative == "yesterday" { return String(localized: .mealYesterday) }
        guard let month, let day else { return "" }
        return "\(month)" + String(localized: .mealMonth) + "\(day)" + String(localized: .mealDay)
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
  }

  /// Shows the requested fixture through the same tab accessory and camera layout as live records.
  struct RecordPatternPage: View {
    let pattern: RecordPattern
    @State private var shell = ShellModel()
    @State private var values: RecordPatternValues?
    @State private var camera: CameraModel?
    @State private var prints: [String: CGImage] = [:]
    @State private var typedShop = ""
    @State private var keyboardTop: CGFloat?
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private var family: String { String(pattern.rawValue.split(separator: "/")[0]) }
    private var pose: String { String(pattern.rawValue.split(separator: "/")[1]) }

    var body: some View {
      Group {
        if let values {
          if family == "strip" {
            MainTabs(model: shell, patternStrip: AnyView(band(values)), showsPatternSettings: true)
              .overlay(alignment: .bottomTrailing) {
                if pose == "menu" {
                  Label(.recordShoot, systemImage: "camera")
                    .textStyle(Tokens.Typography.body).padding(16)
                    .glassEffect(in: .rect(cornerRadius: 18))
                    .padding(.trailing, 18).padding(.bottom, 108)
                }
              }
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
      ) { event in
        keyboardTop = (event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY
      }
      .marksPatternShown(when: values != nil && (family == "strip" || camera != nil))
      .preferredColorScheme(family == "strip" ? nil : .dark)
    }

    /// Loads the scene and its offline thumbnails before signalling the screenshot tool.
    private func load() async {
      guard let url = Bundle.main.url(forResource: "RecordPatterns", withExtension: "json") else {
        return
      }
      let name = pattern.rawValue
      guard
        let scene = await Task.detached(operation: {
          guard let data = try? Data(contentsOf: url) else { return nil as RecordPatternValues? }
          return try? JSONDecoder().decode([String: RecordPatternValues].self, from: data)[name]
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
          for dish in meal.dishes.prefix(3) {
            prints[dish.photo.key] = await picture(dish.photo) ?? image
          }
        }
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
      #endif
      typedShop = scene.query ?? ""
      values = scene
    }

    /// Loads an optional local copy of the exact photo used by the mock.
    private func picture(_ photo: RecordPatternValues.Photo) async -> CGImage? {
      guard
        let url = Bundle.main.url(forResource: "record-fixture-" + photo.key, withExtension: "jpg")
      else { return nil }
      return await RecordImages.thumbnail(url, maxPixels: 2048)
    }

    /// Draws the fixed meal and notice inside the OS accessory.
    private func band(_ values: RecordPatternValues) -> some View {
      GeometryReader { geometry in
        HStack(spacing: 10) {
          if let meal = values.meal,
            !["removed", "removedInRoll", "rollFailed"].contains(values.said)
          {
            let count = fittingPrints(values, width: geometry.size.width)
            let rows = Array(meal.dishes.prefix(count).enumerated().reversed())
            ZStack(alignment: .leading) {
              ForEach(rows, id: \.offset) { index, dish in
                Group {
                  if let image = prints[dish.photo.key] {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                  } else {
                    Color.surface
                  }
                }
                .frame(width: 32, height: 32)
                .clipShape(.rect(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.paper, lineWidth: 1.5))
                .offset(x: CGFloat(index) * 10)
              }
            }
            .frame(width: 32 + CGFloat(max(0, rows.count - 1)) * 10, alignment: .leading)
          }
          bandWords(values)
            .frame(maxWidth: .infinity, alignment: .leading)
          AddButton(stripHeight: geometry.size.height)
        }
        .padding(.leading, Tokens.Layout.CapsuleInset.regular).padding(.trailing, 6)
        .frame(maxHeight: .infinity)
      }
    }

    /// Reserves room for the complete time and unsent label before stacking older prints.
    private func fittingPrints(_ values: RecordPatternValues, width: CGFloat) -> Int {
      guard let meal = values.meal else { return 0 }
      let caption = stripCaption(meal)
      let size =
        Tokens.Typography.caption.size
        * Tokens.Typography.caption.scale(at: textSize, placeCap: Tokens.Typography.stripTextCap)
      let room = width - Tokens.Layout.CapsuleInset.regular - 52
      let message = values.said == "kept" ? meal.place.label : caption
      return min(
        meal.dishes.count,
        max(0, min(3, Int((room - Double(message.count) * size * 0.8 - 32) / 10) + 1)))
    }

    /// Keeps the time and the unsent state on the caption line.
    private func stripCaption(_ meal: RecordPatternValues.Meal) -> String {
      let day = meal.day.relative == "today" ? nil : meal.day.label
      let time = meal.dishes.last?.time
      let when = [day, time].compactMap { $0 }.joined(separator: " ")
      let pending = meal.dishes.contains { $0.sync == "waiting" }
      return [
        String(localized: meal.now ? .mealNow : .mealEarlier), when,
        pending ? String(localized: .mealUnsent) : "",
      ].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Mirrors the mock’s separate meal, saved, and non-meal notice states.
    @ViewBuilder
    private func bandWords(_ values: RecordPatternValues) -> some View {
      if values.said == "rollFailed" {
        RecordStripMessage(resource: .stripRollFailed)
      } else if values.said == "removedInRoll" {
        RecordStripMessage(resource: .stripRemoved, detail: .stripRemovedInRoll)
      } else if values.said == "removed" {
        RecordStripMessage(resource: .stripRemoved)
      } else if let meal = values.meal {
        let place = meal.locating == true ? String(localized: .placeLocating) : meal.place.label
        VStack(alignment: .leading, spacing: 0) {
          if values.said == "kept" {
            RecordStripName(text: Text(.stripKept))
            let keptPlace = meal.dishes.count == 1 || meal.dishes.first?.movedMeal == true
            let detail = [
              keptPlace ? place : "",
              meal.dishes.first?.movedMeal == true
                ? String(meal.dishes.count) + String(localized: .mealDishes) : "",
              meal.dishes.contains(where: { $0.sync == "waiting" })
                ? String(localized: .mealUnsent) : "",
            ].filter { !$0.isEmpty }.joined(separator: " · ")
            if !detail.isEmpty { RecordStripCaption(value: detail) }
          } else {
            RecordStripCaption(value: stripCaption(meal))
            RecordStripName(text: Text(verbatim: place), muted: meal.place.type == "none")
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
        preview: { layout in AnyView(preview(values, layout: layout)) },
        extra: { layout in AnyView(overlays(values, layout: layout)) }, staticFixture: true,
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
              name: locating ? String(localized: .placeLocating) : values.shownPlace.label,
              locating: locating, empty: empty, staticFixture: true)
          }
        })
    }

    /// Shows the primary action, menu and sample notice on the captured photo.
    @ViewBuilder
    private func preview(_ values: RecordPatternValues, layout: CameraLayout) -> some View {
      if pattern == .previewUnwritten {
        RecordProtectionFailure(layout: layout, retry: {})
      } else {
        Text(.previewSave).textStyle(Tokens.Typography.body).fontWeight(.semibold)
          .foregroundStyle(.paper)
          .frame(width: layout.recordActionWidth, height: 52).background(.ink, in: Capsule())
          .position(layout.saveCenter)
      }
      Image(systemName: "ellipsis").frame(width: 44, height: 44).recordGlass().position(
        layout.flashCenter)
      if pattern == .previewKeepFailed {
        RecordTroubleCard(title: .previewKeepFailed, note: .previewKeepFailedNote, layout: layout)
      } else if let notice = notice(values) {
        notice
          .frame(maxWidth: min(layout.frame.width - 2 * Tokens.Layout.screenMargin, 480))
          .position(x: layout.frame.midX, y: layout.closeCenter.y + 66)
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
          detail: draft.day.label + " " + draft.time + " " + String(localized: .previewTakenAt))
      }
      return nil
    }

    /// Draws the fixed location sample over the same photo rectangle.
    @ViewBuilder
    private func overlays(_ values: RecordPatternValues, layout: CameraLayout) -> some View {
      if family == "place" || pattern == .cameraPlace {
        RecordPlaceSurface(
          layout: layout, expanded: pose == "typing", keyboardTop: keyboardTop,
          content: {
            VStack(alignment: .leading, spacing: 12) {
              placeExplanation(values)
              HStack {
                Image(systemName: "magnifyingglass")
                if pose == "typing" {
                  TextField(.placeField, text: $typedShop)
                    .focused($typing)
                    .tint(.clear)
                    .autocorrectionDisabled()
                    .onAppear { typing = true }
                  Button {
                    typedShop = ""
                  } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                  }
                  .buttonStyle(.plain)
                  .accessibilityLabel(Text(.placeClear))
                } else {
                  Text(.placeField).foregroundStyle(.inkSecondary)
                }
                Spacer()
              }
              .padding(.horizontal, 16).frame(height: 50).background(
                .surface, in: .rect(cornerRadius: Tokens.Radius.radiusField))
              if pose != "typing" {
                HStack(spacing: 12) {
                  RecordPlaceTileLabel(
                    name: Text(.placeHome), icon: "house",
                    selected: values.shownPlace.type == "home")
                  RecordPlaceTileLabel(
                    name: areaTile(values), icon: "mappin.circle",
                    selected: ["area", "none"].contains(values.shownPlace.type)
                      && values.position != "locating")
                }
              }
              if pose == "typing" {
                RecordShopRow(name: Text(verbatim: typedShop), icon: "plus", detail: .placeAddNote)
              } else if let shops = values.recentShops ?? values.shops {
                Text(.placeRecorded).textStyle(Tokens.Typography.footnote)
                  .foregroundStyle(.inkSecondary).padding(.top, Tokens.Space.space4)
                ForEach(shops, id: \.self) { name in
                  RecordShopRow(
                    name: Text(verbatim: name), icon: "storefront",
                    selected: values.shownPlace.type == "shop" && values.shownPlace.name == name)
                }
              }
              Spacer(minLength: 0)
            }
            .textStyle(Tokens.Typography.body, placeCap: 1.35)
            .frame(maxWidth: 480)
            .padding(.horizontal, Tokens.Layout.screenMargin)
          })
      } else if pattern == .previewMenu {
        Label(.previewDownload, systemImage: "square.and.arrow.down")
          .textStyle(Tokens.Typography.body).padding(16).glassEffect(in: .capsule)
          .position(x: max(120, layout.flashCenter.x - 75), y: layout.flashCenter.y + 58)
      }
    }

    /// Describes the fixture's available measurement or the effect on its existing meal.
    @ViewBuilder
    private func placeExplanation(_ values: RecordPatternValues) -> some View {
      if let meal = values.meal, meal.now, values.draft?.alone != true {
        let locked = ["shop", "home"].contains(meal.place.type) ? meal.place.label : nil
        Text(
          verbatim: RecordPlaceWords.effect(
            meal: String(localized: .mealNow), count: meal.dishes.count + 1, locked: locked)
        )
        .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
        .foregroundStyle(.inkSecondary)
      } else if pose == "denied" || pose == "missing" {
        Text(.placeNoPosition)
          .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
          .foregroundStyle(.inkSecondary)
        if pose == "denied" { Text(.placeOpenSettings).foregroundStyle(.gold) }
      }
    }

    /// Uses the independently measured area even when the shot is assigned to a named shop.
    private func areaTile(_ values: RecordPatternValues) -> Text {
      if values.position == "locating" { return Text(.placeAreaLocating) }
      if let area = values.area, values.position == "known" { return Text(verbatim: area) }
      return Text(.placeNone)
    }

  }

  private struct PatternSink: CaptureProtecting {
    /// The static fixture never persists a capture.
    func protect(_ photo: CapturedPhoto) async throws {}
  }
#endif
