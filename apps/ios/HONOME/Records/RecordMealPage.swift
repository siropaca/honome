import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Connects the shared sheet to the observed meal, its original files, and item-scoped actions.
struct RecordMealPage: View {
  let model: RecordMealFlow
  let online: Bool
  let clockChange: Int
  let close: () -> Void
  let add: () -> Void
  @State private var lastViewed: UUID?
  @Environment(\.scenePhase) private var scenePhase

  private struct ObservationKey: Equatable {
    let online: Bool
    let active: Bool
    let clockChange: Int
  }

  var body: some View {
    Group {
      if model.editingPlace {
        RecordMealPlacePage(
          model: model, close: { model.editingPlace = false })
      } else {
        let prints = model.meal.items.map(printFor)
        RecordMealSheet(
          title: RecordWords.place(model.meal.place),
          caption: RecordWords.mealCaption(
            model.meal, in: model.snapshot, current: model.isCurrent),
          current: model.isCurrent,
          muted: model.meal.place == .unknown
            || model.meal.place.joiningSelection == .noPlace,
          unsentCount: model.unsentCount, prints: prints, photoVisibility: model.setPrintVisible,
          focusPhoto: lastViewed,
          focusBlocked: model.shownPhoto != nil || model.removing != nil,
          accessibilityExcluded: model.shownPhoto != nil,
          close: close, add: add, changePlace: { model.editingPlace = true },
          show: { id in
            lastViewed = nil
            model.showPhoto(id)
          },
          remove: { model.removing = $0 }
        )
        .overlay {
          if let id = model.shownPhoto, let print = prints.first(where: { $0.id == id }) {
            RecordMealViewer(
              print: print,
              close: {
                model.hidePhoto()
                lastViewed = id
              })
          }
        }
      }
    }
    .task(
      id: ObservationKey(online: online, active: scenePhase == .active, clockChange: clockChange)
    ) {
      if scenePhase == .active { await model.observe(online: online) }
    }
    .onChange(of: model.isCurrent) { model.currentMealChanged() }
    .onChange(of: model.closed) { _, closed in if closed { close() } }
    .alert(.mealRemoveAsk, isPresented: removalPresented, presenting: removalTarget) { item in
      Button(.mealRemoveNo, role: .cancel) {}
      Button(.mealRemoveYes, role: .destructive) { model.remove(item.id, online: online) }
    } message: { item in
      Text(item.isInCameraRoll ? .mealRemoveNoteInRoll : .mealRemoveNote)
    }
    .alert(
      model.problem == .place ? .mealPlaceFailed : .mealRemoveFailed, isPresented: problemPresented
    ) {
      Button(.mealOk) {}.keyboardShortcut(.defaultAction)
    } message: {
      Text(model.problem == .place ? .mealPlaceFailedNote : .mealRemoveFailedNote)
    }
  }

  private var removalTarget: RecordItemView? {
    guard model.isCurrent else { return nil }
    return model.meal.items.first { $0.id == model.removing }
  }

  private var removalPresented: Binding<Bool> {
    Binding(get: { removalTarget != nil }, set: { if !$0 { model.removing = nil } })
  }

  private var problemPresented: Binding<Bool> {
    Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
  }

  /// Builds a lazy, identity-scoped URL reader for each current print.
  private func printFor(_ item: RecordItemView) -> RecordMealPrint {
    let storage = model.storage
    let cache = model.thumbnails
    return RecordMealPrint(
      id: item.id, time: RecordWords.dishTime(item), unsent: model.unsentItemIDs.contains(item.id),
      originalRevision: item.originalRevision,
      url: {
        guard let photo = item.photoID else { return nil }
        return try? await storage.recordPhotoURL(itemID: item.id, photoID: photo)
      },
      thumbnail: {
        guard let photo = item.photoID else { return nil }
        return await cache.image(photoID: photo, size: .sheet) {
          try await storage.recordPhotoURL(itemID: item.id, photoID: photo)
        }
      })
  }
}

/// Applies the same meal-wide location rule from the displayed sheet.
private struct RecordMealPlacePage: View {
  let model: RecordMealFlow
  let close: () -> Void
  @State private var catalog: RecordShopCatalog?
  @State private var area: RecordPlace?
  @State private var resolvingArea = true

