import HONOMEDesign
import SwiftUI

enum DaysField {
  case name, memo
}

struct DaysReviewActions {
  var photo:
    (
      DaysMeal, DaysDish, CGRect, @escaping () -> CGRect?, @escaping (String) -> Void
    ) -> Void = { _, _, _, _, _ in }
  var edit: (DaysMeal, DaysDish, DaysField?) -> Void = { _, _, _ in }
  var memo: (DaysMeal, String) -> Void = { _, _ in }
  var feeling: (DishFeelingSurface, DaysMeal, DaysDish, CGRect) -> Void = { _, _, _, _ in }
  var viewport: ([UUID]) -> Void = { _ in }
  var feelingItem: (DishFeelingSurface) -> String? = { _ in nil }
  var feelingSession: ObjectIdentifier?
  var feelingAnchor: (DishFeelingSurface, CGRect?) -> Void = { _, _ in }
  var closeFeeling: (DishFeelingSurface) -> Void = { _ in }
  var retainFeelings: (DishFeelingSurface, Set<String>) -> Void = { _, _ in }
  var mealMenu: ((DaysMeal) -> RecordMealMenuActions)?
  var arrangeDish: ((DaysMeal, DaysDish) -> Void)?
  var separateDish: ((DaysMeal, DaysDish) -> Void)?
  var fixtureNativeDishMenu: String?
  var fixtureMenu: String?
  var fixtureFeeling: String?
  var removeDish: ((DaysMeal, DaysDish) -> Void)?
  var showMealMenu: ((DaysMeal, RecordMealMenuAnchor) -> Void)?
  var showRailMealMenu: ((DaysMeal, RecordMealMenuAnchor) -> Void)?
  var mealMenuAnchor: ((RecordMealMenuAnchor) -> Void)?
}

/// A photo of the page. It answers to a tap alone. As a control it would also answer to a finger
/// that moves and lifts inside it, and the swipe back would open the photo instead.
private final class DaysReviewPhoto: UIView, UIGestureRecognizerDelegate {
  var opened: () -> Void = {}
  var isEnabled = false {
    didSet { accessibilityTraits = isEnabled ? .button : [.button, .notEnabled] }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isAccessibilityElement = true
    clipsToBounds = true
    backgroundColor = UIColor(PhotoPlaceholder.ground)
    let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    tap.delegate = self
    addGestureRecognizer(tap)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  /// Opens the photo only for a settled tap on an enabled frame.
  @objc private func tapped() {
    if isEnabled { opened() }
  }

  /// A touch that stops the page is not a tap on the photo under it.
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
  ) -> Bool {
    (superview as? UIScrollView)?.isDecelerating != true
  }
}

final class DaysReviewController: UIViewController, UIScrollViewDelegate {
  private final class Row {
    var dish: DaysDish
    var shown: String?
    var selected: DaysPhoto { dish.photos.first { $0.id == shown } ?? dish.selectedPhoto }
    var thumbnails: UIHostingController<AnyView>?
    var thumbKeys: [String: UUID] = [:]
    let photo = DaysReviewPhoto()
    let picture = UIImageView()
    let watermark = UIImageView(image: PhotoPlaceholder.watermarkImage)
    var zoom: UIHostingController<ZoomMark>?
    let words = UIHostingController(rootView: AnyView(EmptyView()))
    var status: UIHostingController<AnyView>?
    /// How light the photo is from its top to its bottom, for the clock over it.
    var light: [Double]?
    var requested: DaysPhoto?
    var fullSize = false
    var standard: DaysLoadedPhoto?
    var loading: Task<Void, Never>?
    var line: CGRect?
    var id: String { dish.id }
    var ratio: CGFloat {
      let ratio = selected.aspectRatio
      return ratio > 0 && ratio.isFinite ? ratio : 0.75
    }

    init(_ dish: DaysDish) { self.dish = dish }
  }

  private let paper = UIHostingController(rootView: PaperBackground())
  private let head = UIHostingController(rootView: AnyView(EmptyView()))
  private let pinned = UIHostingController(rootView: AnyView(EmptyView()))
  private let mealMenuButton = UIHostingController(rootView: AnyView(EmptyView()))
  private let barTouches = DaysBarTouches()
  private var previousMenuFrame: CGRect?
  private var nativeMenuHasArrange: Bool?
  private var nativeMenuAddOrigin: RecordWayRows.Origin?
  private var savedRecord: (DaysNavigationCommand, (UUID) -> Void)?
  let scroll = UIScrollView()
  private let waitingCaption = UILabel()
  private let bottomEdge = DaysBottomScrollEdge()
  private var rows: [Row] = []
  private var laidOutWidth: CGFloat = 0
  private var laidOutHeight: CGFloat = 0
  private var headEnd: CGFloat = 0
  /// Where the place's name ends in the page.
  private var titleEnd: CGFloat = 0
  private let capsule = DaysReviewCapsuleState()
  private var clock: CGFloat = 0
  private var lastTop: CGFloat = -1
  private var lastBottom: CGFloat = -1
  private var style: UIStatusBarStyle = .default
  /// The clock follows the paper of the page above, not the photo behind it.
  var hasPageAbove = false {
    didSet {
      guard hasPageAbove != oldValue else { return }
      setNeedsStatusBarAppearanceUpdate()
      navigationController?.setNeedsStatusBarAppearanceUpdate()
    }
  }
  private var firstLayout = true
  private var openedFixtureFeeling = false
  #if INTERNAL
    /// Where the opened photo was laid out first, for the test that it does not move afterwards.
    private var openedPhotoTop: CGFloat?
  #endif
  /// The back button's box. It is 44pt at every text size. In 日々 it starts level with the settings button of the list. The OS places it higher in the other tabs.
  private static let backButton = Tokens.Touch.touchLeast
  static let backButtonTop = Tokens.FloatingControl.topInset
  private static let backButtonInset = Tokens.FloatingControl.navBarInset
  /// Where the page is free of the back button.
  static let besideBackButton = backButtonInset + backButton + Tokens.Space.space3
  /// How softly the words end under the clock.
  private static let clockFade: CGFloat = 12
  /// The `clockDepth` of the place where the page will settle. A page that opens out of a photo is
  /// laid out before it gets there, and must not be laid out differently afterwards.
  var openingTop: CGFloat?
  private var needsReflow = true
  private var pendingAnchor: Anchor?
  private var textSize: DynamicTypeSize = .large
  private var day: DaysDate
  private var meal: DaysMeal
  private let image: DaysImage
  private let load: DaysPhotoLoader?
  private let feelingSurface = DishFeelingSurface(entry: .review, id: UUID())
  private var lastVisiblePhotos: [UUID] = []
  private let startDish: String?
  private let startsPinned: Bool
  var actions = DaysReviewActions() {
    didSet {
      if isViewLoaded,
        (oldValue.showMealMenu == nil) != (actions.showMealMenu == nil)
          || nativeMenuChanged
      {
        installMealMenu()
        updateHeading()
        needsReflow = true
      }
      if oldValue.fixtureMenu != actions.fixtureMenu, isViewLoaded {
        rows.forEach(installWords)
      }
      if oldValue.feelingSession != actions.feelingSession, isViewLoaded {
        // The panel over the page fades in SwiftUI, for the same time.
        UIView.animate(
          withDuration: SurfaceMotion.fadeSeconds, delay: 0,
          options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
        ) { self.refreshFeelingDisplay() }
      }
    }
  }
  var isTabReview = false
  var onDetach: (() -> Void)?
  var accessoryTop: CGFloat? {
    didSet { if oldValue != accessoryTop { viewIfLoaded?.setNeedsLayout() } }
  }
  var outerRail = false {
    didSet {
      if oldValue != outerRail { resizeForPosture() }
    }
  }
  var book = false {
    didSet {
      if oldValue != book { resizeForPosture() }
    }
  }

