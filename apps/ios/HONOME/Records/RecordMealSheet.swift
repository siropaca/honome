import HONOMEDesign
import HONOMEShell
import HONOMEStore
import SwiftUI

/// The common content for the live meal sheet and the spec's fixed patterns.
struct RecordMealPrint: Identifiable {
  let id: UUID
  var photoID: UUID?
  var photoAbsent = false
  var hasMultiplePhotos = false
  var photoWait: DaysPhoto.State?
  var unsent = false
  var name = ""
  var feeling: DishFeeling?
  var image: CGImage?
  var originalRevision: Int64?
  var previewVersion: Int?
  var url: (@Sendable () async -> URL?)?
  var thumbnail: (@Sendable () async -> CGImage?)?
  var smallThumbnail: (@Sendable () async -> CGImage?)?
  var stillInGroup: (@Sendable () async -> Bool)?
  /// Empty on a single print and on each entry in a gallery.
  var gallery: [RecordMealPrint] = []
  var gallerySelected: ((UUID) -> Void)?
  var previewEvents: (@Sendable () async -> AsyncStream<UUID>)?
  var revision: RecordPhotoRevision {
    .init(original: originalRevision, preview: previewVersion)
  }

  var photoVersion: PhotoVersion {
    .init(id: id, photoID: photoID, revision: revision, wait: photoWait)
  }

  struct PhotoVersion: Equatable {
    let id: UUID
    let photoID: UUID?
    let revision: RecordPhotoRevision
    let wait: DaysPhoto.State?
  }
}

/// Draws the fixed two-column grid and keeps the footer outside its scroll view.
struct RecordMealSheet: View {
  let title: String
  let current: Bool
  var muted = false
  var unsentCount = 0
  let prints: [RecordMealPrint]
  var photoVisibility: ((UUID, Bool) -> Void)?
  var menuItem: UUID?
  var allowsItemRemoval: Bool?
  var expandedID: UUID?
  var expand: ((RecordMealPrint, CGImage?, CGRect) -> Void)?
  var frameChanged: ((UUID, CGRect?) -> Void)?
  let close: () -> Void
  let add: () -> Void
  let changePlace: () -> Void
  let show: (UUID) -> Void
  let remove: (UUID) -> Void
  var dishActions: DishSheetActions?
  var openReview: (() -> Void)?
  var arrange: (() -> Void)?
  var arrangeDish: ((UUID) -> Void)?
  var separateDish: ((UUID) -> Void)?
  var canEditDishes = true
  var initiallyOpenFeeling: UUID?
  var autoOpenSingle = false
  var cardPresented = false
  @State var feelings = DishFeelingPanelModel()
  @State private var feelingSurface = DishFeelingSurface(entry: .sheet, id: UUID())
  @State private var feelingFrames: [UUID: CGRect] = [:]
  @State private var photoFrames: [UUID: CGRect] = [:]
  @State private var autoOpening = RecordBandAutoOpening()
  @State private var bookPanel: (session: ObjectIdentifier, frame: CGRect)?
  @State private var nameFrames: [UUID: CGRect] = [:]
  @Environment(\.scenePhase) private var scenePhase
  @State var travel = SheetTravel()
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize

  private var canRemoveItem: Bool { allowsItemRemoval ?? current }

  var body: some View {
    mealSurface
      .onPreferenceChange(DishFeelingAnchors.self) { feelingFrames = $0 }
      .onChange(of: prints.map(\.id)) { _, items in
        feelings.retainItems(Set(items), on: feelingSurface)
        if autoOpenSingle, let initiallyOpenFeeling, items != [initiallyOpenFeeling] {
          cancelAutoOpening()
        }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background {
          cancelAutoOpening()
          feelings.leave(on: feelingSurface)
        }
      }
      .onChange(of: cardPresented) { _, presented in
        if presented { cancelAutoOpening() }
      }
      .onDisappear { feelings.leave(on: feelingSurface) }
      .onChange(of: readyAutoOpening, initial: true) { _, id in
        guard let id, readyAutoOpening == id, let dishActions else { return }
        cancelAutoOpening()
        openFeeling(id, actions: dishActions)
      }
      .noticeAlert(
        Text(feelingNotice?.title ?? .dishFailed),
        isPresented: Binding(
          get: { feelingNotice != nil },
          set: { if !$0, scenePhase == .active { feelings.dismissFailure(on: .sheet) } }
        ),
        message: feelingNotice?.note.map { Text($0) },
        dismissID: "record.dish.feeling.failure.dismiss")
  }