  var body: some View {
    RecordMealPlacePicker(
      count: model.meal.items.count, selected: model.meal.place.joiningSelection, area: area,
      catalog: catalog,
      areaWaiting: area == nil && (resolvingArea || model.meal.items.contains(where: \.locating)),
      close: close, select: model.changePlace
    )
    .task(id: model.meal.items.compactMap(\.position).first) {
      resolvingArea = true
      async let catalog = try? model.catalog()
      let resolved = await model.area()
      guard !Task.isCancelled else { return }
      area = resolved
      resolvingArea = false
      self.catalog = await catalog
    }
  }
}

/// Presents the same search field, tiles and recorded-shop rows as the camera's place picker.
struct RecordMealPlacePicker: View {
  let count: Int
  let selected: RecordPlace?
  let area: RecordPlace?
  let catalog: RecordShopCatalog?
  var fixedShops: [String] = []
  var fixedAreaName: String?
  var areaWaiting = false
  let close: () -> Void
  let select: (RecordPlace) -> Void
  @State private var query = ""
  @FocusState private var typing: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  private var offers: RecordShopOffers? { catalog?.offers(query: query) }

  var body: some View {
    RecordMealSurface(fraction: typing ? 1 : 0.66, close: close) { _ in
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: gap(Tokens.Space.space4)) {
          if count > 1 && query.isEmpty { explanation }
          RecordShopField(query: $query, perform: complete) { field in field.focused($typing) }
          if query.isEmpty { tiles }
        }
        shops
      }
      .buttonStyle(.plain)
    }
  }

  /// Explains that the selection immediately applies to every item in the current meal.
  private var explanation: some View {
    let token = Tokens.Typography.footnote
    let countText = JapaneseCounter.join(count, counter: String(localized: .placeMealAfter))
    let words = String(localized: .placeMealBefore) + countText
    return JapaneseCounter.display(words, pointSize: token.size * token.scale(at: textSize))
      .textStyle(token).foregroundStyle(.inkSecondary)
  }

  /// Renders the location of the meal beside the explicit home choice.
  private var tiles: some View {
    let tile = area ?? .noPlace
    let name = fixedAreaName ?? regionLabel(tile)
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: Tokens.Space.space2))
      : AnyLayout(HStackLayout(spacing: gap(Tokens.Space.space3)))
    return layout {
      Button {
        select(.home)
      } label: {
        RecordPlaceTileLabel(name: Text(.placeHome), icon: "house", selected: selected == .home)
      }
      .accessibilityIdentifier("record.place.home")
      Button {
        select(tile)
      } label: {
        RecordPlaceTileLabel(
          name: areaWaiting ? Text(.placeAreaLocating) : Text(verbatim: name),
          icon: "mappin.circle",
          selected: !areaWaiting && (fixedAreaName != nil || (selected ?? .noPlace) == tile),
          waiting: areaWaiting)
      }
      .disabled(areaWaiting)
    }
  }

  /// Lists previously used shops and the add row supplied by the store's matching rules.
  @ViewBuilder private var shops: some View {
    if let offers, !offers.shops.isEmpty || offers.newName != nil {
      VStack(alignment: .leading, spacing: 0) {
        if !offers.shops.isEmpty { shopsHeading }
        ForEach(offers.shops, id: \.shopId) { shop in
          if let id = UUID(uuidString: shop.shopId) {
            Button {
              select(.shop(id))
            } label: {
              RecordShopRow(
                name: Text(verbatim: shop.name), icon: "storefront", selected: selected == .shop(id)
              )
            }
          }
        }
        if let name = offers.newName {
          Button(action: complete) {
            RecordShopRow(name: Text(verbatim: name), icon: "plus", detail: .placeAddNote)
          }
          .accessibilityIdentifier("record.shop.add")
        }
      }
      .padding(.top, gap(query.isEmpty ? Tokens.Space.space6 : Tokens.Space.space2))
    } else if !fixedShops.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        shopsHeading
        ForEach(fixedShops, id: \.self) { name in
          RecordShopRow(name: Text(verbatim: name), icon: "storefront")
        }
      }
      .padding(.top, gap(Tokens.Space.space6))
    }
  }

  private var shopsHeading: some View {
    Text(query.isEmpty ? .placeRecorded : .placeResults)
      .textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
      .accessibilityAddTraits(.isHeader)
  }

  /// Chooses the exact match or allocates the new shop before committing.
  private func complete() {
    if let place = offers?.complete(newID: RecordClock.id()) { select(place) }
  }

  /// Returns the persisted regional label or the common no-place copy.
  private func regionLabel(_ value: RecordPlace) -> String {
    if case .region(let region) = value { return region.label }
    return String(localized: .placeNone)
  }

  /// Scales the same gap used by the camera's place picker.
  private func gap(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

/// Opens one photo at its captured aspect ratio with a separate dismissal action.
struct RecordMealViewer: View {
  let print: RecordMealPrint
  let close: () -> Void
  @State private var zoom: CGFloat = 1
  @GestureState private var magnification: CGFloat = 1
  @GestureState private var drag: CGSize = .zero
  @State private var offset: CGSize = .zero
  @State private var photoSize: CGSize?
  @AccessibilityFocusState(for: .voiceOver) private var readingPhoto: Bool
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @State private var regions = CameraRegions()

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let hasBand = posture == .innerSideways || posture == .outer
        let top = max(safe.safeAreaInsets.top, hasBand ? RecordMealBandLayout.pageTop : 0)
        let bottom = safe.safeAreaInsets.bottom
        let width = min(size.width, max(0, size.height - top - bottom) * Tokens.Photo.photoCapture)
        let controlsY =
          switch posture {
          case .innerUpright:
            CameraLayout(size: size, top: top, bottom: bottom, posture: posture).closeCenter.y
          case .outer, .innerSideways: RecordMealBandLayout.buttonCenter
          case .phone: top + 26
          }
        let frame = CGRect(x: 0, y: 0, width: width, height: width / Tokens.Photo.photoCapture)
        let photo =
          photoSize.map { CameraLayout.imageRect(size: $0, in: frame, fill: false).size }
          ?? frame.size
        let scale = min(4, max(1, zoom * magnification))
        let pan = RecordPhotoPan(
          viewport: size, photo: photo, baseY: (top - bottom) / 2, zoom: scale)
        let proposed = CGSize(width: offset.width + drag.width, height: offset.height + drag.height)
        let drawn = scale > 1 ? pan.clamped(proposed) : drag
        let trailing: CGFloat = hasBand ? 42 : 36
        ZStack {
          Color.black
          RecordMealImage(print: print, pixels: 3072, fit: true, onPhotoSize: { photoSize = $0 })
            .frame(width: frame.width, height: frame.height)
            .scaleEffect(scale)
            .offset(x: drawn.width, y: drawn.height + pan.baseY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(.mealPhoto))
            .accessibilityAddTraits(.isImage)
            .accessibilityFocused($readingPhoto)
            .task { readingPhoto = true }
            .gesture(
              MagnifyGesture().updating($magnification) { value, scale, _ in
                scale = value.magnification
              }.onEnded { value in
                zoom = min(4, max(1, zoom * value.magnification))
                offset = RecordPhotoPan(
                  viewport: size, photo: photo, baseY: pan.baseY, zoom: zoom
                ).clamped(offset)
              }
            )
            .simultaneousGesture(
              DragGesture().updating($drag) { value, motion, _ in
                motion =
                  scale > 1
                  ? value.translation : CGSize(width: 0, height: max(0, value.translation.height))
              }.onEnded { value in
                if scale > 1 {
                  offset = pan.clamped(
                    CGSize(
                      width: offset.width + value.translation.width,
                      height: offset.height + value.translation.height))
                } else if value.translation.height > 100 {
                  close()
                }
              })
          Button(action: close) {
            Image(.cameraCloseGlyph)
              .renderingMode(.template).resizable().frame(width: 20, height: 20)
              .foregroundStyle(.white).frame(width: 44, height: 44)
              .recordGlass()
          }
          .buttonStyle(.plain).accessibilityLabel(Text(.navClose))
          .accessibilityIdentifier("record.viewer.close")
          .position(x: size.width - trailing, y: controlsY)
        }
        .onChange(of: pan) { _, bounds in offset = bounds.clamped(offset) }
        .environment(\.colorScheme, .dark)
        .clipped()
        .background { CameraRegionReader { regions = $0 } }
      }
      .ignoresSafeArea(.container)
    }
    .accessibilityAction(.escape, close)
  }
}
