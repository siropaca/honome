import HONOMECamera
import HONOMEDesign
import HONOMEShell
import HONOMEStore
import SwiftUI

/// The common content for the live meal sheet and the spec's fixed patterns.
struct RecordMealPrint: Identifiable {
  let id: UUID
  let time: String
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
      .alert(
        item: Binding(
          get: { scenePhase == .active ? feelings.notice(for: .sheet) : nil },
          set: { if $0 == nil, scenePhase == .active { feelings.dismissFailure(on: .sheet) } })
      ) { $0.alert }
  }

  private var mealSurface: some View {
    let decoration: ((CGRect, CGRect, CGFloat, CGRect) -> AnyView)? = dishActions.map { actions in
      { page, global, bottom, visible in
        AnyView(
          feelingOverlay(actions, page: page, global: global, bottom: bottom, visible: visible))
      }
    }
    return RecordMealSurface(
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
          Button {
            cancelAutoOpening()
            if travel.acceptsAction { arrange() }
          } label: {
            RecordArrangeLabel()
              .textStyle(Tokens.Typography.subhead)
              .fontWeight(.medium)
              .foregroundStyle(.gold)
          }
          .buttonStyle(.plain)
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

  private func cancelAutoOpening() {
    if autoOpeningPending { autoOpening.consume() }
  }

  private func openFeeling(_ id: UUID, actions: DishSheetActions) {
    guard let print = prints.first(where: { $0.id == id }) else { return }
    feelings.open(item: id, name: print.name, actions: actions, surface: feelingSurface)
  }

  private var ownedFeeling: DishFeelingPanelModel.Session? {
    guard let session = feelings.active, session.surface == feelingSurface else { return nil }
    return session
  }
  private var openPanel: ObjectIdentifier? { ownedFeeling.map(ObjectIdentifier.init) }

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
              Image(systemName: "chevron.right").font(.system(size: 11))
                .foregroundStyle(.inkSecondary)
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
        Button(.placeChange) {
          cancelAutoOpening()
          if travel.acceptsAction { changePlace() }
        }
        .buttonStyle(.plain)
        .textStyle(Tokens.Typography.subhead).fontWeight(.medium)
        .foregroundStyle(.gold)
        .frame(minHeight: 44)
        .accessibilityIdentifier("record.meal.place")
      }
      if unsentCount > 0 {
        let note =
          JapaneseCounter.join(unsentCount, counter: String(localized: .mealDishes))
          + String(localized: .mealUnsentNote)
        Caution(title: String(localized: .mealUnsentTitle), note: note)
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
    Button {
      cancelAutoOpening()
      guard travel.acceptsAction else { return }
      travel.dismiss(reduced: reduced, close: add)
    } label: {
      let token = Tokens.Typography.body
      let iconSize = (token.size * token.scale(at: textSize) * Tokens.Layout.iconLabelRatio)
        .rounded()
      HStack(spacing: space(Tokens.Layout.iconLabelGap)) {
        Image(.mealCameraGlyph).resizable()
          .frame(width: iconSize, height: iconSize)
        Text(.mealAdd).textStyle(token).fontWeight(.semibold)
      }
      .foregroundStyle(.paper)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: 52)
      .background(.ink, in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("record.meal.add")
    .opacity(ownedFeeling == nil ? 1 : 0)
    .animation(FeelingPanel.fade, value: openPanel)
    .allowsHitTesting(ownedFeeling == nil)
  }

  /// Puts the name, menu and feeling under a same-sized print.
  private func hidesNameBesidePanel(_ id: UUID) -> Bool {
    guard let session = ownedFeeling, let bookPanel, bookPanel.session == openPanel,
      session.item != id, let frame = nameFrames[id]
    else { return false }
    return frame.intersects(bookPanel.frame) && !bookPanel.frame.contains(frame)
  }

  private func nameLine(_ print: RecordMealPrint) -> some View {
    DishNameLine(name: print.name)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        nameFrames[print.id] = $0
      }
      .opacity(hidesNameBesidePanel(print.id) ? 0 : 1)
  }

  private func cell(_ print: RecordMealPrint, size: CGFloat) -> some View {
    let removalMenuOnLeft =
      allowsItemRemoval == true && menuItem == print.id
      && prints.firstIndex(where: { $0.id == print.id })?.isMultiple(of: 2) == true
    return VStack(alignment: .leading, spacing: 0) {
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
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        } else {
          Spacer(minLength: 0)
        }
        if print.unsent, dishActions != nil {
          Text(.mealUnsent)
            .textStyle(Tokens.Typography.caption2)
            .foregroundStyle(.inkSecondary)
            .frame(minHeight: 44)
            .accessibilityIdentifier("record.dish.unsent")
        }
        if canRemoveItem || (dishActions != nil && canEditDishes) {
          Menu {
            if canEditDishes, let dishActions {
              Button {
                cancelAutoOpening()
                if travel.shown, !travel.isClosing { feelings.edit(print.id, actions: dishActions) }
              } label: {
                Label(.dishEdit, systemImage: "pencil")
              }
              .menuSymbolMatchesWords()
              .accessibilityIdentifier("record.dish.edit")
            }
            if canEditDishes {
              RecordDishArrangeRows(
                withOthers: prints.count > 1 ? dishMenuAction(arrangeDish, item: print.id) : nil,
                apart: print.hasMultiplePhotos ? dishMenuAction(separateDish, item: print.id) : nil)
            }
            if canRemoveItem {
              Button(role: .destructive) {
                cancelAutoOpening()
                // A native menu selection can end with a drag from its source button.
                if travel.shown, !travel.isClosing { remove(print.id) }
              } label: {
                Label(.mealRemove, systemImage: "nosign")
              }
              .menuSymbolMatchesWords(destructive: true)
              .accessibilityIdentifier("record.meal.remove")
            }
          } label: {
            RecordMealDots()
              .frame(width: 36, height: 44, alignment: .trailing)
              .contentShape(.rect.inset(by: -6))
          }
          .buttonStyle(.plain)
          .simultaneousGesture(
            TapGesture().onEnded { cancelAutoOpening() }, isEnabled: autoOpeningPending
          )
          .menuOrder(.fixed)
          .accessibilityIdentifier("record.meal.more")
        }
      }
      .overlay(alignment: removalMenuOnLeft ? .topLeading : .topTrailing) {
        if menuItem == print.id, let dishActions {
          if allowsItemRemoval == true {
            RecordRemovalMenu(edit: { feelings.edit(print.id, actions: dishActions) }) {
              remove(print.id)
            }
            .frame(width: 224)
            .offset(y: -112)
          } else {
            patternDishMenu(print) { feelings.edit($0, actions: dishActions) }
              .offset(y: 32)
          }
        }
      }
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
    .overlay(alignment: .bottomTrailing) {
      if menuItem == print.id, dishActions == nil {
        Label(.mealRemove, systemImage: "nosign")
          .textStyle(Tokens.Typography.body).foregroundStyle(.shu)
          .frame(width: 218, height: 66)
          .background(.regularMaterial, in: .rect(cornerRadius: 24))
          .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.ink.opacity(0.08)))
          .offset(y: -36)
          .zIndex(2)
      }
    }
    .zIndex(menuItem == print.id ? 1 : 0)
  }

  private func dishMenuAction(_ action: ((UUID) -> Void)?, item: UUID) -> (() -> Void)? {
    action.map { action in
      {
        cancelAutoOpening()
        if travel.shown, !travel.isClosing { action(item) }
      }
    }
  }

  /// The fixture shows the menu already open, at the trailing edge of its dots.
  private func patternDishMenu(_ print: RecordMealPrint, edit: @escaping (UUID) -> Void)
    -> some View
  {
    VStack(spacing: 0) {
      Button {
        cancelAutoOpening()
        edit(print.id)
      } label: {
        patternMenuRow(.dishEdit, icon: "pencil", color: .ink)
      }
      if current {
        Button(role: .destructive) {
          cancelAutoOpening()
          remove(print.id)
        } label: {
          patternMenuRow(.mealRemove, icon: "nosign", color: .shu)
        }
      }
    }
    .buttonStyle(.plain)
    .padding(.vertical, space(Tokens.Space.space2))
    .frame(width: 224)
    .background(.regularMaterial, in: .rect(cornerRadius: 26))
    .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.6)) }
  }

  private func patternMenuRow(
    _ label: LocalizedStringResource, icon: String, color: Color
  ) -> some View {
    HStack(spacing: space(Tokens.Space.space3)) {
      Image(systemName: icon).frame(width: 20)
      Text(label).textStyle(Tokens.Typography.body)
    }
    .foregroundStyle(color)
    .padding(.horizontal, space(Tokens.Space.space5))
    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
    .contentShape(.rect)
  }

  /// Applies the shared Dynamic Type spacing tier.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