  private var feelingNotice: DishFeelingPanelModel.Notice? {
    scenePhase == .active ? feelings.notice(for: .sheet) : nil
  }

  private var mealSurface: some View {
    let decoration: ((CGRect, CGRect, CGFloat, CGRect) -> AnyView)? = dishActions.map { actions in
      { page, global, bottom, visible in
        AnyView(
          feelingOverlay(actions, page: page, global: global, bottom: bottom, visible: visible))
      }
    }
    return PaperSheet(
      close: close, footer: current ? AnyView(footer) : nil, travel: travel,
      decoration: decoration, onInteraction: cancelAutoOpening
    ) { width, _, _ in
      VStack(alignment: .leading, spacing: 0) {
        heading.padding(
          .bottom, space(dishActions == nil ? Tokens.Space.space4 : Tokens.Space.space5)
        )
        .opacity(ownedFeeling == nil ? 1 : Tokens.Motion.DishFeelingMotion.othersOpacity)
        .animation(FeelingPanel.fade, value: openPanel)
        LazyVGrid(
          columns: Array(
            repeating: GridItem(
              .flexible(minimum: 0), spacing: Tokens.Layout.printGap, alignment: .top), count: 2),
          alignment: .leading,
          spacing: space(dishActions == nil ? Tokens.Space.space3 : Tokens.Space.space5)
        ) {
          ForEach(prints) { print in
            cell(print, size: max(0, (width - Tokens.Layout.printGap) / 2))
          }
        }
        if let arrange {
          InkTextButton(title: Text(.arrangeTitle), icon: .merge) {
            cancelAutoOpening()
            if travel.acceptsAction { arrange() }
          }
          .accessibilityIdentifier("record.arrange.open")
          .frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.top, space(Tokens.Space.space2))
          .opacity(ownedFeeling == nil ? 1 : Tokens.Motion.DishFeelingMotion.othersOpacity)
          .animation(FeelingPanel.fade, value: openPanel)
        }
      }
      #if INTERNAL && targetEnvironment(simulator)
        .overlay(alignment: .topLeading) {
          RecordViewIdentityProbe(name: "tests.record.gridIdentity")
        }
      #endif
    }
  }

  private var autoOpeningPending: Bool { initiallyOpenFeeling != nil && !autoOpening.consumed }

  private var readyAutoOpening: UUID? {
    guard
      autoOpening.permits(
        sceneActive: scenePhase == .active, photoExpanded: expandedID != nil,
        cardPresented: cardPresented || feelings.hasWork),
      travel.finishedOpening,
      travel.acceptsAction, canEditDishes, let id = initiallyOpenFeeling,
      !autoOpenSingle || prints.map(\.id) == [id],
      photoFrames[id]?.isEmpty == false, feelingFrames[id]?.isEmpty == false
    else { return nil }
    return id
  }

  /// Stops the pending automatic opening after an explicit interaction.
  private func cancelAutoOpening() {
    if autoOpeningPending { autoOpening.consume() }
  }

  /// Opens the feeling panel for the current version of the dish.
  private func openFeeling(_ id: UUID, actions: DishSheetActions) {
    guard let print = prints.first(where: { $0.id == id }) else { return }
    feelings.open(item: id, name: print.name, actions: actions, surface: feelingSurface)
  }

  private var ownedFeeling: DishFeelingPanelModel.Session? {
    guard let session = feelings.active, session.surface == feelingSurface else { return nil }
    return session
  }
  private var openPanel: ObjectIdentifier? { ownedFeeling.map(ObjectIdentifier.init) }

  /// Keeps the floating panel and the sheet’s dimming in step.
  private func feelingOverlay(
    _ actions: DishSheetActions, page: CGRect, global: CGRect, bottom: CGFloat, visible: CGRect
  )
    -> some View
  {
    ZStack {
      feelingPanel(actions, page: page, global: global, bottom: bottom, visible: visible)
    }
    .animation(FeelingPanel.fade, value: openPanel)
  }

  @ViewBuilder
  /// Places the open panel at its measured line and routes taps to neighboring dishes.
  private func feelingPanel(
    _ actions: DishSheetActions, page: CGRect, global: CGRect, bottom: CGFloat, visible: CGRect
  )
    -> some View
  {
    if let session = ownedFeeling, let line = feelingFrames[session.item] {
      FeelingPanel(
        session: session, model: feelings,
        line: line.offsetBy(dx: -global.minX, dy: -global.minY),
        page: page, safeBottom: bottom,
        measured: { frame in
          let absolute = frame.offsetBy(dx: global.minX, dy: global.minY)
          bookPanel = page.minX > 0 ? (ObjectIdentifier(session), absolute) : nil
        }
      ) { point in
        let globalPoint = CGPoint(x: point.x + global.minX, y: point.y + global.minY)
        if canEditDishes,
          let target = feelingFrames.first(where: {
            page.contains(point) && visible.contains(globalPoint) && $0.value.contains(globalPoint)
              && $0.key != session.item
          })?.key
        {
          openFeeling(target, actions: actions)
        } else {
          feelings.leave(on: feelingSurface)
        }
      }
      .id(ObjectIdentifier(session))
      .transition(.opacity)
    }
  }

  /// Uses the mock's compact heading and room for the place change action.
  private var heading: some View {
    VStack(alignment: .leading, spacing: 0) {
      let columns =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading))
        : AnyLayout(HStackLayout(spacing: space(Tokens.Space.space4)))
      columns {
        if let openReview {
          Button {
            cancelAutoOpening()
            if travel.acceptsAction {
              feelings.leave(on: feelingSurface)
              travel.dismiss(reduced: reduced, close: openReview)
            }
          } label: {
            HStack(spacing: Tokens.Space.space2) {
              headingName
              Chevron().foregroundStyle(.inkSecondary)
              Spacer(minLength: 0)
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("record.meal.title")
        } else {
          headingName
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("record.meal.title")
        }
        InkTextButton(title: Text(.placeChange)) {
          cancelAutoOpening()
          if travel.acceptsAction { changePlace() }
        }
        .accessibilityIdentifier("record.meal.place")
        .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : nil, alignment: .trailing)
      }
      if unsentCount > 0 {
        let note =
          RecordWords.count(unsentCount, .mealDishes) + String(localized: .mealUnsentNote)
        NoticeRow(
          icon: .caution, title: String(localized: .mealUnsentTitle), note: note, caution: true
        )
        .padding(.top, space(Tokens.Space.space2))
        .accessibilityIdentifier("record.meal.unsentCaution")
      }
    }
  }

  private var headingName: some View {
    Text(verbatim: title)
      .textStyle(Tokens.Typography.title)
      .foregroundStyle(muted ? .inkPlaceholder : .ink)
  }

  /// Fits the add button to the same width as the grid.
  private var footer: some View {
    WideButton(title: Text(.mealAdd), icon: .camera) {
      cancelAutoOpening()
      guard travel.acceptsAction else { return }
      travel.dismiss(reduced: reduced, close: add)
    }
    .accessibilityIdentifier("record.meal.add")
    .opacity(ownedFeeling == nil ? 1 : 0)
    .animation(FeelingPanel.fade, value: openPanel)
    .allowsHitTesting(ownedFeeling == nil)
  }

  /// Hides a neighboring name when the Duo panel covers only part of it.
  private func hidesNameBesidePanel(_ id: UUID) -> Bool {
    guard let session = ownedFeeling, let bookPanel, bookPanel.session == openPanel,
      session.item != id, let frame = nameFrames[id]
    else { return false }
    return frame.intersects(bookPanel.frame) && !bookPanel.frame.contains(frame)
  }

  /// Measures the name so the panel does not leave partly covered letters visible.
  private func nameLine(_ print: RecordMealPrint) -> some View {
    DishNameLine(name: print.name)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        nameFrames[print.id] = $0
      }
      .opacity(hidesNameBesidePanel(print.id) ? 0 : 1)
  }

  /// Puts the name, menu and feeling under a same-sized print.
  private func cell(_ print: RecordMealPrint, size: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      RecordMealTile(
        print: print, size: size, hidden: expandedID == print.id,
        showsZoom: ownedFeeling == nil,
        onTap: cancelAutoOpening,
        show: { image, frame in
          guard travel.acceptsAction else { return }
          if let expand { expand(print, image, frame) } else { show(print.id) }
        },
        visibility: { photoVisibility?(print.id, $0) },
        frameChanged: {
          photoFrames[print.id] = $0
          frameChanged?(print.id, $0)
        })
      HStack(alignment: .top, spacing: 0) {
        if let dishActions {
          Group {
            if print.name.isEmpty {
              Button {
                cancelAutoOpening()
                if travel.acceptsAction {
                  feelings.edit(print.id, actions: dishActions, startingName: true)
                }
              } label: {
                nameLine(print)
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("record.dish.openName")
              .disabled(!canEditDishes)
            } else {
              nameLine(print)
            }
          }
          .padding(.vertical, space(Tokens.Space.space5) / 2)
          .frame(maxWidth: .infinity, minHeight: Tokens.Touch.touchLeast, alignment: .topLeading)
        } else {
          Spacer(minLength: 0)
        }
        if print.unsent, dishActions != nil {
          Text(.mealUnsent)
            .textStyle(Tokens.Typography.caption2)
            .foregroundStyle(.inkSecondary)
            .frame(minHeight: Tokens.Touch.touchLeast)
            .accessibilityIdentifier("record.dish.unsent")
        }
        if canRemoveItem || (dishActions != nil && canEditDishes) {
          Menu {
            DishMenuRows(
              edit: canEditDishes
                ? dishActions.map { actions in
                  guardedMenuAction { feelings.edit(print.id, actions: actions) }
                } : nil,
              withOthers: canEditDishes && prints.count > 1
                ? dishMenuAction(arrangeDish, item: print.id) : nil,
              apart: canEditDishes && print.hasMultiplePhotos
                ? dishMenuAction(separateDish, item: print.id) : nil,
              remove: canRemoveItem ? guardedMenuAction { remove(print.id) } : nil)
          } label: {
            MoreDots()
              .foregroundStyle(.inkSecondary)
              .frame(
                width: Tokens.Touch.touchLeast, height: Tokens.Touch.touchLeast,
                alignment: .trailing
              )
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .simultaneousGesture(
            TapGesture().onEnded { cancelAutoOpening() }, isEnabled: autoOpeningPending
          )
          .menuOrder(.fixed)
          .accessibilityIdentifier("record.meal.more")
        }
      }
      #if INTERNAL
        .overlay(alignment: removalMenuAlignment(print)) {
          if menuItem == print.id, let dishActions {
            drawnDishMenu(print, actions: dishActions)
          }
        }
      #endif
      .zIndex(menuItem == print.id ? 1 : 0)
      if let dishActions {
        DishFeelingLine(feeling: print.feeling) {
          cancelAutoOpening()
          if canEditDishes, travel.acceptsAction { openFeeling(print.id, actions: dishActions) }
        }
        .background {
          GeometryReader { geometry in
            Color.clear.preference(
              key: DishFeelingAnchors.self, value: [print.id: geometry.frame(in: .global)])
          }
        }
        .disabled(!canEditDishes)
      }
    }
    .opacity(
      ownedFeeling.map {
        $0.item == print.id ? 1 : Tokens.Motion.DishFeelingMotion.othersOpacity
      } ?? 1
    )
    .animation(FeelingPanel.fade, value: openPanel)
    #if INTERNAL
      .overlay(alignment: .bottomTrailing) {
        if menuItem == print.id, dishActions == nil {
          DrawnMenu(style: .removalOnly)
          .offset(y: -36)
          .zIndex(2)
        }
      }
    #endif
    .zIndex(menuItem == print.id ? 1 : 0)
  }

  /// Accepts native menu selections whose drag can end over the sheet's source button.
  private func guardedMenuAction(_ action: @escaping () -> Void) -> () -> Void {
    {
      cancelAutoOpening()
      if travel.shown, !travel.isClosing { action() }
    }
  }

  /// Binds a native menu action to the dish that opened the menu.
  private func dishMenuAction(_ action: ((UUID) -> Void)?, item: UUID) -> (() -> Void)? {
    action.map { action in guardedMenuAction { action(item) } }
  }

  #if INTERNAL
    /// Keeps the open fixture within the first column when there are two dishes.
    private func removalMenuAlignment(_ print: RecordMealPrint) -> Alignment {
      let startsFirstColumn = prints.firstIndex(where: { $0.id == print.id })?.isMultiple(of: 2)
      return allowsItemRemoval == true && menuItem == print.id && startsFirstColumn == true
        ? .topLeading : .topTrailing
    }

    /// Connects an already-open fixture to the same dish actions as the live sheet.
    @ViewBuilder private func drawnDishMenu(_ print: RecordMealPrint, actions: DishSheetActions)
      -> some View
    {
      if allowsItemRemoval == true {
        DrawnMenu(
          style: .shownRemoval, edit: { feelings.edit(print.id, actions: actions) },
          remove: { remove(print.id) }
        )
        .frame(width: 224)
        .offset(y: -112)
      } else {
        DrawnMenu(
          style: .shownDish,
          edit: {
            cancelAutoOpening()
            feelings.edit(print.id, actions: actions)
          },
          remove: current
            ? {
              cancelAutoOpening()
              remove(print.id)
            } : nil
        )
        .frame(width: 224)
        .offset(y: 32)
      }
    }
  #endif

  /// Applies the shared Dynamic Type spacing tier.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

/// Measures the exact cropped print and passes its already decoded thumbnail to the viewer.
private struct RecordMealTile: View {
  let print: RecordMealPrint
  let size: CGFloat
  let hidden: Bool
  let showsZoom: Bool
  let onTap: () -> Void
  let show: (CGImage?, CGRect) -> Void
  let visibility: (Bool) -> Void
  let frameChanged: (CGRect?) -> Void
  @State private var frame: CGRect = .zero
  @State private var visible = false
  @State private var bitmap: CGImage?

  @State private var hasOriginal = false

  /// The small picture opens too, and the original takes its place in the viewer when it arrives.
  private var canEnlarge: Bool {
    !original.unavailable && (bitmap != nil || hasOriginal)
  }

  private struct Original: Equatable {
    let id: UUID?
    let revision: Int64?
    let unavailable: Bool
  }

  private var original: Original {
    .init(
      id: print.photoID, revision: print.originalRevision,
      unavailable: print.photoWait?.unavailable == true)
  }

  var body: some View {
    Button {
      onTap()
      guard canEnlarge else { return }
      show(bitmap, frame)
    } label: {
      RecordMealImage(print: print, pixels: 700, onBitmap: { bitmap = $0 }, largePlaceholder: true)
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
        .overlay(alignment: .bottomTrailing) {
          if bitmap != nil, showsZoom, canEnlarge {
            ZoomMark()
              .padding(Tokens.Space.space2)
          }
        }
        .opacity(hidden ? 0 : 1)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("record.meal.photo")
    .task(id: original) {
      let selected = original
      hasOriginal = false
      guard !selected.unavailable else { return }
      let available = if let url = print.url { await url() != nil } else { print.image != nil }
      if !Task.isCancelled, selected == original { hasOriginal = available }
    }
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: {
      frame = $0
      if visible { frameChanged($0) }
    }
    .onScrollVisibilityChange(threshold: 0.01) {
      visible = $0
      visibility($0)
      frameChanged($0 ? frame : nil)
    }
    .onDisappear {
      visibility(false)
      frameChanged(nil)
    }
  }
}

/// Decodes protected photos away from layout and cancels a departed print's request.
struct RecordMealImage: View {
  let print: RecordMealPrint
  let pixels: Int
  var fit = false
  var onPhotoSize: ((CGSize?) -> Void)?
  var onBitmap: ((CGImage?) -> Void)?
  var seed: CGImage?
  var fillsFrame = false
  var largePlaceholder = false
  private var displayed: CGImage? { original ?? print.image ?? loaded ?? seed }
  @State private var original: CGImage?
  @State private var loaded: CGImage?
  @State private var checkedPhoto: PhotoRevision?
  @State private var memoryWarnings = 0

  private struct LoadRequest: Equatable {
    let photo: RecordMealPrint.PhotoVersion
    let warnings: Int
  }

  private struct PhotoRevision: Equatable {
    let id: UUID?
    let revision: RecordPhotoRevision
  }

  private var photoRevision: PhotoRevision {
    .init(id: print.photoID, revision: print.revision)
  }

  var body: some View {
    GeometryReader { geometry in
      if let image = displayed {
        Image(decorative: image, scale: 1)
          .resizable().aspectRatio(contentMode: fit && !fillsFrame ? .fit : .fill)
          .frame(width: geometry.size.width, height: geometry.size.height)
          .clipped()
      } else if let state = print.photoWait,
        checkedPhoto == photoRevision || (print.url == nil && print.thumbnail == nil)
      {
        RecordPhotoPlaceholder(state: state, name: print.name, large: largePlaceholder)
      } else if print.photoAbsent {
        Text(verbatim: print.name.isEmpty ? String(localized: .dishUnnamed) : print.name)
          .textStyle(Tokens.Typography.name)
          .foregroundStyle(.inkSecondary)
          .multilineTextAlignment(.center)
          .padding(Tokens.Space.space2)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(.surface)
      } else if print.photoID != nil {
        DaysWaitingPhoto()
      } else {
        Rectangle().fill(Color.surface)
      }
    }
    .onChange(
      of: displayed.map {
        CGSize(width: $0.width, height: $0.height)
      }, initial: true
    ) { _, size in onPhotoSize?(size) }
    .onChange(of: displayed.map(ObjectIdentifier.init), initial: true) { _, _ in
      onBitmap?(displayed)
    }
    .onReceive(
      NotificationCenter.default.publisher(
        for: UIApplication.didReceiveMemoryWarningNotification
      )
    ) { _ in
      if print.thumbnail != nil { memoryWarnings += 1 }
    }
    .task(id: LoadRequest(photo: print.photoVersion, warnings: memoryWarnings)) {
      let revision = photoRevision
      if checkedPhoto?.id != revision.id {
        original = nil
        loaded = nil
      }
      let changes = await print.previewEvents?()
      await load()
      guard !Task.isCancelled else { return }
      checkedPhoto = revision
      if let changes, let photo = print.photoID, needsPhoto {
        for await changed in changes where changed == photo {
          await load()
          if !needsPhoto { return }
        }
      }
    }
  }

  private var needsPhoto: Bool {
    fit ? original == nil : displayed == nil
  }

  /// Refreshes the current thumbnail and reads the original only needed by the viewer.
  private func load() async {
    if let thumbnail = await print.thumbnail?(), !Task.isCancelled {
      loaded = thumbnail
    }
    guard fit, original == nil, !Task.isCancelled, let url = await print.url?() else { return }
    let image = await RecordImages.thumbnail(url, maxPixels: pixels)
    if let image, await print.stillInGroup?() != false, !Task.isCancelled {
      original = image
    }
  }
}

/// Places meal navigation in the Duo side band at the spec mock’s page and button insets.
enum RecordMealBandLayout {
  // In the mock the page clears the round corner, and the 44pt button starts 148pt down.
  static let pageTop: CGFloat = 24
  static let buttonCenter = Tokens.FloatingControl.railTop + closeSize / 2
  static let closeSize = Tokens.Touch.touchLeast
  static let railWidth: CGFloat = 84
  /// The OS stands its tab bar and the clock on this line, a little inside the middle of the band.
  static let railCenter = Tokens.FloatingControl.railCenter

  /// The upper control clears the status indicators, including the margins reserved by UIKit.
  static func controlTop(in size: CGSize, occlusions: [CGRect]) -> CGFloat {
    let baseline = buttonCenter - closeSize / 2
    let upperBand = CGRect(x: size.width - railWidth, y: 0, width: railWidth, height: baseline)
    let occupiedBottom = occlusions.filter { upperBand.intersects($0) }.map(\.maxY).max() ?? 0
    return max(baseline, occupiedBottom + Tokens.FloatingControl.occlusionGap)
  }

  /// Centers a legacy rail control within the existing navigation layout.
  static func closePosition(in size: CGSize, occlusions: [CGRect] = []) -> CGPoint {
    CGPoint(
      x: size.width - railCenter, y: controlTop(in: size, occlusions: occlusions) + closeSize / 2
    )
  }
}
