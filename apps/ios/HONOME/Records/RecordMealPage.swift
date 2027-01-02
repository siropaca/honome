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
  let addWays: (RecordWayRows.Origin) -> RecordWayRows
  var writing = false
  var dishes: RecordDishWindow?
  var openReview: ((UUID) -> Void)?
  var arrange: (() -> Void)?
  var arrangeDish: ((UUID) -> Void)?
  var separateDish: ((UUID) -> Void)?
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.recordQuestionAccount) private var account
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var travel = SheetTravel()
  @State private var placeTravel = SheetTravel()
  @State private var enlargement: Enlargement?
  @State private var visibleFrames = VisibleFrames()

  /// Records return destinations without invalidating the sheet as its geometry changes.
  @MainActor private final class VisibleFrames {
    var rectangles: [UUID: CGRect] = [:]
  }

  private struct Enlargement {
    let print: RecordMealPrint
    let image: CGImage?
    let frame: CGRect
  }

  private struct ObservationKey: Equatable {
    let online: Bool
    let active: Bool
    let clockChange: Int
  }

  var body: some View {
    ZStack {
      let unsent =
        account.map {
          $0.syncScreen.visiblePendingItems(in: model.meal, online: $0.syncDisplayOnline)
        } ?? model.unsentItemIDs
      let prints = model.meal.items.map {
        RecordMealPrint(item: $0, band: model.bandModel, unsent: unsent.contains($0.id))
      }
      let place = RecordWords.place(model.meal.place)
      let current =
        model.closed
        ? model.snapshot.band == .current && model.snapshot.meal?.id == model.id
        : model.isCurrent
      RecordMealSheet(
        title: place.name, current: current,
        muted: place.kind.isMuted,
        unsentCount: unsent.count, prints: prints, photoVisibility: model.setPrintVisible,
        allowsItemRemoval: !model.closed,
        expandedID: enlargement?.print.id,
        expand: { print, image, frame in
          enlargement = Enlargement(print: print, image: image, frame: frame)
          model.showPhoto(print.id)
        },
        frameChanged: { id, frame in visibleFrames.rectangles[id] = frame },
        close: close, addWays: addWays(current ? .currentMeal : .earlierMeal),
        changePlace: {
          placeTravel = SheetTravel()
          model.openPlace()
        },
        show: { id in
          model.showPhoto(id)
        },
        remove: { item in Task { await model.prepareRemoval(item) } },
        dishActions: dishes?.actions(
          surface: .underPhoto, question: model.questionOpening?.question),
        openReview: openReview.map { action in { action(model.id) } },
        arrange: arrange, arrangeDish: arrangeDish, separateDish: separateDish,
        canEditDishes: dishes?.admitsEditing ?? true,
        initiallyOpenFeeling: model.questionOpening?.itemID,
        autoOpenSingle: true,
        cardPresented: writing || dishes?.presentingEdit == true
          || dishes?.mealMemo.presenting == true,
        feelings: dishes?.feelings ?? DishFeelingPanelModel(),
        travel: travel
      )
      .overlay {
        if let enlargement {
          let latest = prints.first { $0.id == enlargement.print.id }
          let print = latest ?? enlargement.print
          let seed = print.photoID == enlargement.print.photoID ? enlargement.image : nil
          RecordMealViewer(
            print: print, seed: seed,
            source: seed == nil ? nil : enlargement.frame,
            returnFrame: { latest.flatMap { visibleFrames.rectangles[$0.id] } },
            removed: model.closed || latest == nil || latest?.photoWait?.unavailable == true,
            close: {
              model.hidePhoto()
              self.enlargement = nil
            })
        }
      }
      if model.editingPlace {
        RecordMealPlacePage(
          model: model, travel: placeTravel, close: model.closePlace)
      }
    }
    .task(
      id: ObservationKey(online: online, active: scenePhase == .active, clockChange: clockChange)
    ) {
      if scenePhase == .active { await model.observe(online: online) }
    }
    .onChange(of: model.closed && !model.removal.presenting, initial: true) { _, canClose in
      if canClose {
        travel.dismiss(
          reduced: reduced, alongside: model.editingPlace ? placeTravel : nil, close: close)
      }
    }
    .modifier(
      RecordRemovalLayer(flow: model.removal, online: online) {
        model.removeConfirmed($0, online: online)
      }
    )
    .modifier(RecordMealProblemAlert(model: model))
  }
}