struct RecordMealDots: View {
  var body: some View {
    HStack(spacing: 5 - 8.0 / 3) {
      ForEach(0..<3) { _ in Circle().frame(width: 8.0 / 3, height: 8.0 / 3) }
    }
    .frame(width: 20, height: 20)
    .foregroundStyle(.inkSecondary)
  }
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
            Image(.mealZoomGlyph).resizable()
              .frame(width: 16, height: 16)
              .foregroundStyle(.ink)
              .frame(width: 28, height: 28)
              .background(.paper.opacity(0.88), in: Circle())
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
  static let buttonCenter: CGFloat = 170
  static let closeSize: CGFloat = 44
  static let railWidth: CGFloat = 84
  /// The OS stands its tab bar and the clock on this line, a little inside the middle of the band.
  static let railCenter: CGFloat = 48

  /// The upper control clears the status indicators, including the margins reserved by UIKit.
  static func controlTop(in size: CGSize, occlusions: [CGRect]) -> CGFloat {
    let baseline = buttonCenter - closeSize / 2
    let upperBand = CGRect(x: size.width - railWidth, y: 0, width: railWidth, height: baseline)
    let occupiedBottom = occlusions.filter { upperBand.intersects($0) }.map(\.maxY).max() ?? 0
    return max(baseline, occupiedBottom + 2)
  }

