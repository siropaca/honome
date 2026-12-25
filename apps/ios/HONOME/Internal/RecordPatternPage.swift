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
            MainTabs(model: shell, patternStrip: AnyView(band(values)))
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
          if let meal = values.meal {
            let rows = Array(meal.dishes.prefix(3).enumerated().reversed())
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
          VStack(alignment: .leading, spacing: 0) {
            if let said = values.said {
              switch said {
              case "removedInRoll":
                Text(.stripRemoved)
                Text(.stripRemovedInRoll).foregroundStyle(.inkSecondary)
              case "rollFailed": Text(.stripRollFailed)
              default: Text(.stripKept)
              }
            } else if let meal = values.meal {
              HStack(spacing: 4) {
                Text(meal.now ? .mealNow : .mealEarlier)
                Text("\(meal.dishes.count)\(Text(.mealDishes))")
                if meal.dishes.contains(where: { $0.sync == "waiting" }) {
                  Image(systemName: "icloud.slash")
                }
              }.lineLimit(1)
              Text(
                verbatim: meal.locating == true
                  ? String(localized: .placeLocating) : meal.place.label
              )
              .lineLimit(1).foregroundStyle(.inkSecondary)
            } else {
              Text(values.restoring == true ? .stripRestoring : .stripEmpty).foregroundStyle(
                .inkSecondary)
            }
          }
          .textStyle(
            Tokens.Typography.footnote, placeCap: Tokens.Typography.stripTextCap, leading: 1.22
          )
          .frame(maxWidth: .infinity, alignment: .leading)
          AddButton(stripHeight: geometry.size.height)
        }
        .padding(.leading, Tokens.Layout.CapsuleInset.regular).padding(.trailing, 6)
        .frame(maxHeight: .infinity)
      }
    }

    /// Draws the same photo geometry with the mock's fixed control values.
    private func capture(_ values: RecordPatternValues, camera: CameraModel) -> some View {
      CameraScreen(
        model: camera,
        preview: { layout in AnyView(preview(values, layout: layout)) },
        extra: { layout in AnyView(overlays(values, layout: layout)) }, staticFixture: true,
        meal: {
          let alone = values.draft?.alone ?? values.carried?.alone ?? false
          HStack(spacing: 2) {
            if let meal = values.meal {
              HStack(spacing: 4) {
                Text(values.draft?.earlier == true ? .mealEarlier : .mealNow)
                Text("\(meal.dishes.count + 1)\(Text(.mealDishOrder))")
              }
              .padding(.horizontal, 10).frame(height: 30)
              .background(.white.opacity(alone ? 0 : 0.18), in: Capsule())
            }
            Text(.mealFresh)
              .padding(.horizontal, 10).frame(height: 30)
              .background(.white.opacity(alone ? 0.18 : 0), in: Capsule())
          }
          .padding(3).recordGlass()
          .textStyle(Tokens.Typography.caption, placeCap: 1.35)
        },
        place: {
          if family == "camera" && pose == "first" {
            VStack(spacing: 0) {
              Text(.cameraFirst).textStyle(Tokens.Typography.name, placeCap: 1.35)
              Text(.cameraFirstNote).textStyle(Tokens.Typography.caption, placeCap: 1.35)
            }
            .padding(8).recordGlass()
          } else {
            let label = values.shownPlace.label
            HStack(spacing: 6) {
              Image(systemName: "location").foregroundStyle(.gold)
              Text(
                verbatim: values.position == "locating"
                  ? String(localized: .placeLocating)
                  : label)
              Image(systemName: "chevron.down")
            }
            .lineLimit(1).textStyle(Tokens.Typography.footnote, placeCap: 1.35)
            .padding(.horizontal, 14).frame(height: 44).recordGlass()
          }
        })
    }

    /// Shows the primary action, menu and sample notice on the captured photo.
    @ViewBuilder
    private func preview(_ values: RecordPatternValues, layout: CameraLayout) -> some View {
      if pattern != .previewUnwritten {
        let width =
          layout.posture == .innerSideways
          ? max(96, (layout.saveCenter.x - layout.frame.maxX) * 2 - 32)
          : min(layout.frame.width - 32, 480)
        Text(.previewSave).textStyle(Tokens.Typography.body, placeCap: 1.35)
          .foregroundStyle(.paper)
          .frame(width: width, height: 52).background(.ink, in: Capsule())
          .position(layout.saveCenter)
      }
      Image(systemName: "ellipsis").frame(width: 44, height: 44).recordGlass().position(
        layout.flashCenter)
      if let notice = notice(values) {
        notice
          .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
          .multilineTextAlignment(.center).padding(10).recordGlass()
          .frame(maxWidth: min(layout.frame.width - 32, 460))
          .position(x: layout.frame.midX, y: max(layout.closeCenter.y + 54, layout.frame.minY + 29))
      }
    }

    /// Reuses the shared copy for each fixed notice.
    private func notice(_ values: RecordPatternValues) -> Text? {
      switch values.photoSaid {
      case "downloaded": return Text(.previewDownloaded)
      case "downloadDenied": return Text(.previewDownloadDenied)
      case "downloadFailed": return Text(.previewDownloadFailed)
      default: break
      }
      if values.draft?.resumed == true { return Text(.previewResumed) }
      if pattern == .previewKeepFailed {
        return Text("\(Text(.previewKeepFailed)) \(Text(.previewKeepFailedNote))")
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
                } else {
                  Text(.placeField).foregroundStyle(.inkSecondary)
                }
                Spacer()
              }
              .padding(.horizontal, 16).frame(height: 50).background(
                .surface, in: .rect(cornerRadius: Tokens.Radius.radiusField))
              if pose != "typing" {
                HStack(spacing: 12) {
                  sampleTile(Text(.placeHome), icon: "house")
                  sampleTile(areaTile(values), icon: "location")
                }
              }
              if pose == "typing" {
                Label {
                  VStack(alignment: .leading) {
                    Text(verbatim: typedShop)
                    Text(.placeAddNote).foregroundStyle(.inkSecondary)
                  }
                } icon: {
                  Image(systemName: "plus")
                }
              } else if let shops = values.recentShops ?? values.shops {
                Text(pose == "typing" ? .placeResults : .placeRecorded)
                  .textStyle(Tokens.Typography.footnote)
                ForEach(shops, id: \.self) { name in
                  Label {
                    Text(verbatim: name)
                  } icon: {
                    Image(systemName: "clock")
                  }
                  .textStyle(Tokens.Typography.body, placeCap: 1.35).frame(minHeight: 56)
                }
              }
              Spacer(minLength: 0)
            }
            .textStyle(Tokens.Typography.subhead, placeCap: 1.35)
            .frame(maxWidth: 480)
            .padding(.horizontal, Tokens.Layout.screenMargin)
          })
      } else if pattern == .previewMenu {
        Label(.previewDownload, systemImage: "arrow.down.to.line")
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

    /// Shapes the fixture choices just like the change screen.
    private func sampleTile(_ text: Text, icon: String) -> some View {
      VStack(spacing: 5) {
        Image(systemName: icon).foregroundStyle(.gold)
        text
      }
      .frame(maxWidth: .infinity).frame(height: 84)
      .overlay(
        RoundedRectangle(cornerRadius: Tokens.Radius.radiusField).strokeBorder(
          .rule, lineWidth: 0.5))
    }
  }

  private struct PatternSink: CaptureProtecting {
    /// The static fixture never persists a capture.
    func protect(_ photo: CapturedPhoto) async throws {}
  }
#endif