struct RecordMealProblemAlert: ViewModifier {
  let model: RecordMealFlow

  /// Clears the meal's scoped problem when the notice is dismissed.
  func body(content: Content) -> some View {
    content.noticeAlert(
      Text(model.problem?.title ?? .mealRemoveFailed),
      isPresented: Binding(
        get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }),
      presenting: model.problem, message: { Text($0.note) },
      dismissID: "record.meal.problem.dismiss")
  }
}

extension RecordMealPrint {
  /// Builds a lazy, identity-scoped URL reader for the sheet and card.
  @MainActor init(item: RecordItemView, band: RecordBandModel, unsent: Bool = false) {
    self.init(
      itemID: item.id, photoID: item.photoID, band: band, name: item.name ?? "",
      originalRevision: item.originalRevision, unsent: unsent,
      hasReadablePhoto: item.hasReadablePhoto,
      sourceItemID: item.isGrouped ? item.photos.first?.itemID : nil,
      photoAbsent: item.isWrittenWithoutPhoto)
    feeling = item.feelingAnswer
    isGrouped = item.isGrouped
    gallery = Self.gallery(for: item, band: band)
  }

  /// Creates a print and defers its photo read until the print is drawn.
  @MainActor init(
    itemID: UUID, photoID: UUID?, band: RecordBandModel, name: String,
    originalRevision: Int64? = nil, unsent: Bool = false,
    printID: UUID? = nil, hasReadablePhoto: Bool = false, sourceItemID: UUID? = nil,
    photoAbsent: Bool = false
  ) {
    let storage = band.storage
    let cache = band.thumbnails
    let wait: DaysPhoto.State? =
      photoAbsent || hasReadablePhoto ? nil : photoID == nil ? .waiting : band.photoWait(photoID)
    let isCurrent: @Sendable () async -> Bool = {
      guard let photoID, let sourceItemID else { return true }
      return
        (try? await storage.hasLiveRecordPhoto(
          itemID: itemID, photoID: photoID, sourceItemID: sourceItemID)) == true
    }
    let original: @Sendable () async throws -> URL? = {
      guard let photoID, wait?.unavailable != true else { return nil }
      return try await storage.recordPhotoURL(
        itemID: itemID, photoID: photoID, sourceItemID: sourceItemID)
    }
    let load: @Sendable (RecordThumbnailCache.Size) async -> CGImage? = { size in
      guard let photoID, await isCurrent() else { return nil }
      let image = await cache.image(
        photoID: photoID, size: size,
        preview: { try await storage.recordPreviewURL(photoID: photoID, visible: true) },
        repairPreview: { try await storage.repairRecordPreview(photoID: photoID, failedURL: $0) },
        original: original)
      guard !Task.isCancelled, await isCurrent() else { return nil }
      return image
    }
    self.init(
      id: printID ?? itemID, photoID: photoID,
      photoAbsent: photoAbsent, photoWait: wait, unsent: unsent, name: name,
      originalRevision: originalRevision,
      previewVersion: photoID.flatMap { band.previewVersions[$0] },
      url: { try? await original() },
      thumbnail: { await load(.sheet) },
      smallThumbnail: { await load(.days) },
      stillInGroup: sourceItemID == nil ? nil : isCurrent,
      previewEvents: { await storage.recordPreviewChanges() })

  }
}

/// Applies the same meal-wide location rule from the displayed sheet.
struct RecordMealPlacePage: View {
  let model: RecordMealFlow
  let travel: SheetTravel
  let close: () -> Void
  @State private var catalog: RecordShopCatalog?
  @State private var area: RecordPlace?
  @State private var resolvingArea = true