  static func closePosition(in size: CGSize, occlusions: [CGRect] = []) -> CGPoint {
    CGPoint(
      x: size.width - railCenter, y: controlTop(in: size, occlusions: occlusions) + closeSize / 2
    )
  }
}

/// Uses the reserved-region posture just as the camera does, including the Duo's right page.
struct RecordMealSurface<Content: View>: View {
  var fraction: CGFloat?
  var controlID = "record.meal"
  let close: () -> Void
  var footer: AnyView?
  let travel: SheetTravel
  var decoration: ((CGRect, CGRect, CGFloat, CGRect) -> AnyView)?
  var onInteraction: (() -> Void)?
  var dimsBook = false
  var contentBleeds = false
  var canDismiss = true
  @ViewBuilder let content: (CGFloat, CameraLayout.Posture, CGFloat) -> Content
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var regions = CameraRegions()
  @State private var contentHeight: CGFloat = 0
  @State private var footerHeight: CGFloat = 0
  @State private var atTop = true
  @State private var moreBelow = false
  @State private var visibleScrollFrame = CGRect.zero
  @Environment(\.accessibilityReduceMotion) private var reduced

  private func dismiss() {
    guard canDismiss else { return }
    onInteraction?()
    travel.dismiss(reduced: reduced, close: close)
  }

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let rail: CGFloat = book || posture == .outer ? RecordMealBandLayout.railWidth : 0
        let x = book ? size.width / 2 + 20 : 0
        let width = max(0, size.width - rail - x)
        let contentWidth = max(0, min(480, width - 2 * Tokens.Layout.screenMargin))
        let top = max(safe.safeAreaInsets.top, rail > 0 ? RecordMealBandLayout.pageTop : 0)
        let bottom = max(12, safe.safeAreaInsets.bottom)
        let tallest = max(0, size.height - top - 10)
        let limit = fraction.map { min(tallest, size.height * $0) } ?? tallest
        ZStack(alignment: .bottomLeading) {
          if !book || dimsBook {
            Button(action: dismiss) {
              SheetDimmer(travel: travel, opacity: 0.28)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(controlID).backdrop")
          }
          panel(
            posture: posture, width: width, contentWidth: contentWidth, limit: limit,
            screenHeight: size.height,
            top: top, bottom: bottom
          )
          .padding(.leading, x)
          .modifier(
            SheetTravelEffect(
              travel: travel, distance: size.height, horizontal: book, canPull: atTop && canDismiss,
              close: close)
          )
          .onChange(of: travel.pulling) { _, distance in
            if distance > 0 { onInteraction?() }
          }
          if book {
            Button(action: dismiss) {
              Image(.cameraCloseGlyph)
                .renderingMode(.template).resizable().frame(width: 20, height: 20)
                .frame(
                  width: RecordMealBandLayout.closeSize, height: RecordMealBandLayout.closeSize
                )
                .foregroundStyle(.ink)
                .recordGlass()
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(controlID).close")
            .position(RecordMealBandLayout.closePosition(in: size))
          }
          if let decoration {
            decoration(
              CGRect(x: x, y: top, width: width, height: max(0, size.height - top)),
              full.frame(in: .global), bottom, visibleScrollFrame)
          }
        }
        .frame(width: size.width, height: size.height, alignment: .bottomLeading)
        .background { CameraRegionReader { regions = $0 } }
      }
      .ignoresSafeArea(.container)
    }
  }

  /// Measures the content's ideal height and scrolls only when the sheet reaches its cap.
  private func panel(
    posture: CameraLayout.Posture, width: CGFloat, contentWidth: CGFloat, limit: CGFloat,
    screenHeight: CGFloat, top: CGFloat, bottom: CGFloat
  ) -> some View {
    let book = posture == .innerSideways
    let under = scaled(Tokens.Space.space4) + (footer == nil ? bottom : 0)
    let head = book ? top + scaled(Tokens.Space.space4) : 28
    let height =
      book
      ? screenHeight : fraction != nil ? limit : min(limit, head + contentHeight + footerHeight)
    return VStack(spacing: 0) {
      if book {
        Color.clear.frame(height: head)
      } else {
        Capsule().fill(.inkPlaceholder.opacity(0.6))
          .frame(width: 36, height: 5)
          .frame(maxWidth: .infinity)
          .padding(.top, scaled(Tokens.Space.space2))
          .frame(height: head, alignment: .top)
          .contentShape(.rect)
      }
      ScrollView {
        content(contentWidth, posture, (width - contentWidth) / 2).padding(.bottom, under)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            contentHeight = $0
          }
      }
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.contentInsets.top <= 1
      } action: { _, value in
        atTop = value
      }
      .onScrollPhaseChange { _, phase in
        if phase == .tracking || phase == .interacting { onInteraction?() }
      }
      .scrollIndicators(.hidden)
      .scrollClipDisabled(contentBleeds)
      .scrollBounceBehavior(.basedOnSize)
      .frame(width: contentWidth, height: max(1, height - head - footerHeight))
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        visibleScrollFrame = $0
      }
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentSize.height - $0.visibleRect.maxY > 6
      } action: { _, value in
        moreBelow = value
      }
      .overlay(alignment: .bottom) {
        if decoration != nil, footer != nil, moreBelow {
          LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom)
            .frame(height: 28)
            .allowsHitTesting(false)
        }
      }
      if let footer {
        footer.frame(width: contentWidth)
          .padding(.top, scaled(Tokens.Space.space2))
          .padding(.bottom, bottom + scaled(Tokens.Space.space1))
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            footerHeight = $0
          }
      }
    }
    .frame(width: width)
    .background { PaperBackground() }
    .clipShape(.rect(topLeadingRadius: book ? 0 : 34, topTrailingRadius: book ? 0 : 34))
  }

  /// Uses the shared spacing tiers for the sheet's vertical rhythm.
  private func scaled(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