  private func resizeForPosture() {
    needsReflow = true
    if isViewLoaded {
      updateHeading()
      view.setNeedsLayout()
    }
  }

  init(
    day: DaysDate, meal: DaysMeal, startDish: String?, startsPinned: Bool,
    image: @escaping DaysImage, load: DaysPhotoLoader? = nil
  ) {
    self.day = day
    self.meal = meal
    self.startDish = startDish
    self.startsPinned = startsPinned
    self.image = image
    self.load = load
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var preferredStatusBarStyle: UIStatusBarStyle { hasPageAbove ? .default : style }

  override func didMove(toParent parent: UIViewController?) {
    super.didMove(toParent: parent)
    if parent == nil {
      let detached = onDetach
      onDetach = nil
      detached?()
    }
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    NotificationCenter.default.addObserver(
      self, selector: #selector(reloadVisiblePhotos),
      name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    view.clipsToBounds = true
    view.accessibilityIdentifier = "days.review"
    scroll.accessibilityIdentifier = "days.review.scroll"
    scroll.showsVerticalScrollIndicator = false
    scroll.contentInsetAdjustmentBehavior = .never
    scroll.bottomEdgeEffect.style = .soft
    // The photos go up to the edge of the screen as they are.
    scroll.topEdgeEffect.isHidden = true
    setContentScrollView(scroll, for: .bottom)
    scroll.delegate = self
    install(paper, in: view)
    view.addSubview(scroll)
    waitingCaption.text = String(localized: .daysPhotoLoading)
    waitingCaption.textColor = UIColor(Color.ink)
    waitingCaption.textAlignment = .center
    waitingCaption.accessibilityIdentifier = "days.review.photoLoading"
    scroll.addSubview(waitingCaption)
    install(head, in: scroll)
    install(pinned, in: view)
    install(mealMenuButton, in: view)
    installMealMenu()
    updateHeading()
    rebuild()
    registerForTraitChanges([
      UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self,
    ]) {
      (self: Self, _: UITraitCollection) in
      self.needsReflow = true
      self.view.setNeedsLayout()
    }
  }

  func update(day: DaysDate, meal: DaysMeal) {
    let headingChanged =
      self.day.title != day.title || self.meal.place != meal.place
      || self.meal.placeKind != meal.placeKind || self.meal.time != meal.time
      || self.meal.memo != meal.memo || self.meal.area != meal.area
      || self.meal.memoPending != meal.memoPending
      || self.meal.memoExcerpt != meal.memoExcerpt
    let dishesChanged = self.meal.dishes != meal.dishes
    let dishMenuChanged = (self.meal.dishes.count > 1) != (meal.dishes.count > 1)
    self.day = day
    self.meal = meal
    guard isViewLoaded, headingChanged || dishesChanged else { return }
    pendingAnchor = anchor()
    if headingChanged { updateHeading() }
    if (headingChanged && actions.mealMenu != nil)
      || nativeMenuChanged
    {
      installMealMenu()
    }
    if dishesChanged {
      rebuild()
      if dishMenuChanged { rows.forEach(installWords) }
    } else {
      needsReflow = true
      view.setNeedsLayout()
    }
  }

  var reviewBookmark: DaysReviewBookmark {
    .init(mealID: meal.id, dishID: anchor()?.id)
  }

  var reviewPositionChanged: ((DaysReviewBookmark) -> Void)?

  /// Uses the frames of the installed review, including when its meal ID did not change.
  func placeSavedRecord(_ command: DaysNavigationCommand) -> Bool {
    guard isViewLoaded, view.window != nil, view.bounds.width > 1 else { return false }
    view.layoutIfNeeded()
    return scrollToSavedRecord(command)
  }

  /// Keeps a save destination until the existing controller has laid out the new row.
  func requestSavedRecord(_ command: DaysNavigationCommand?, placed: @escaping (UUID) -> Void) {
    guard savedRecord?.0.id != command?.id else { return }
    savedRecord = command.map { ($0, placed) }
    viewIfLoaded?.setNeedsLayout()
  }

  private func scrollToSavedRecord(_ command: DaysNavigationCommand) -> Bool {
    let y: CGFloat
    if let dishID = command.dishID {
      guard let row = rows.first(where: { $0.id == dishID }), row.photo.frame.height > 0
      else { return false }
      if command.kind == .addedDish {
        // Show the whole added dish above the accessory, with the preceding dish still in view.
        let bottom = view.accessoryBoundary(accessoryTop)
        y = min(dishStartOffset(row), max(0, row.words.view.frame.maxY - bottom))
      } else {
        y = min(dishStartOffset(row), endOffset)
      }
    } else {
      y = 0
    }
    scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
    return true
  }

  private func install<Content: View>(_ host: UIHostingController<Content>, in parent: UIView) {
    host.view.backgroundColor = .clear
    host.safeAreaRegions = []
    addChild(host)
    parent.addSubview(host.view)
    host.didMove(toParent: self)
  }

  /// Keeps loaded rows by identity and detaches the views of removed rows.
  private func rebuild() {
    var previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    rows = meal.dishes.map { dish in
      guard let row = previous.removeValue(forKey: dish.id) else { return makeRow(dish) }
      if row.dish != dish {
        let previousPhoto = row.selected
        let changedNameWithoutPhoto = dish.photo.state == .none && row.dish.name != dish.name
        let changedPlaceholder =
          row.picture.image == nil
          && (row.dish.photo.state != dish.photo.state
            || (row.status != nil && row.dish.name != dish.name))
        row.dish = dish
        if !dish.photos.contains(where: { $0.id == row.shown }) { row.shown = nil }
        installWords(on: row)
        if row.thumbnails != nil { showThumbnails(on: row) }
        if previousPhoto.id != row.selected.id {
          releasePicture(row)
        } else if changedNameWithoutPhoto || changedPlaceholder {
          updatePhoto(row, result: nil)
        }
      }
      return row
    }
    for row in previous.values {
      row.loading?.cancel()
      removeStatus(from: row)
      row.words.willMove(toParent: nil)
      row.words.view.removeFromSuperview()
      row.words.removeFromParent()
      removeThumbnails(from: row)
      removeZoom(from: row)
      row.photo.removeFromSuperview()
    }
    actions.retainFeelings(feelingSurface, Set(rows.map(\.id)))
    refreshFeelingDisplay()
    scroll.bringSubviewToFront(waitingCaption)
    needsReflow = true
    view.setNeedsLayout()
  }

  private func memoLine(_ text: Text, muted: Bool = false) -> some View {
    text.foregroundStyle(muted ? Color.inkSecondary : .ink)
      .textStyle(Tokens.Typography.subhead)
      .multilineTextAlignment(.leading)
      .lineLimit(nil)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// The back button floats over the page, except where the iPhone Duo has it in the band.
  private var besideButton: Bool { !book && !outerRail }
  private var showsInlineMenu: Bool {
    besideButton && (actions.mealMenu != nil || actions.showMealMenu != nil)
  }

  /// Updates the review heading and the capsule that takes its place on scroll.
  private func updateHeading() {
    head.rootView = AnyView(
      VStack(alignment: .leading, spacing: 0) {
        headingLines
        if let area = meal.area {
          Text(verbatim: area).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
        }
        Group {
          if meal.memoPending == true {
            memoLine(
              meal.memoExcerpt.map { Text(verbatim: $0) } ?? Text(.daysMemoAdd),
              muted: meal.memoExcerpt == nil)
          } else if let memo = meal.memo, !memo.isEmpty {
            memoLine(Text(verbatim: memo))
              .accessibilityIdentifier("days.review.mealMemo")
          } else {
            Button { [weak self] in
              guard let self else { return }
              actions.memo(meal, RecordWords.when(day: day.title, clock: meal.time, style: .review))
            } label: {
              memoLine(Text(.daysMemoAdd), muted: true)
            }
            .buttonStyle(PressStyle.words)
            .accessibilityIdentifier("days.review.mealMemo")
          }
        }
        .padding(.vertical, Tokens.Space.space2)
        .frame(minHeight: Tokens.Touch.touchLeast, alignment: .leading)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      // This spacing belongs to the photo boundary, after any meal note.
      .padding(.bottom, Tokens.Space.space1)
      .frame(maxWidth: .infinity, alignment: .leading))
    pinned.rootView = AnyView(
      DaysReviewCapsule(state: capsule, label: capsuleLabel) { [weak self] in self?.toTop() })
  }

  /// When and where, at the top of the page. The capsule takes over once this has gone under it.
  private var headingLines: some View {
    MealHeading(
      when: RecordWords.when(day: day.title, clock: meal.time, style: .review),
      place: meal.place, muted: meal.placeKind.isMuted, titleStyle: Tokens.DaysText.mealTitle,
      dateID: "days.review.date", placeID: "days.review.title")
  }

  private var capsuleLabel: AnyView {
    AnyView(
      VStack(spacing: 0) {
        // The glass turns dark over a dark photo. Only the OS's own two colors turn with it.
        Text(verbatim: meal.place).textStyle(Tokens.Typography.name, face: .minchoBold)
          .foregroundStyle(meal.placeKind.isMuted ? .secondary : .primary)
          .lineLimit(1)
        Text(verbatim: RecordWords.when(day: day.title, clock: meal.time, style: .compact))
          .foregroundStyle(.primary.opacity(Tokens.Opacity.quietOnGlass))
          .textStyle(Tokens.Typography.caption)
          .lineLimit(1)
      }
      .padding(.horizontal, Tokens.Space.space5))
  }

  /// Builds a photo and its controls while deferring the zoom mark until it is visible.
  private func makeRow(_ dish: DaysDish) -> Row {
    let row = Row(dish)
    let photo = row.photo
    row.picture.contentMode = .scaleAspectFill
    row.watermark.contentMode = .scaleAspectFit
    row.watermark.tintColor = UIColor(PhotoPlaceholder.watermarkTint)
    photo.addSubview(row.picture)
    photo.addSubview(row.watermark)
    photo.opened = { [weak self, weak row] in
      guard let row else { return }
      self?.openPhoto(row.id)
    }
    scroll.addSubview(photo)
    install(row.words, in: scroll)
    installWords(on: row)
    let fixture =
      load == nil && row.selected.state == .ready ? image(row.selected, false)?.cgImage : nil
    updatePhoto(row, result: fixture.map { DaysLoadedPhoto(image: $0) })
    return row
  }

  /// Connects the controls under the photo to the current dish and review.
  private func installWords(on row: Row) {
    let dish = row.dish
    row.words.rootView = AnyView(
      DaysReviewWords(
        dish: dish, fixedMenu: actions.fixtureMenu == dish.id,
        menuID: actions.fixtureNativeDishMenu == dish.id
          ? "days.review.patternDishMore" : "days.review.more",
        edit: { [weak self] field in
          guard let self else { return }
          actions.edit(meal, dish, field)
        },
        feeling: { [weak self] frame in
          guard let self else { return }
          actions.feeling(feelingSurface, meal, dish, frame)
        },
        arrange: meal.dishes.count > 1
          ? actions.arrangeDish.map { action in
            { [weak self] in if let self { action(meal, dish) } }
          } : nil,
        apart: dish.isGrouped
          ? actions.separateDish.map { action in
            { [weak self] in if let self { action(meal, dish) } }
          } : nil,
        remove: actions.removeDish.map { remove in
          { [weak self] in
            guard let self else { return }
            remove(meal, dish)
          }
        },
        lineChanged: { [weak self, weak row] frame in
          guard let self, let row else { return }
          row.line = row.words.view.convert(frame, from: nil)
          sendFeelingAnchor()
        }))
  }

  private func removeStatus(from row: Row) {
    guard let status = row.status else { return }
    status.willMove(toParent: nil)
    status.view.removeFromSuperview()
    status.removeFromParent()
    row.status = nil
  }

  /// Updates the currently selected photo and its status without replacing the row.
  private func updatePhoto(_ row: Row, result: DaysLoadedPhoto?) {
    row.picture.image = result.map { UIImage(cgImage: $0.image) }
    row.light = result?.light
    removeStatus(from: row)
    let state = row.selected.state
    if state == .none || (result == nil && (state.unavailable || state.explainsDelay)) {
      let status = UIHostingController(rootView: statusContent(for: row))
      install(status, in: row.photo)
      status.view.isUserInteractionEnabled = false
      status.view.frame = row.photo.bounds
      row.status = status
    }
    let waiting = result == nil && state != .none && row.status == nil
    row.watermark.isHidden = !waiting
    // The small picture opens too, and the original takes its place in the viewer when it arrives.
    if result == nil { removeZoom(from: row) } else { showZoomIfVisible(on: row) }
    row.photo.isEnabled = state != .none
    if state == .none {
      row.photo.accessibilityIdentifier = "days.review.slip"
    } else if row.status != nil {
      row.photo.accessibilityIdentifier = "days.review.photo.\(state.rawValue)"
    } else {
      row.photo.accessibilityIdentifier = waiting ? "days.review.waitingPhoto" : "days.review.photo"
    }
  }

  /// Places the shared status in a UIKit photo frame without changing the tap source.
  private func statusContent(for row: Row, width: CGFloat? = nil) -> AnyView {
    if row.selected.state == .none {
      return AnyView(
        DishSlip(
          name: row.dish.name, width: width ?? row.photo.bounds.width, fullWidth: true
        )
        .environment(\.dynamicTypeSize, textSize))
    }
    return AnyView(
      PhotoPlaceholder(state: row.selected.state, name: row.dish.name, explains: true))
  }

  /// Mounts glass only for readable photos within the scroll viewport.
  private func showZoomIfVisible(on row: Row) {
    guard row.zoom == nil, row.picture.image != nil, !row.photo.frame.isEmpty,
      row.photo.frame.intersects(scroll.bounds)
    else { return }
    let zoom = UIHostingController(rootView: ZoomMark())
    install(zoom, in: row.photo)
    zoom.view.isUserInteractionEnabled = false
    zoom.view.alpha = actions.feelingItem(feelingSurface) == nil ? 1 : 0
    row.zoom = zoom
    layoutZoom(on: row)
  }

  /// Positions the mark without changing the source rectangle used by the zoom transition.
  private func layoutZoom(on row: Row) {
    let side = Tokens.PhotoOverlay.zoomMarkDiameter
    let inset = Tokens.Space.space2
    row.zoom?.view.frame = CGRect(
      x: max(0, row.photo.bounds.width - side - inset),
      y: max(0, row.photo.bounds.height - side - inset),
      width: side, height: side)
  }

  /// Releases the host with the other views that are only needed near the viewport.
  private func removeZoom(from row: Row) {
    guard let zoom = row.zoom else { return }
    zoom.willMove(toParent: nil)
    zoom.view.removeFromSuperview()
    zoom.removeFromParent()
    row.zoom = nil
  }

  private func releasePicture(_ row: Row) {
    row.loading?.cancel()
    row.loading = nil
    row.requested = nil
    row.fullSize = false
    row.standard = nil
    updatePhoto(row, result: nil)
  }

  /// Keeps previews, selections and their controls close to the visible photos.
  private func updateLoads() {
    let visible = CGRect(
      x: 0, y: scroll.bounds.minY, width: scroll.bounds.width,
      height: max(0, scroll.bounds.height - max(lastBottom, 0)))
    let inView = rows.indices.filter { rows[$0].photo.frame.intersects(visible) }
    let ids = Array(inView.reversed().compactMap { UUID(uuidString: rows[$0].selected.id) })
    if ids != lastVisiblePhotos {
      lastVisiblePhotos = ids
      actions.viewport(ids)
    }
    let focused = inView.max {
      rows[$0].photo.frame.intersection(visible).height
        < rows[$1].photo.frame.intersection(visible).height
    }
    guard let first = inView.first, let last = inView.last else { return }
    let retained = (first - 1)...(last + 1)
    for (index, row) in rows.enumerated() {
      if !retained.contains(index) {
        removeThumbnails(from: row)
        removeZoom(from: row)
        if load != nil && (row.picture.image != nil || row.requested != nil) { releasePicture(row) }
      } else if row.fullSize, index != focused {
        row.loading?.cancel()
        row.loading = nil
        row.requested = nil
        row.fullSize = false
        updatePhoto(row, result: row.standard)
      }
    }
    for index in inView {
      let row = rows[index]
      let photo = row.selected
      showZoomIfVisible(on: row)
      if row.thumbnails == nil, row.dish.additionalPhotos?.isEmpty == false {
        showThumbnails(on: row)
      }
      guard photo.state != .none else { continue }
      // Keep the standard image available when the focused print leaves the center.
      let full =
        load != nil && focused == index && photo.originalAvailable == true
        && row.standard != nil
      let different =
        row.requested.map { photo.requiresNewPreview(comparedTo: $0) } ?? true
        || (row.picture.image == nil && row.requested?.state == .waiting && photo.state == .ready)
      guard different || (full && !row.fullSize) else { continue }
      if row.requested?.id != photo.id {
        row.standard = nil
      }
      row.loading?.cancel()
      row.requested = photo
      row.fullSize = full
      let fixture = load == nil && photo.state == .ready ? image(photo, false)?.cgImage : nil
      row.loading = Task { [weak self, weak row, load] in
        let result: DaysLoadedPhoto?
        if let load {
          // The list has usually shown this photo already. Its small print stands in for the large
          // one, so that a page growing out of a photo never turns into the waiting mark.
          if !full, row?.picture.image == nil, let small = await load(photo, .tray),
            let self, let row, !Task.isCancelled, row.selected.id == photo.id
          {
            updatePhoto(row, result: small)
            refreshWaitingCaption()
          }
          result = await load(photo, full ? .focused : .detail)
        } else if let fixture {
          let light = await Task.detached { DaysLoadedPhoto.light(of: fixture) }.value
          result = .init(image: fixture, light: light)
        } else {
          result = nil
        }
        guard let self, let row, !Task.isCancelled, row.selected.id == photo.id else { return }
        row.loading = nil
        if let result {
          if !full { row.standard = result }
          updatePhoto(row, result: result)
        }
        refreshWaitingCaption()
        scrollViewDidScroll(scroll)
      }
    }
  }

  private func refreshWaitingCaption() {
    let selected = rows.first(where: { $0.id == startDish }) ?? rows.first
    waitingCaption.isHidden = selected?.watermark.isHidden != false
    if let selected { waitingCaption.frame = selected.photo.frame }
  }

  /// Keeps the selected dish readable when its feeling panel is open.
  private func refreshFeelingDisplay() {
    let item = actions.feelingItem(feelingSurface)
    for row in rows {
      let alpha =
        item == nil || item == row.id ? 1 : Tokens.Motion.DishFeelingMotion.othersOpacity
      row.photo.alpha = alpha
      row.thumbnails?.view.isHidden = item != nil
      row.words.view.alpha = alpha
      row.zoom?.view.alpha = item == nil ? 1 : 0
    }
  }

  private func sendFeelingAnchor() {
    guard let item = actions.feelingItem(feelingSurface) else { return }
    let row = rows.first(where: { $0.id == item })
    let frame = row.flatMap { row in row.line.map { row.words.view.convert($0, to: nil) } }
    actions.feelingAnchor(feelingSurface, frame)
  }

  func photoRect(_ id: String, in destination: UIView?) -> CGRect? {
    guard let photo = rows.first(where: { $0.id == id })?.photo,
      photo.bounds.width > 0
    else { return nil }
    return photo.convert(photo.bounds, to: destination)
  }

  func openPhoto(_ id: String) {
    guard let row = rows.first(where: { $0.id == id }), row.photo.isEnabled,
      let source = photoRect(id, in: nil)
    else { return }
    var dish = row.dish
    dish.photoSelection = row.selected.id
    actions.photo(
      meal, dish, source, { [weak self] in self?.photoRect(id, in: nil) },
      { [weak self, weak row] photoID in
        if let self, let row { choosePhoto(photoID, on: row) }
      })
  }

  @objc private func reloadVisiblePhotos() {
    for row in rows { row.requested = nil }
    guard viewIfLoaded?.window != nil else { return }
    updateLoads()
  }

  /// Builds a selectable strip for the photos belonging to a dish.
  private func showThumbnails(on row: Row) {
    let photos = row.dish.photos
    guard photos.count > 1 else {
      removeThumbnails(from: row)
      return
    }
    let prints = photos.map { photo in
      let key = row.thumbKeys[photo.id] ?? UUID()
      row.thumbKeys[photo.id] = key
      var print = RecordMealPrint(
        id: key, photoID: photo.photoID,
        photoWait: photo.state == .ready ? nil : photo.state, name: row.dish.name ?? "",
        image: load == nil ? image(photo, true)?.cgImage : nil,
        originalRevision: photo.originalRevision, previewVersion: photo.previewVersion)
      if let load { print.thumbnail = { await load(photo, .tray)?.image } }
      return print
    }
    let selected = row.thumbKeys[row.selected.id]
    let content = AnyView(
      RecordPhotoThumbs(
        photos: prints, selected: selected,
        select: { [weak self, weak row] index in
          if let self, let row { choosePhoto(photos[index].id, on: row) }
        },
        more: { [weak self, weak row] index in
          guard let self, let row else { return }
          choosePhoto(photos[index].id, on: row)
          openPhoto(row.id)
        }))
    if let thumbnails = row.thumbnails {
      thumbnails.rootView = content
    } else {
      let thumbnails = UIHostingController(rootView: content)
      row.thumbnails = thumbnails
      install(thumbnails, in: scroll)
      thumbnails.view.isHidden = actions.feelingItem(feelingSurface) != nil
    }
    layoutThumbnails(on: row)
  }

  private func choosePhoto(_ photoID: String, on row: Row) {
    guard row.selected.id != photoID, row.dish.photos.contains(where: { $0.id == photoID }) else {
      return
    }
    let previousRatio = row.ratio
    row.shown = photoID
    releasePicture(row)
    if load == nil, row.selected.state == .ready, let image = image(row.selected, false)?.cgImage {
      updatePhoto(row, result: .init(image: image))
    }
    showThumbnails(on: row)
    if row.ratio != previousRatio {
      let offset = scroll.contentOffset.y
      needsReflow = true
      let resize = { self.reflowIfNeeded(keeping: nil, atOffset: offset) }
      if UIAccessibility.isReduceMotionEnabled {
        UIView.performWithoutAnimation(resize)
      } else {
        UIView.animate(
          withDuration: SurfaceMotion.fadeSeconds,
          delay: 0, options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction],
          animations: resize)
      }
    }
    updateLoads()
  }

  private func layoutThumbnails(on row: Row) {
    row.thumbnails?.view.frame = CGRect(
      x: Tokens.Layout.screenMargin,
      y: row.photo.frame.maxY - RecordPhotoThumbs.side - Tokens.Space.space4,
      width: RecordPhotoThumbs.width(for: row.dish.photos.count), height: RecordPhotoThumbs.side)
  }

  private func removeThumbnails(from row: Row) {
    guard let thumbnails = row.thumbnails else { return }
    thumbnails.willMove(toParent: nil)
    thumbnails.view.removeFromSuperview()
    thumbnails.removeFromParent()
    row.thumbnails = nil
  }

  private func toTop() {
    scroll.setContentOffset(.zero, animated: !UIAccessibility.isReduceMotionEnabled)
  }

  /// A short name can disappear behind the floating controls if opened like a photograph.
  private func dishStartOffset(_ row: Row) -> CGFloat {
    let inset = row.selected.state == .none ? pinned.view.frame.maxY : 0
    return max(0, row.photo.frame.minY - inset)
  }

  /// The offset at the end of the page. The last dish may not reach the top when it is short.
  private var endOffset: CGFloat { max(0, scroll.contentSize.height - scroll.bounds.height) }

  private struct Anchor {
    let id: String
    let progress: CGFloat
    let neighbors: [String]
    /// The page was at its end, where a short last dish stays below the top.
    var atEnd = false
  }

  private func anchor() -> Anchor? {
    let y = scroll.contentOffset.y
    // At the end of the page the last dish is the one in view, though a short one is not at the top.
    if y > 0, y >= endOffset - 0.5, let last = rows.last, dishStartOffset(last) > y {
      return .init(
        id: last.id,
        progress: (y - dishStartOffset(last)) / max(1, last.photo.frame.height),
        neighbors: rows.dropLast().suffix(1).map(\.id), atEnd: true)
    }
    guard y >= headEnd else { return nil }
    let clear = y + pinned.view.frame.maxY
    let visibleSlip = rows.firstIndex {
      $0.selected.state == .none && $0.photo.frame.minY <= clear && $0.photo.frame.maxY > clear
    }
    guard
      let index = visibleSlip
        ?? rows.firstIndex(where: {
          $0.photo.frame.maxY + $0.words.view.bounds.height > y
        })
    else { return nil }
    let row = rows[index]
    let frame = row.photo.frame
    return .init(
      id: row.id, progress: (y - dishStartOffset(row)) / max(1, frame.height),
      neighbors: Array(rows.dropFirst(index + 1).prefix(1).map(\.id))
        + rows.prefix(index).suffix(1).map(\.id))
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Before the new size, which can cut the offset at the page's end.
    let place = anchor()
    paper.view.frame = view.bounds
    scroll.frame = view.bounds
    reflowIfNeeded(keeping: place)
    layoutMealMenu()
    if isTabReview { bottomEdge.connect(scroll, from: self) }
    if let (command, placed) = savedRecord, command.mealID == meal.id,
      scrollToSavedRecord(command)
    {
      savedRecord = nil
      Task { @MainActor in placed(command.id) }
    }
  }

  private var nativeMenuChanged: Bool {
    let menu = actions.mealMenu?(meal)
    return nativeMenuHasArrange != menu.map({ $0.arrange != nil })
      || nativeMenuAddOrigin != menu?.add?.origin
  }

  /// Installs the meal's native menu or the trigger for the drawn menu on a fixture route.
  private func installMealMenu() {
    mealMenuButton.view.isHidden = !showsInlineMenu
    if let menu = actions.mealMenu?(meal) {
      nativeMenuHasArrange = menu.arrange != nil
      nativeMenuAddOrigin = menu.add?.origin
      mealMenuButton.rootView = AnyView(RecordMealEditMenu(heading: meal.place, actions: menu))
    } else {
      nativeMenuHasArrange = nil
      nativeMenuAddOrigin = nil
      #if INTERNAL
        mealMenuButton.rootView = AnyView(
          RecordMealMenuButton { [weak self] in
            guard let self else { return }
            let frame = mealMenuButton.view.convert(mealMenuButton.view.bounds, to: nil)
            actions.showMealMenu?(meal, .init(frame: frame))
          })
      #else
        mealMenuButton.rootView = AnyView(EmptyView())
      #endif
    }
    view.setNeedsLayout()
  }

  /// Keeps the menu and the anchor for its replacement in the same position.
  private func layoutMealMenu() {
    let center = RailPlace.center(
      in: view.bounds.size, placement: .page(edge: .trailing, safeTop: max(0, lastTop)),
      occlusions: RailPlace.occlusions(in: view))
    guard showsInlineMenu, let center else {
      mealMenuButton.view.isHidden = true
      previousMenuFrame = nil
      return
    }
    mealMenuButton.view.isHidden = false
    let edge = Tokens.Touch.touchLeast
    mealMenuButton.view.frame = CGRect(
      x: center.x - edge / 2, y: center.y - edge / 2, width: edge, height: edge)
    let frame = mealMenuButton.view.convert(mealMenuButton.view.bounds, to: nil)
    if frame != previousMenuFrame {
      previousMenuFrame = frame
      Task { @MainActor [weak self] in self?.actions.mealMenuAnchor?(.init(frame: frame)) }
    }
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    openingTop = nil
    if isTabReview { reachThroughBar() }
    view.setNeedsLayout()
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    barTouches.removeFromSuperview()
    if isTabReview { bottomEdge.detachAccessory() }
    actions.closeFeeling(feelingSurface)
  }

  /// The bar of a SwiftUI stack takes the touches over its whole width, also where it is empty.
  /// 日々 has a bar of its own class for this, which such a stack cannot be given.
  private func reachThroughBar() {
    guard let bar = navigationController?.navigationBar else { return }
    barTouches.controls = [mealMenuButton.view, pinned.view]
    barTouches.frame = bar.bounds
    barTouches.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    bar.addSubview(barTouches)
  }

  /// Recomputes the scroll positions without losing the current photo anchor.
  private func reflowIfNeeded(keeping place: Anchor?, atOffset fixedOffset: CGFloat? = nil) {
    let width = view.bounds.width
    let height = view.bounds.height
    let windowTop = view.clockDepth
    // While the page grows out of a photo it is scaled, and its place in the window is not its own.
    let opening = besideButton && (view.window == nil || transitionCoordinator != nil)
    let top = max(
      (opening ? openingTop : nil) ?? windowTop,
      book || outerRail ? RailPlace.pageTop : 0)
    let bottom = height - view.accessoryBoundary(accessoryTop)
    guard width > 0, height > 0,
      needsReflow || width != laidOutWidth || height != laidOutHeight || top != lastTop
        || bottom != lastBottom
    else { return }
    // The page may have scrolled on since the update. What it held then is only needed when the
    // dish that was in view is gone.
    let at =
      pendingAnchor.flatMap { held in
        rows.contains { $0.id == held.id } ? nil : held
      } ?? place
    pendingAnchor = nil
    needsReflow = false
    let size = min(
      DynamicTypeSize(traitCollection.preferredContentSizeCategory) ?? .large, .xxxLarge)
    textSize = size
    laidOutWidth = width
    laidOutHeight = height
    lastTop = top
    lastBottom = bottom
    func measuredHeight(of host: UIHostingController<AnyView>) -> CGFloat {
      ceil(host.sizeThatFits(in: CGSize(width: width, height: 10_000)).height)
    }
    // Not the height of UIKit's bar, which changes while the page opens and after a cover closes.
    let begin = besideButton ? top + Tokens.DaysLayout.mealNav : top
    // The iPhone Duo has the clock in its side band, over the paper.
    clock = besideButton ? top : 0
    let headHeight = measuredHeight(of: head)
    head.view.frame = CGRect(x: 0, y: begin, width: width, height: headHeight)
    headEnd = begin + headHeight
    let titleWidth = width - Tokens.Layout.screenMargin * 2
    titleEnd = begin + measured(headingLines, in: max(1, titleWidth)).height
    layOutCapsule(width: width, top: top)
    var y = headEnd
    for row in rows {
      let depth: CGFloat
      if row.selected.state == .none, let status = row.status {
        status.rootView = statusContent(for: row, width: width)
        depth = measuredHeight(of: status)
      } else {
        depth = width / row.ratio
      }
      row.photo.frame = CGRect(x: 0, y: y, width: width, height: depth)
      row.picture.frame = row.photo.bounds
      layoutThumbnails(on: row)
      row.watermark.frame = PhotoPlaceholder.markFrame(in: row.photo.bounds)
      row.status?.view.frame = row.photo.bounds
      layoutZoom(on: row)
      y += depth
      let words = measuredHeight(of: row.words)
      row.words.view.frame = CGRect(x: 0, y: y, width: width, height: words)
      y += words
    }
    waitingCaption.font = PhotoPlaceholder.captionFont(at: size)
    refreshWaitingCaption()
    // A photo fills most of the page, and a little paper under the last one lets it reach the top.
    // A short dish would need so much that the page ends in nothing, so it stays at the end.
    let end = max(height, y + bottom)
    let aligned = (rows.last.map(dishStartOffset) ?? 0) + height
    let reach = aligned - end <= height * Tokens.DaysLayout.endRoom ? max(end, aligned) : end
    scroll.contentSize = CGSize(width: width, height: reach)
    if firstLayout {
      firstLayout = false
      if let startDish, startDish != rows.first?.id,
        let row = rows.first(where: { $0.id == startDish })
      {
        let remainder = startsPinned ? max(0, row.photo.frame.height - 240) : 0
        let offset = actions.fixtureFeeling != nil || actions.fixtureMenu != nil ? 8.0 : 0
        scroll.contentOffset.y = min(dishStartOffset(row) + remainder - offset, endOffset)
      } else if startsPinned, let first = rows.first, first.dish.photo.state.unavailable {
        scroll.contentOffset.y = first.photo.frame.minY
      }
    } else if let fixedOffset {
      // A lower photo of the last dish shortens the page, and its words stay above the accessory.
      let target = min(fixedOffset, endOffset)
      if scroll.contentOffset.y != target { scroll.contentOffset.y = target }
    } else if let at {
      let ids = [at.id] + at.neighbors
      if let row = ids.lazy.compactMap({ id in self.rows.first(where: { $0.id == id }) }).first {
        // A dish added below the last one leaves the page where it is.
        let progress = at.atEnd && row.id == rows.last?.id ? 0 : at.progress
        let offset = max(0, dishStartOffset(row) + row.photo.frame.height * progress)
        // Setting it again would stop a page that is still moving, also past its end.
        let target = min(offset, endOffset)
        let current = scroll.contentOffset.y
        let bouncing = current > endOffset && (scroll.isTracking || scroll.isDecelerating)
        if abs(target - current) > 0.5, !bouncing { scroll.contentOffset.y = target }
      }
    }
    #if INTERNAL
      if let row = rows.first(where: { $0.id == startDish }) ?? rows.first {
        let photoTop = row.photo.frame.minY - scroll.contentOffset.y
        let moved = openedPhotoTop.map { abs($0 - photoTop) > 1 } ?? false
        if openedPhotoTop == nil { openedPhotoTop = photoTop }
        if scroll.accessibilityValue != "moved" {
          scroll.accessibilityValue = moved ? "moved" : "steady"
        }
      }
    #endif
    scrollViewDidScroll(scroll)
    if !openedFixtureFeeling, let id = actions.fixtureFeeling,
      let dish = meal.dishes.first(where: { $0.id == id }),
      let row = rows.first(where: { $0.id == id })
    {
      openedFixtureFeeling = true
      let frame = row.words.view.convert(row.words.view.bounds, to: nil).offsetBy(dx: 0, dy: 40)
      Task { @MainActor [weak self] in
        guard let self else { return }
        actions.feeling(feelingSurface, meal, dish, frame)
      }
    }
  }

  private func measured(_ content: some View, in width: CGFloat) -> CGSize {
    let host = UIHostingController(
      rootView: content.environment(\.dynamicTypeSize, textSize))
    host.safeAreaRegions = []
    let size = host.sizeThatFits(in: CGSize(width: width, height: 10_000))
    return CGSize(width: ceil(size.width), height: ceil(size.height))
  }

  private func navigationRowCenter(top: CGFloat) -> CGFloat {
    let above =
      besideButton ? top + (isTabReview ? 0 : Self.backButtonTop) : max(top, Tokens.Space.space3)
    return above + Self.backButton / 2
  }

  /// Keeps the centered capsule clear of either navigation button.
  private func layOutCapsule(width: CGFloat, top: CGFloat) {
    let side = besideButton ? Self.besideBackButton : Tokens.Layout.screenMargin
    let available = max(1, width - side * 2)
    let label = measured(capsuleLabel, in: available)
    let height = max(Self.backButton, label.height + Tokens.Space.space1)
    let keptWidth = min(label.width, available)
    pinned.view.frame = CGRect(
      x: ((width - keptWidth) / 2).rounded(), y: navigationRowCenter(top: top) - height / 2,
      width: keptWidth, height: height)
  }

  /// Ends the words where the clock begins. The photos go on under it.
  private func fadeUnderClock() {
    let edge = scroll.contentOffset.y + clock
    for words in ([head.view] + rows.map(\.words.view)).compactMap(\.self) {
      let frame = words.frame
      guard clock > 0, frame.height > 0, frame.minY < edge, frame.maxY > scroll.contentOffset.y
      else {
        words.layer.mask = nil
        continue
      }
      let mask = words.layer.mask as? CAGradientLayer ?? CAGradientLayer()
      let end = (edge - frame.minY) / frame.height
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      mask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
      mask.startPoint = CGPoint(x: 0.5, y: end - Self.clockFade / frame.height)
      mask.endPoint = CGPoint(x: 0.5, y: end)
      mask.frame = words.bounds
      words.layer.mask = mask
      CATransaction.commit()
    }
  }

  /// Whether the photo is light where the clock lies on it. Nil while the clock is on the paper.
  private var photoUnderClock: Bool? {
    guard clock > 0 else { return nil }
    let y = scroll.contentOffset.y + clock / 2
    guard let row = rows.first(where: { $0.photo.frame.minY <= y && $0.photo.frame.maxY > y }),
      let light = row.light, !light.isEmpty
    else { return nil }
    let depth = row.photo.frame.height
    func index(_ at: CGFloat) -> Int {
      min(light.count - 1, max(0, Int((at - row.photo.frame.minY) / depth * CGFloat(light.count))))
    }
    let under = light[index(y - clock / 2)...index(y + clock / 2)]
    // At this crossover black has at least as much contrast as white.
    return under.reduce(0, +) / Double(under.count) >= 0.18
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    let y = scroll.contentOffset.y
    capsule.show(y > 0 && y + pinned.view.frame.minY >= titleEnd)
    pinned.view.isUserInteractionEnabled = capsule.shown
    fadeUnderClock()
    updateLoads()
    sendFeelingAnchor()
    if view.window != nil { reviewPositionChanged?(reviewBookmark) }
    let next = photoUnderClock.map { $0 ? UIStatusBarStyle.darkContent : .lightContent } ?? .default
    if style != next {
      style = next
      setNeedsStatusBarAppearanceUpdate()
      navigationController?.setNeedsStatusBarAppearanceUpdate()
    }
  }
}

extension UIView {
  /// How far the clock's area reaches into this view, which may itself start below the clock.
  var clockDepth: CGFloat {
    max(0, (window?.safeAreaInsets.top ?? 0) - convert(CGPoint.zero, to: nil).y)
  }
}

@Observable
private final class DaysReviewCapsuleState {
  private(set) var shown = false

  func show(_ next: Bool) {
    guard shown != next else { return }
    withAnimation(.easeInOut(duration: SurfaceMotion.fadeSeconds)) { shown = next }
  }
}

/// Where and when the meal was, in glass over the photos. A press goes back to the top.
private struct DaysReviewCapsule: View {
  let state: DaysReviewCapsuleState
  let label: AnyView
  let press: () -> Void

  var body: some View {
    // Glass ignores a plain fade: it stays whole and then is gone. It has a fade of its own.
    GlassEffectContainer {
      if state.shown {
        Button(action: press) {
          label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .modifier(GlassPanel(ground: .page, capsule: true, interactive: true))
        .glassEffectTransition(.materialize)
        .accessibilityIdentifier("days.review.pinned")
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct DaysReviewWords: View {
  let dish: DaysDish
  let fixedMenu: Bool
  let menuID: String
  let edit: (DaysField?) -> Void
  let feeling: (CGRect) -> Void
  var arrange: (() -> Void)?
  var apart: (() -> Void)?
  var remove: (() -> Void)?
  let lineChanged: (CGRect) -> Void
  @State private var line: CGRect = .zero

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if dish.photo.state == .none {
        if let memo = dish.memo, !memo.isEmpty {
          metadataLine {
            memoLine(memo).padding(.vertical, Tokens.Space.space5 / 2)
          }
          feelingLine()
        } else {
          metadataLine { feelingLine(besideMenu: true) }
        }
      } else {
        metadataLine {
          nameLine
            .padding(.vertical, Tokens.Space.space5 / 2)
            .frame(minHeight: Tokens.Touch.touchLeast, alignment: .topLeading)
        }
        if let memo = dish.memo, !memo.isEmpty {
          memoLine(memo).padding(.bottom, Tokens.Space.space2)
        }
        feelingLine()
      }
    }
    .padding(.horizontal, Tokens.Layout.screenMargin)
    .padding(.top, Tokens.Space.space2)
    .padding(.bottom, Tokens.Space.space8)
  }

  private func metadataLine<Leading: View>(@ViewBuilder leading: () -> Leading) -> some View {
    HStack(alignment: .top, spacing: 0) {
      leading()
      Spacer(minLength: 0)
      if dish.unsent == true {
        Text(.mealUnsent)
          .textStyle(Tokens.Typography.caption2)
          .foregroundStyle(.inkSecondary)
          .frame(minHeight: Tokens.Touch.touchLeast)
          .padding(.leading, Tokens.Space.space2)
          .accessibilityIdentifier("days.review.unsent")
      }
      DishMenu(
        id: menuID,
        rows: .init(edit: { edit(nil) }, withOthers: arrange, apart: apart, remove: remove)
      )
      #if INTERNAL
        .overlay(alignment: .bottomTrailing) {
          if fixedMenu { DaysReviewFixtureMenu(edit: { edit(nil) }, remove: remove) }
        }
      #endif
    }
    .zIndex(fixedMenu ? 1 : 0)
  }

  private var nameLine: some View {
    Group {
      if let name = dish.name, !name.isEmpty {
        DishNameLine(name: name, reviewing: true)
      } else {
        Button {
          edit(.name)
        } label: {
          DishNameLine(name: "", reviewing: true)
        }
        .buttonStyle(PressStyle.words)
      }
    }
    .accessibilityIdentifier("days.review.name")
  }

  private func memoLine(_ memo: String) -> some View {
    Text(verbatim: memo).textStyle(Tokens.Typography.subhead).foregroundStyle(.ink)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityIdentifier("days.review.memo")
  }

  private func feelingLine(besideMenu: Bool = false) -> some View {
    DishFeelingLine(feeling: dish.feeling, besideMenu: besideMenu) { feeling(line) }
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        line = $0
        lineChanged($0)
      }
  }

}

/// Lies over a bar and hands the touches on to the controls of the page under it.
private final class DaysBarTouches: UIView {
  var controls: [UIView] = []

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    for control in controls where control.window === window {
      if let target = control.hitTest(convert(point, to: control), with: event) { return target }
    }
    return nil
  }
}