  var body: some View {
    RecordMealPlacePicker(
      current: model.isCurrent, count: model.placeOpening?.items.count ?? 0,
      selected: model.placeOpening?.place.joiningSelection,
      area: area,
      catalog: catalog,
      areaWaiting: area == nil && (resolvingArea || model.meal.items.contains(where: \.locating)),
      close: close, select: model.changePlace, travel: travel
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

/// A review uses the same picker without opening the meal band sheet underneath it.
struct RecordReviewPlaceLayer: View {
  let model: RecordMealFlow
  let online: Bool
  let close: () -> Void
  @State private var travel = SheetTravel()
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    Color.clear.allowsHitTesting(false)
      .overlay {
        if model.editingPlace {
          RecordMealPlacePage(model: model, travel: travel, close: model.closePlace)
        }
      }
      .modifier(RecordMealProblemAlert(model: model))
      .task { await model.observe(online: online) }
      .onChange(of: model.closed) { _, closed in
        if closed { travel.dismiss(reduced: reduced, close: model.closePlace) }
      }
      .onChange(of: !model.editingPlace && !model.working && model.problem == nil) { _, done in
        if done { close() }
      }
  }
}

/// Presents the same search field, tiles and recorded-shop rows as the camera's place picker.
struct RecordMealPlacePicker: View {
  /// Whether the meal is いまの食事; the explanation names any other one as この食事.
  let current: Bool
  let count: Int
  let selected: RecordPlace?
  let area: RecordPlace?
  let catalog: RecordShopCatalog?
  var fixedShops: [String] = []
  var fixedAreaName: String?
  /// The recorded shop a fixed scene marks as chosen, instead of its area.
  var fixedShop: String?
  var areaWaiting = false
  let close: () -> Void
  let select: (RecordPlace) -> Void
  @State private var query = ""
  @State var travel = SheetTravel()
  @FocusState private var typing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize

  private var offers: RecordShopOffers? { catalog?.offers(query: query) }

  var body: some View {
    PaperSheet(
      fraction: typing ? 1 : 0.66, controlID: "record.meal.place", close: close,
      travel: travel
    ) {
      _, _, _ in
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: gap(Tokens.Space.space4)) {
          if count > 1 && query.isEmpty { explanation }
          RecordShopField(query: $query, perform: complete) { field in field.focused($typing) }
          if query.isEmpty { tiles }
        }
        shops
      }
      .buttonStyle(PressStyle.words)
    }
  }

  /// Explains that the selection immediately applies to every item in the meal.
  private var explanation: some View {
    let token = Tokens.Typography.footnote
    let countText = RecordWords.count(count, .placeMealAfter)
    let meal: LocalizedStringResource = current ? .placeMealBefore : .placeMealBeforeThis
    let words = String(localized: meal) + countText
    return JapaneseCounter.display(words, pointSize: token.size * token.scale(at: textSize))
      .textStyle(token).foregroundStyle(.inkSecondary)
      .accessibilityIdentifier(
        current ? "record.place.explanation.now" : "record.place.explanation.this")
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
        choose(.home)
      } label: {
        RecordPlaceTileLabel(name: Text(.placeHome), icon: .home, selected: selected == .home)
      }
      .accessibilityIdentifier("record.place.home")
      Button {
        choose(tile)
      } label: {
        RecordPlaceTileLabel(
          name: areaWaiting ? Text(.placeAreaLocating) : Text(verbatim: name),
          icon: .pin,
          selected: !areaWaiting
            && (fixedAreaName == nil ? (selected ?? .noPlace) == tile : fixedShop == nil),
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
              choose(.shop(id))
            } label: {
              RecordShopRow(
                name: Text(verbatim: shop.name), icon: .shop, selected: selected == .shop(id)
              )
            }
          }
        }
        if let name = offers.newName {
          Button(action: complete) {
            RecordShopRow(name: Text(verbatim: name), icon: .plus, detail: .placeAddNote)
          }
          .accessibilityIdentifier("record.shop.add")
        }
      }
      .padding(.top, gap(query.isEmpty ? Tokens.Space.space6 : Tokens.Space.space2))
    } else if !fixedShops.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        shopsHeading
        ForEach(fixedShops, id: \.self) { name in
          RecordShopRow(
            name: Text(verbatim: name), icon: .shop, selected: name == fixedShop)
        }
      }
      .padding(.top, gap(Tokens.Space.space6))
    }
  }

  private var shopsHeading: some View {
    Text(query.isEmpty ? .placeRecorded : .placeResults)
      .textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
  }

  /// Chooses the exact match or allocates the new shop before committing.
  private func complete() {
    if let place = offers?.complete(newID: RecordClock.id()) { choose(place) }
  }

  /// Keeps the chosen row and the keyboard layout in place until the sheet leaves.
  private func choose(_ place: RecordPlace) {
    guard travel.acceptsAction else { return }
    travel.dismiss(reduced: reduced) { select(place) }
  }

  /// Returns the persisted regional label or the common no-place copy.
  private func regionLabel(_ value: RecordPlace) -> String {
    if case .region(let region) = value { return region.label }
    return RecordWords.place(.noPlace).name
  }

  /// Scales the same gap used by the camera's place picker.
  private func gap(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

/// Opens one photo at its captured aspect ratio with a separate dismissal action.
struct RecordMealViewer: View {
  let print: RecordMealPrint
  var seed: CGImage?
  var source: CGRect?
  var returnFrame: () -> CGRect? = { nil }
  var removed = false
  let close: () -> Void
  @State private var selectedPhotoID: UUID?
  private var selectedPrint: RecordMealPrint {
    print.gallery.first { $0.id == selectedPhotoID } ?? print
  }
  private var selectedGalleryID: UUID { selectedPrint.photoID ?? selectedPrint.id }
  private var selectedSeed: CGImage? { selectedPhotoID == nil ? seed : selectedPrint.image }
  @State private var gesture = RecordPhotoGesture()
  @GestureState private var touchingPhoto = false
  @State private var photoSize: CGSize?
  @State private var shown = false
  @State private var closing = false
  @State private var closingFrame: CGRect?
  @Environment(\.accessibilityReduceMotion) private var reduced

  /// Retains the viewer until its photo reaches the grid or fades out.
  private func dismiss() {
    guard !closing else { return }
    let canReturn = selectedGalleryID == (print.photoID ?? print.id) || print.gallerySelected != nil
    closingFrame = removed || !canReturn ? nil : returnFrame()
    closing = true
    withAnimation(
      .easeOut(
        duration: reduced ? RecordMotionView.fade : Tokens.Motion.PhotoMotion.closeMs / 1000),
      completionCriteria: .removed
    ) {
      shown = false
    } completion: {
      close()
    }
  }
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
        let top = max(safe.safeAreaInsets.top, hasBand ? RailPlace.pageTop : 0)
        let bottom = safe.safeAreaInsets.bottom
        let hasThumbnails = print.gallery.count > 1
        let thumbnailInset = Tokens.Space.space3
        let thumbnailHeight = hasThumbnails ? RecordPhotoThumbs.side + thumbnailInset * 2 : 0
        let room = max(0, size.height - top - bottom - thumbnailHeight)
        let width = min(size.width, room * Tokens.Photo.photoCapture)
        // The viewer hides the clock, which leaves the upright Duo without a safe area at the top.
        let closeTop = posture == .innerUpright ? max(top, RailPlace.pageTop) : top
        let closeCenter = RailPlace.center(
          in: size, placement: hasBand ? .duo : .page(edge: .trailing, safeTop: closeTop),
          occlusions: regions.occlusions)
        let frame = CGRect(x: 0, y: 0, width: width, height: width / Tokens.Photo.photoCapture)
        let imageSize = photoSize ?? selectedSeed.map { CGSize(width: $0.width, height: $0.height) }
        let photo = imageSize.map { SurfaceMotion.fittedPhoto($0, in: frame).size } ?? frame.size
        let pan = RecordPhotoPan(
          viewport: size, photo: photo, baseY: (top - bottom - thumbnailHeight) / 2,
          zoom: gesture.zoom)
        let drawn = pan.clamped(gesture.offset)
        let global = full.frame(in: .global)
        let destination = CGRect(
          x: (size.width - photo.width) / 2, y: (size.height - photo.height) / 2 + pan.baseY,
          width: photo.width, height: photo.height)
        let target = closing ? closingFrame : source
        let traveling = !shown && !reduced && target?.isEmpty == false
        let box =
          traveling
          ? (target ?? .zero).offsetBy(dx: -global.minX, dy: -global.minY) : destination
        let pull = gesture.pull
        let progress = min(1, pull / max(size.height, 1))

        ZStack {
          Color.black.opacity(shown ? (reduced ? 1 : 1 - progress) : 0)
          RecordMealImage(
            print: selectedPrint, pixels: 3072, fit: true, onPhotoSize: { photoSize = $0 },
            seed: selectedSeed, fillsFrame: true, explains: true
          )
          .id(selectedPrint.id)
          .frame(width: box.width, height: box.height)
          .clipShape(.rect(cornerRadius: traveling ? Tokens.Radius.radiusPhoto : 0))
          .scaleEffect(traveling ? 1 : gesture.zoom)
          .scaleEffect(traveling || reduced ? 1 : 1 - progress * 0.32)
          .offset(x: traveling ? 0 : drawn.width, y: traveling ? 0 : drawn.height)
          .offset(y: traveling || reduced ? 0 : pull)
          .opacity(shown || traveling ? 1 : 0)
          .position(x: box.midX, y: box.midY)
          Color.clear
            .contentShape(.rect)
            .gesture(
              SpatialEventGesture(coordinateSpace: .global)
                .updating($touchingPhoto) { _, touching, _ in touching = true }
                .onChanged { events in movePhoto(events, in: pan) }
                .onEnded { events in
                  finishPhoto(
                    at: events.map(\.timestamp).max(),
                    cancelled: events.contains { $0.phase == .cancelled })
                }
            )
          if hasThumbnails {
            VStack {
              Spacer()
              ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                  RecordPhotoThumbs(
                    photos: print.gallery, selected: selectedGalleryID,
                    identifierPrefix: "record.viewer.photoThumb",
                    select: { index in
                      let entry = print.gallery[index]
                      guard selectedGalleryID != (entry.photoID ?? entry.id) else { return }
                      gesture = RecordPhotoGesture()
                      photoSize = nil
                      selectedPhotoID = entry.id
                      print.gallerySelected?(entry.id)
                    }
                  )
                  .padding(thumbnailInset)
                  .frame(
                    minWidth: max(0, size.width - (hasBand ? RailPlace.width : 0)))
                }
                .scrollIndicators(.hidden)
                .onChange(of: selectedGalleryID, initial: true) { _, id in
                  proxy.scrollTo(id, anchor: .center)
                }
              }
              .padding(.trailing, hasBand ? RailPlace.width : 0)
              .padding(.bottom, bottom)
            }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown && !closing)
          }
          if let closeCenter {
            RoundGlassButton(icon: .close, ground: .photo, action: dismiss)
              .accessibilityIdentifier("record.viewer.close")
              .position(closeCenter)
              .opacity(shown ? 1 : 0)
              .animation(
                .easeOut(duration: RecordMotionView.fade).delay(
                  shown && !reduced ? Tokens.Motion.PhotoMotion.openMs / 2000 : 0), value: shown
              )
              .allowsHitTesting(shown && !closing)
          }
        }
        .task {
          if removed {
            dismiss()
          } else {
            withAnimation(
              .easeOut(
                duration: reduced ? RecordMotionView.fade : Tokens.Motion.PhotoMotion.openMs / 1000)
            ) {
              shown = true
            }
          }
        }
        .onChange(of: removed) { _, value in if value { dismiss() } }
        .onChange(of: touchingPhoto) { _, touching in
          if !touching { finishPhoto(at: nil, cancelled: true) }
        }
        .onChange(of: pan) { _, bounds in gesture.constrain(to: bounds) }
        #if INTERNAL && targetEnvironment(simulator)
          .overlay(alignment: .bottomLeading) {
            if ProcessInfo.processInfo.arguments.contains("-record-test-motion") {
              UITestSignal("tests.photoZoomed", gesture.zoom > 1 ? "1" : "0")
              .allowsHitTesting(false)
            }
          }
        #endif
        .environment(\.colorScheme, .dark)
        .clipped()
        .background { CameraRegionReader { regions = $0 } }
      }
      .ignoresSafeArea(.container)
    }
  }
  /// Lets the pull glide back while the pinch starts from the current scale.
  private func movePhoto(_ events: SpatialEventCollection, in pan: RecordPhotoPan) {
    guard shown, !closing else { return }
    let contacts = events.filter { $0.phase == .active }
      .map { RecordPhotoGesture.Sample(point: $0.location, time: $0.timestamp) }
    var next = gesture
    next.move(contacts)
    next.constrain(
      to: RecordPhotoPan(
        viewport: pan.viewport, photo: pan.photo, baseY: pan.baseY, zoom: next.zoom))
    if contacts.count > 1, gesture.pull > 0 {
      withAnimation(returnAnimation) { gesture = next }
    } else {
      gesture = next
    }
  }

  /// Returns a short or cancelled pull, keeping the scale set by any preceding pinch.
  private func finishPhoto(at time: TimeInterval?, cancelled: Bool) {
    guard shown, !closing else { return }
    var next = gesture
    if next.finish(at: time, cancelled: cancelled) {
      dismiss()
    } else {
      withAnimation(returnAnimation) { gesture = next }
    }
  }

  private var returnAnimation: Animation {
    .easeOut(duration: reduced ? RecordMotionView.fade : Tokens.Motion.PhotoMotion.closeMs / 1000)
  }

}
