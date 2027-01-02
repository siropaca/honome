import HONOMEDesign
import SwiftUI

struct DaysNavigation: UIViewControllerRepresentable {
  let content: DaysContent
  let image: DaysImage
  var load: DaysPhotoLoader?
  var appearances: [String: DaysPhoto] = [:]
  var appearanceSource: DaysLive?
  var liveReview: DaysMeal?
  var viewportChanged: (DaysViewport) -> Void = { _ in }
  var selected: (String?, Bool) -> Void = { _, _ in }
  var monthJumped: () -> Void = {}
  var book = false
  var settingsInBand = false
  /// The settings button stays when the list scrolls (the iPhone Duo held open upright).
  var settingsStays = false
  var settings: (() -> Void)?
  var syncNoticeAction: ((RecordSyncPresentation.Notice.Destination) -> Void)?
  var syncSignInAvailable = false
  var settingsScreens: [AnyView] = []
  var settingsDidPop: (Int) -> Void = { _ in }
  var command: DaysNavigationCommand?
  var savedRecordPlaced: (UUID) -> Void = { _ in }
  var rememberReview: (DaysReviewBookmark?) -> Void = { _ in }
  var canRepairMissingReview = true
  var reselected = 0
  var covered = false
  /// An opaque page of paper lies over this one, up to the clock.
  var hasPageAbove = false
  var actions = DaysReviewActions()
  var reviewVisibilityChanged: (Bool) -> Void = { _ in }
  var railBackChanged: (Bool) -> Void = { _ in }
  var initialViewer: String?
  var accessoryAdd: CGPoint?
  var accessoryTop: CGFloat?
  #if INTERNAL
    var benchmarkList: ((DaysListController) -> Void)?
  #endif
  @Environment(\.showsPaperGrain) private var grain

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIViewController(context: Context) -> UINavigationController {
    let coordinator = context.coordinator
    let root = coordinator.root
    let navigation = DaysNavController(navigationBarClass: DaysNavBar.self, toolbarClass: nil)
    navigation.viewControllers = [root]
    coordinator.navigation = navigation
    navigation.onLayout = { [weak coordinator] in coordinator?.scheduleArrange() }
    coordinator.update(self)
    navigation.delegate = coordinator
    coordinator.settleBar()
    return navigation
  }

  func updateUIViewController(_ navigation: UINavigationController, context: Context) {
    context.coordinator.update(self)
  }

  final class Coordinator: NSObject, UINavigationControllerDelegate {
    let root = DaysRootController()
    fileprivate weak var navigation: DaysNavController?
    private var input: DaysNavigation?
    private var activeSettings: [DaysSettingsHost] = []
    private var review: DaysReviewController? {
      didSet { review?.hasPageAbove = input?.hasPageAbove ?? false }
    }
    private var displayedMeal: String?
    private var selection: DaysNavigationCommand?
    private var lastCommand: UUID?
    private var reselections = 0
    private var initialOpen = false
    private var checkedInitialViewer = false
    private var reviewWorldIsBook = false
    private var zoomSource: (meal: String, dish: String, photo: String)?
    private var syncingStack = false
    private var layoutScheduled = false
    private var reviewVisible = false
    private var railBackVisible = false
    private var reportedMeal: String?
    private var explicitCommand: UUID?
    private var placingResult: UUID?
    /// The page that waits for its record before it opens.
    private var waitingToOpen: UUID?

    override init() {
      super.init()
      root.onLayout = { [weak self] in self?.scheduleArrange() }
      root.list.open = { [weak self] meal, dish, source in self?.choose(meal, dish, source) }
      let back = UIBarButtonItem()
      back.accessibilityIdentifier = "days.review.back"
      root.navigationItem.backBarButtonItem = back
      root.navigationItem.backButtonDisplayMode = .minimal
    }

    func update(_ input: DaysNavigation) {
      if let previous = self.input?.appearanceSource, previous !== input.appearanceSource {
        selection = nil
        lastCommand = nil
        explicitCommand = nil
        placingResult = nil
        zoomSource = nil
        waitingToOpen = nil
      }
      self.input = input
      review?.hasPageAbove = input.hasPageAbove
      root.list.image = input.image
      root.list.load = input.load
      root.list.setAppearanceSource(input.appearanceSource, fallback: input.appearances)
      root.list.viewportChanged = input.viewportChanged
      root.list.monthJumped = input.monthJumped
      root.list.settings = input.settings
      root.list.syncNoticeAction = input.syncNoticeAction
      root.list.syncSignInAvailable = input.syncSignInAvailable
      root.list.settingsInBand = input.settingsInBand
      root.list.settingsStays = input.settingsStays
      root.settingsInBand = input.settingsInBand
      root.list.showsGrain = input.grain
      root.list.accessoryTop = input.accessoryTop
      root.accessoryTop = input.accessoryTop
      root.accessoryAdd = input.accessoryAdd
      root.list.accessoryAdd = input.accessoryAdd
      root.list.update(input.content)
      #if INTERNAL
        input.benchmarkList?(root.list)
      #endif
      root.list.interactionsEnabled =
        !input.covered && input.settingsScreens.isEmpty && (reviewWorldIsBook || review == nil)
      root.viewIfLoaded?.setNeedsLayout()
      if let command = input.command, command.id != lastCommand {
        lastCommand = command.id
        selection = command
        explicitCommand = command.kind == .opening ? command.id : nil
        placingResult = command.kind.placesResult ? command.id : nil
        zoomSource = nil
        review?.preferredTransition = nil
        waitingToOpen = nil
      }
      if let review, let displayedMeal, let (day, meal) = input.content.meal(id: displayedMeal) {
        review.actions = input.actions
        if let live = input.liveReview, live.id == meal.id {
          review.update(day: day, meal: live)
        } else if input.load == nil {
          review.update(day: day, meal: meal)
        }
      }
      if let source = zoomSource, let review,
        root.list.sourceView(mealID: source.meal, dishID: source.dish, photoID: source.photo) == nil
      {
        review.preferredTransition = nil
      }
      if input.reselected != reselections {
        reselections = input.reselected
        Task { @MainActor [weak self] in self?.reselect() }
      }
      if let opening = waitingToOpen, input.liveReview?.id == selection?.mealID {
        Task { @MainActor [weak self] in self?.openWaiting(opening) }
      } else if navigation?.viewIfLoaded?.window != nil {
        // SwiftUI can issue an update while its parent is assigning layout or path state.
        scheduleArrange()
      }
    }

    fileprivate func scheduleArrange() {
      guard !layoutScheduled else { return }
      layoutScheduled = true
      Task { @MainActor [weak self] in
        guard let self else { return }
        layoutScheduled = false
        arrange()
      }
    }

    private func reselect() {
      guard let input, input.settingsScreens.isEmpty, !input.covered else { return }
      if let review, navigation?.topViewController === review {
        navigation?.popViewController(animated: !UIAccessibility.isReduceMotionEnabled)
      } else if selection != nil {
        waitingToOpen = nil
        selection = nil
        arrange()
      } else {
        root.list.scrollToStart()
      }
    }

    private func choose(_ meal: DaysMeal, _ dish: DaysDish?, _ source: UIView?) {
      selection = .init(mealID: meal.id, dishID: dish?.id)
      explicitCommand = selection?.id
      if let dish, source != nil {
        zoomSource = (meal.id, dish.id, dish.photo.id)
      } else {
        zoomSource = nil
      }
      guard let input, input.load != nil, !reviewWorldIsBook, input.liveReview?.id != meal.id
      else {
        waitingToOpen = nil
        arrange(animated: !reviewWorldIsBook)
        return
      }
      // The list knows neither the memo nor the shapes of the photos. Opening with them missing
      // moves the photos while the page is still growing out of the one that was tapped.
      let opening = selection?.id
      waitingToOpen = opening
      reportedMeal = meal.id
      // Only starts the reading. The visit counts when the page opens, through `explicitCommand`.
      input.selected(meal.id, false)
      guard let opening else { return }
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(250))
        self?.openWaiting(opening)
      }
    }

    /// Does nothing for a tap that another tap has replaced.
    private func openWaiting(_ opening: UUID) {
      guard waitingToOpen == opening else { return }
      waitingToOpen = nil
      arrange(animated: !reviewWorldIsBook)
    }

    fileprivate func arrange(animated: Bool = false) {
      guard let input, let navigation, navigation.sizeChange == nil, !syncingStack,
        waitingToOpen == nil, root.isViewLoaded, root.view.bounds.width > 1
      else { return }
      if let transition = navigation.transitionCoordinator, transition.isAnimated {
        transition.animate(alongsideTransition: nil) { [weak self] context in
          if !context.isCancelled { Task { @MainActor in self?.arrange() } }
        }
        return
      }
      syncingStack = true
      defer { syncingStack = false }
      let wide = navigation.view.bounds.width > navigation.view.bounds.height
      let book = input.book && wide
      if !initialOpen, input.content.state != .unavailable {
        initialOpen = true
        if selection == nil, let id = input.content.start.mealID {
          selection = .init(mealID: id, dishID: input.content.start.dishID)
        }
      }
      if let picked = selection, input.content.meal(id: picked.mealID) == nil {
        guard input.canRepairMissingReview, input.content.state != .loading else { return }
        // The detailed read can already know the result while SwiftUI still holds the old list.
        if picked.kind.placesResult, input.liveReview?.id == picked.mealID { return }
        let current = review?.reviewBookmark
        let bookmark =
          current?.mealID == picked.mealID ? current ?? picked.bookmark : picked.bookmark
        selection = input.content.reviewDestination(bookmark).map {
          .init(mealID: $0.mealID, dishID: $0.dishID, kind: .restoring)
        }
        zoomSource = nil
      } else if input.canRepairMissingReview, book, selection == nil,
        let bookmark = review?.reviewBookmark,
        input.content.meal(id: bookmark.mealID) == nil,
        let destination = input.content.reviewDestination(bookmark)
      {
        selection = .init(
          mealID: destination.mealID, dishID: destination.dishID, kind: .restoring)
      }
      let desired = selection?.mealID ?? (book ? input.content.firstMealID : nil)
      let removedReview = displayedMeal.map { input.content.meal(id: $0) == nil } == true
      let changed = displayedMeal != desired
      if changed {
        root.show(nil, book: book)
        displayedMeal = desired
        review = desired.flatMap { id in
          guard let (day, meal) = input.content.meal(id: id) else { return nil }
          return DaysReviewController(
            day: day, meal: input.liveReview?.id == id ? input.liveReview ?? meal : meal,
            startDish: selection?.dishID,
            startsPinned: input.content.start.pinned == true
              && selection?.dishID == input.content.start.dishID,
            image: input.image, load: input.load)
        }
      }

      let movingBetweenPages = reviewWorldIsBook != book
      reviewWorldIsBook = book
      review?.book = book
      review?.outerRail = input.settingsInBand && !book
      review?.actions = input.actions
      review?.accessoryTop = input.accessoryTop
      review?.reviewPositionChanged = { [weak self] bookmark in
        guard self?.selection?.mealID == bookmark.mealID else { return }
        input.rememberReview(bookmark)
      }
      if book || movingBetweenPages { review?.preferredTransition = nil }
      if book {
        if let review, review.parent !== root {
          // A fold can change the stack before UIKit detaches its departing controller.
          if review.parent != nil {
            review.onDetach = { [weak self] in self?.scheduleArrange() }
          }
          if navigation.viewControllers.contains(review) {
            navigation.setViewControllers([root], animated: false)
          }
          guard review.parent == nil else { return }
          review.onDetach = nil
          // UIKit can leave the departing view in its transition container after clearing parent.
          review.viewIfLoaded?.removeFromSuperview()
        }
        root.show(review, book: true)
        root.showsEmptyNote = input.content.state == .empty
      } else {
        root.showsEmptyNote = false
        root.show(nil, book: false)
      }

      navigation.additionalSafeAreaInsets.top =
        input.settingsInBand ? 0 : DaysReviewController.backButtonTop
      showSettings(input.settingsScreens)
      var stack: [UIViewController] = [root]
      if let review, !book { stack.append(review) }
      stack += activeSettings
      let differentStack = stack != navigation.viewControllers
      if let next = stack.last, !hidesBar(over: next) { showBar() }
      if differentStack {
        if removedReview, placingResult == nil, !movingBetweenPages, !book, stack == [root],
          navigation.viewControllers.count == 2,
          let departing = navigation.topViewController as? DaysReviewController
        {
          departing.preferredTransition = nil
          navigation.popViewController(animated: !UIAccessibility.isReduceMotionEnabled)
        } else if !movingBetweenPages, !book, stack.count == navigation.viewControllers.count + 1,
          let settings = activeSettings.last, stack.last === settings,
          Array(stack.dropLast()) == navigation.viewControllers
        {
          navigation.pushViewController(settings, animated: !UIAccessibility.isReduceMotionEnabled)
        } else if !movingBetweenPages, !book, let last = stack.last,
          navigation.topViewController is DaysSettingsHost,
          Array(navigation.viewControllers.dropLast()) == stack
        {
          // The band's own back button. The one of the bar has moved the page already.
          navigation.popToViewController(last, animated: !UIAccessibility.isReduceMotionEnabled)
        } else if animated, !movingBetweenPages, let review, stack.last === review,
          navigation.topViewController === root
        {
          review.openingTop = navigation.view.clockDepth
          review.loadViewIfNeeded()
          review.view.frame = navigation.view.bounds
          configureZoom(review)
          navigation.pushViewController(review, animated: !UIAccessibility.isReduceMotionEnabled)
        } else {
          navigation.setViewControllers(stack, animated: false)
        }
      }
      settleBar()
      navigation.enableReviewPop()
      root.list.interactionsEnabled =
        !input.covered && input.settingsScreens.isEmpty && (book || review == nil)

      navigation.updateBottomEdge(
        stack.last === root ? root.list.list : (stack.last as? DaysReviewController)?.scroll)
      if let result = placingResult,
        selection == nil || input.load == nil
          || input.liveReview?.id == desired
      {
        root.view.layoutIfNeeded()
        if var selection, let review {
          if selection.kind == .savedRecord, let dish = selection.dishID,
            input.liveReview?.dishes.contains(where: { $0.id == dish }) == false
          {
            selection.dishID = nil
          }
          if review.placeSavedRecord(selection) {
            placingResult = nil
            Task { @MainActor in input.savedRecordPlaced(result) }
          }
        } else {
          placingResult = nil
          Task { @MainActor in input.savedRecordPlaced(result) }
        }
      }
      reportReviewVisibility(!book && review != nil, to: input)
      let showsRailBack = input.settingsInBand && review != nil && (!book || selection != nil)
      if railBackVisible != showsRailBack {
        railBackVisible = showsRailBack
        Task { @MainActor [weak self] in
          guard self?.railBackVisible == showsRailBack else { return }
          input.railBackChanged(showsRailBack)
        }
      }
      if reportedMeal != desired || explicitCommand != nil {
        let explicit = explicitCommand != nil && selection?.mealID == desired
        reportedMeal = desired
        explicitCommand = nil
        Task { @MainActor [weak self] in
          guard self?.reportedMeal == desired else { return }
          input.selected(desired, explicit)
          input.rememberReview(self?.selection == nil ? nil : self?.review?.reviewBookmark)
        }
      }
      if !checkedInitialViewer, let id = input.initialViewer, let review {
        checkedInitialViewer = true
        Task { @MainActor [weak review] in
          review?.view.layoutIfNeeded()
          review?.openPhoto(id)
        }
      }
    }

    private func reportReviewVisibility(_ visible: Bool, to input: DaysNavigation) {
      guard reviewVisible != visible else { return }
      reviewVisible = visible
      Task { @MainActor [weak self] in
        guard self?.reviewVisible == visible else { return }
        input.reviewVisibilityChanged(visible)
      }
    }

    private func configureZoom(_ review: DaysReviewController) {
      guard !UIAccessibility.isReduceMotionEnabled, let source = zoomSource else { return }
      let sourceCell = { [weak root] in
        root?.list.zoomSource(mealID: source.meal, dishID: source.dish, photoID: source.photo)
      }
      guard sourceCell() != nil else { return }
      let options = UIViewController.Transition.ZoomOptions()
      // A drag to the side is the navigation's own swipe back. The zoom would take the ones that
      // slant a little downward for a pull down, and give them up when the finger lifts.
      options.interactiveDismissShouldBegin = { context in
        context.willBegin
          && !DaysNavController.isSwipeBack(context.velocity.dx, context.velocity.dy)
      }
      options.alignmentRectProvider = { [weak review] context in
        review?.view.layoutIfNeeded()
        guard
          let photo = review?.photoRect(source.dish, in: context.zoomedViewController.view)
        else { return .null }
        // The review frame follows the selected photo. Align its middle with the list's crop.
        return photo.middle(shapedLike: context.sourceView.bounds.size)
      }
      review.preferredTransition = .zoom(options: options) { _ in sourceCell()?.button }
      navigation?.prepareSwipePhoto = { sourceCell()?.showPhotoDuringSwipe() }
    }

    private func showSettings(_ screens: [AnyView]) {
      if activeSettings.count > screens.count {
        activeSettings.removeLast(activeSettings.count - screens.count)
      }
      for (index, screen) in screens.enumerated() {
        if activeSettings.indices.contains(index) {
          activeSettings[index].rootView = screen
        } else {
          activeSettings.append(DaysSettingsHost(rootView: screen))
        }
      }
    }

    func navigationController(
      _ navigationController: UINavigationController,
      willShow viewController: UIViewController, animated: Bool
    ) {
      if !hidesBar(over: viewController) { showBar() }
    }

    /// On the iPhone the bar stays over the list, empty. Hiding it there moves the back button at
    /// the end of a push, and leaves the button invisible after a swipe back that is given up.
    private func hidesBar(over page: UIViewController) -> Bool {
      let band = input?.settingsInBand == true
      if page === root { return band || reviewWorldIsBook }
      if page is DaysReviewController { return band }
      return reviewWorldIsBook || band
    }

    /// Before a page comes in, so that its back button appears where it will stay.
    private func showBar() {
      guard let navigation, navigation.isNavigationBarHidden else { return }
      navigation.setNavigationBarHidden(false, animated: false)
    }

    /// Hides the bar only between two moves. By then no button is left on it.
    fileprivate func settleBar() {
      guard let navigation, navigation.transitionCoordinator == nil,
        let page = navigation.topViewController
      else { return }
      let hidden = hidesBar(over: page)
      if navigation.isNavigationBarHidden != hidden {
        navigation.setNavigationBarHidden(hidden, animated: false)
      }
    }

    func navigationController(
      _ navigationController: UINavigationController,
      didShow viewController: UIViewController, animated: Bool
    ) {
      guard !syncingStack, var input else { return }
      defer { settleBar() }
      let keptSettings = activeSettings.prefix { navigationController.viewControllers.contains($0) }
      if keptSettings.count < activeSettings.count {
        activeSettings = Array(keptSettings)
        input.settingsScreens = Array(input.settingsScreens.prefix(keptSettings.count))
        self.input = input
        input.settingsDidPop(keptSettings.count)
      }
      if viewController === root, !reviewWorldIsBook, review != nil,
        !navigationController.viewControllers.contains(where: { $0 === review })
      {
        review = nil
        displayedMeal = nil
        selection = nil
        zoomSource = nil
        reportReviewVisibility(false, to: input)
        scheduleArrange()
      }
      navigation?.updateBottomEdge(
        viewController === root ? root.list.list : (viewController as? DaysReviewController)?.scroll
      )
      root.list.interactionsEnabled =
        !input.covered && input.settingsScreens.isEmpty && (reviewWorldIsBook || review == nil)
    }
  }
}

struct DaysNavigationCommand: Hashable {
  enum Kind {
    case opening, savedRecord, addedDish, restoring

    var placesResult: Bool { self == .savedRecord || self == .addedDish }
  }

  let id = UUID()
  let mealID: String
  var dishID: String?
  var kind: Kind = .opening

  var bookmark: DaysReviewBookmark { .init(mealID: mealID, dishID: dishID) }
}

/// The tab bar at the side of the iPhone Duo reserves its band in every page, also in one that
/// already ends beside it. This page keeps clear of the band only once.
private final class DaysSettingsHost: UIHostingController<AnyView> {
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Not this page's own place, which is somewhere else while it slides in.
    guard let stack = navigationController?.view, let window = stack.window else { return }
    let end = stack.convert(CGPoint(x: stack.bounds.maxX, y: 0), to: window).x
    let needed = max(0, end - (window.bounds.width - window.safeAreaInsets.right))
    let given = view.safeAreaInsets.right - additionalSafeAreaInsets.right
    if abs(additionalSafeAreaInsets.right - (needed - given)) > 0.5 {
      additionalSafeAreaInsets.right = needed - given
    }
  }
}

/// Over the list the bar is empty, and the list's own header under it takes the touches.
private final class DaysNavBar: UINavigationBar {
  /// Beside its button the bar is empty too, and the capsule of the page lies under it.
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    (items?.count ?? 0) > 1 && point.x <= DaysReviewController.besideBackButton
      && super.point(inside: point, with: event)
  }
}

private final class DaysNavController: UINavigationController, UIGestureRecognizerDelegate {
  var onLayout: () -> Void = {}
  var prepareSwipePhoto: () -> (() -> Void)? = { nil }
  private(set) var sizeChange: UUID?
  private let bottomEdge = DaysBottomScrollEdge()
  private weak var contentPopDelegate: UIGestureRecognizerDelegate?
  private weak var poppingScroll: UIScrollView?
  override var childForStatusBarStyle: UIViewController? { topViewController }

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationBar.showOnlyThinBackButton()
    interactivePopGestureRecognizer?.delegate = self
    contentPopDelegate = interactiveContentPopGestureRecognizer?.delegate
  }

  static func isSwipeBack(_ x: CGFloat, _ y: CGFloat) -> Bool { x > 0 && x >= abs(y) }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard viewControllers.count > 1, sizeChange == nil, transitionCoordinator?.isAnimated != true
    else { return false }
    if gestureRecognizer === interactiveContentPopGestureRecognizer,
      let pan = gestureRecognizer as? UIPanGestureRecognizer
    {
      // Of a quick flick UIKit asks before it knows a velocity, once it has judged the direction.
      let velocity = pan.velocity(in: view)
      guard velocity == .zero || Self.isSwipeBack(velocity.x, velocity.y) else { return false }
    }
    slideInsteadOfZoom()
    return true
  }

  /// The swipe back slides the page aside under the finger. With the zoom in place UIKit would
  /// close the page the moment the swipe begins, with no way to give it up. The zoom returns when
  /// the swipe is given up, for the back button.
  private func slideInsteadOfZoom() {
    guard let review = topViewController as? DaysReviewController,
      let zoom = review.preferredTransition
    else { return }
    let finishPhoto = prepareSwipePhoto()
    review.preferredTransition = nil
    let restore = { [weak self, weak review] in
      guard let self, let review, topViewController === review, !review.book else { return }
      review.preferredTransition = zoom
    }
    // The transition starts with the gesture, right after this answer.
    Task { @MainActor [weak self] in
      guard let transition = self?.transitionCoordinator else {
        finishPhoto?()
        restore()
        return
      }
      transition.animate(alongsideTransition: nil) { context in
        finishPhoto?()
        if context.isCancelled { restore() }
      }
    }
  }

  /// On a review, any drag that goes more to the side than up or down swipes back, before the page
  /// can take it for a scroll. UIKit alone gives up on a finger that is only slightly aslant. It
  /// also turns the swipe off while the bar is hidden, where the rail of the iPhone Duo has Back,
  /// for settings too.
  func enableReviewPop() {
    let contentPop = interactiveContentPopGestureRecognizer
    guard let review = topViewController as? DaysReviewController else {
      if isNavigationBarHidden, topViewController is DaysSettingsHost {
        interactivePopGestureRecognizer?.isEnabled = true
        contentPop?.delegate = self
        contentPop?.isEnabled = true
      } else if contentPop?.delegate === self {
        contentPop?.delegate = contentPopDelegate
      }
      return
    }
    interactivePopGestureRecognizer?.isEnabled = true
    contentPop?.delegate = self
    contentPop?.isEnabled = true
    if poppingScroll !== review.scroll {
      poppingScroll = review.scroll
      if let edge = interactivePopGestureRecognizer {
        review.scroll.panGestureRecognizer.require(toFail: edge)
      }
      if let contentPop { review.scroll.panGestureRecognizer.require(toFail: contentPop) }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    onLayout()
  }

  override func viewWillTransition(
    to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
  ) {
    let change = UUID()
    sizeChange = change
    super.viewWillTransition(to: size, with: coordinator)
    if !coordinator.animate(
      alongsideTransition: nil,
      completion: { [weak self] _ in
        guard let self, sizeChange == change else { return }
        sizeChange = nil
        onLayout()
      })
    {
      sizeChange = nil
      onLayout()
    }
  }

  func updateBottomEdge(_ scroll: UIScrollView?) {
    bottomEdge.connect(scroll, from: self)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    bottomEdge.detachAccessory()
  }
}

/// Registers the native scroll view with the tab host and the accessory that overlays it.
final class DaysBottomScrollEdge {
  private let accessory = UIScrollEdgeElementContainerInteraction()

  func connect(_ scroll: UIScrollView?, from controller: UIViewController) {
    if controller.contentScrollView(for: .bottom) !== scroll {
      controller.setContentScrollView(scroll, for: .bottom)
    }
    let tabs = controller.tabBarController
    let selected = tabs?.selectedViewController
    guard let host = selected?.viewIfLoaded, let page = controller.viewIfLoaded,
      page === host || page.isDescendant(of: host)
    else { return }
    if selected?.contentScrollView(for: .bottom) !== scroll {
      selected?.setContentScrollView(scroll, for: .bottom)
    }
    let contents = scroll == nil ? nil : tabs?.bottomAccessory?.contentView
    if accessory.scrollView !== scroll { accessory.scrollView = scroll }
    if contents !== accessory.view {
      detachAccessory()
      accessory.edge = .bottom
      contents?.addInteraction(accessory)
    }
  }

  func detachAccessory() {
    accessory.view?.removeInteraction(accessory)
  }
}

/// Owns the two pages. The left controller and its scroll state stay mounted in every posture.
final class DaysRootController: UIViewController {
  let list = DaysListController()
  var onLayout: () -> Void = {}
  var accessoryAdd: CGPoint?
  var accessoryTop: CGFloat?
  var settingsInBand = false
  var showsEmptyNote = false {
    didSet { note.view.isHidden = !showsEmptyNote }
  }
  private let note = UIHostingController(rootView: DaysStartNote())
  private weak var review: DaysReviewController?
  private var book = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(Color.paper)
    attach(list)
    setContentScrollView(list.list, for: .bottom)
    attach(note)
    note.safeAreaRegions = []
    note.view.backgroundColor = .clear
    note.view.isHidden = true
    note.view.isUserInteractionEnabled = false
  }

  func show(_ next: DaysReviewController?, book: Bool) {
    let changed = self.book != book || review !== next
    self.book = book
    list.book = book
    guard changed else { return }
    review?.willMove(toParent: nil)
    review?.view.removeFromSuperview()
    review?.removeFromParent()
    review = next
    if let next { attach(next) }
    view.setNeedsLayout()
  }

  /// The bar over the list is empty, so it takes no room from the list: only the clock does.
  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    guard let navigation = navigationController, view.window != nil else { return }
    let given = view.safeAreaInsets.top - additionalSafeAreaInsets.top
    let extra = navigation.isNavigationBarHidden ? 0 : navigation.view.clockDepth - given
    if abs(additionalSafeAreaInsets.top - extra) > 0.5 { additionalSafeAreaInsets.top = extra }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let bounds = view.bounds
    if book {
      let origin = view.convert(CGPoint.zero, to: nil)
      let screen = view.window?.bounds.width ?? bounds.width
      let usable = max(0, min(bounds.width, screen - origin.x - RailPlace.width))
      let pages = AccountSpread(contentWidth: usable, screenWidth: screen)
      list.view.frame = CGRect(x: 0, y: 0, width: pages.left, height: bounds.height)
      review?.view.frame = CGRect(
        x: pages.rightStart, y: 0, width: pages.right, height: bounds.height)
      note.view.frame = CGRect(
        x: pages.rightStart, y: view.accessoryBoundary(accessoryTop) - 145,
        width: pages.right, height: 145)
      let tip = accessoryAdd.map { note.view.convert($0, from: nil) }
      if note.rootView.tip != tip { note.rootView = DaysStartNote(tip: tip) }
    } else if settingsInBand, let window = view.window {
      let origin = view.convert(CGPoint.zero, to: window)
      let width = max(
        0, min(bounds.width, window.bounds.width - origin.x - RailPlace.width))
      list.view.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
    } else {
      let safe = view.safeAreaInsets
      list.view.frame = bounds.inset(
        by: UIEdgeInsets(top: 0, left: safe.left, bottom: 0, right: safe.right))
    }
    onLayout()
  }

  private func attach(_ child: UIViewController) {
    addChild(child)
    view.addSubview(child.view)
    child.didMove(toParent: self)
  }
}

/// Reviews opened from the strip use the navigation stack of the tab that opened the sheet.
struct DaysTabReview: View {
  struct Source: Equatable {
    let day: DaysDate
    let meal: DaysMeal
  }

  let source: Source?
  let initialSource: Source?
  let image: DaysImage
  let actions: DaysReviewActions
  var load: DaysPhotoLoader?
  var accessoryTop: CGFloat?
  var outerRail = false
  var startDish: String?
  var savedRecord: DaysNavigationCommand?
  var savedRecordPlaced: (UUID) -> Void = { _ in }
  var rememberReview: (DaysReviewBookmark) -> Void = { _ in }
  @State private var lastSource: Source?

  private var visibleSource: Source? {
    if let initialSource, initialSource.meal.id != lastSource?.meal.id {
      return source ?? initialSource
    }
    return source ?? lastSource ?? initialSource
  }

  var body: some View {
    Group {
      if let visible = visibleSource {
        DaysTabReviewHost(
          day: visible.day, meal: visible.meal, image: image, actions: actions, load: load,
          accessoryTop: accessoryTop, outerRail: outerRail, startDish: startDish,
          savedRecord: savedRecord, savedRecordPlaced: savedRecordPlaced,
          rememberReview: rememberReview
        )
        .id(visible.meal.id)
      }
    }
    // Keep the outgoing controller and its scroll position through the native pop.
    .onChange(of: visibleSource, initial: true) { _, source in
      if let source { lastSource = source }
    }
  }
}

private struct DaysTabReviewHost: UIViewControllerRepresentable {
  let day: DaysDate
  let meal: DaysMeal
  let image: DaysImage
  let actions: DaysReviewActions
  let load: DaysPhotoLoader?
  let accessoryTop: CGFloat?
  let outerRail: Bool
  let startDish: String?
  let savedRecord: DaysNavigationCommand?
  let savedRecordPlaced: (UUID) -> Void
  let rememberReview: (DaysReviewBookmark) -> Void

  func makeUIViewController(context: Context) -> DaysReviewController {
    let review = DaysReviewController(
      day: day, meal: meal, startDish: startDish, startsPinned: false, image: image, load: load)
    review.isTabReview = true
    review.actions = actions
    review.accessoryTop = accessoryTop
    review.outerRail = outerRail
    review.reviewPositionChanged = rememberReview
    review.requestSavedRecord(savedRecord, placed: savedRecordPlaced)
    return review
  }

  func updateUIViewController(_ review: DaysReviewController, context: Context) {
    review.actions = actions
    review.accessoryTop = accessoryTop
    review.outerRail = outerRail
    review.reviewPositionChanged = rememberReview
    review.update(day: day, meal: meal)
    review.requestSavedRecord(savedRecord, placed: savedRecordPlaced)
  }
}

extension UINavigationBar {
  /// The bar of every tab: no surface of its own, and the thin back button of HONOME.
  fileprivate func showOnlyThinBackButton() {
    let appearance = UINavigationBarAppearance()
    appearance.configureWithTransparentBackground()
    let configuration = UIImage.SymbolConfiguration(
      pointSize: Tokens.Symbol.button * Tokens.Symbol.systemRatio, weight: .regular)
    if let back = HonomeIconName.back.nativeImage(configuration: configuration) {
      appearance.setBackIndicatorImage(back, transitionMaskImage: back)
    }
    standardAppearance = appearance
    scrollEdgeAppearance = appearance
    tintColor = UIColor(Color.ink)
  }
}

/// Gives the SwiftUI stack of a tab the bar that 日々 has. It goes behind the stack's first page.
struct ThinBackButton: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> Finder { Finder() }
  func updateUIViewController(_ finder: Finder, context: Context) {}

  final class Finder: UIViewController {
    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      navigationController?.navigationBar.showOnlyThinBackButton()
    }
  }
}

/// Keeps the swipe back of a page in a SwiftUI stack whose bar is hidden, because the band of the
/// iPhone Duo has its back button. UIKit turns the swipe off together with the bar.
struct SwipeBackWithoutBar: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> Keeper { Keeper() }
  func updateUIViewController(_ keeper: Keeper, context: Context) {}

  final class Keeper: UIViewController, UIGestureRecognizerDelegate {
    private weak var edgeDelegate: UIGestureRecognizerDelegate?
    private weak var contentDelegate: UIGestureRecognizerDelegate?
    private weak var stack: UINavigationController?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      guard stack == nil, let navigation = navigationController else { return }
      stack = navigation
      let edge = navigation.interactivePopGestureRecognizer
      let content = navigation.interactiveContentPopGestureRecognizer
      edgeDelegate = edge?.delegate
      contentDelegate = content?.delegate
      for gesture in [edge, content] {
        gesture?.delegate = self
        gesture?.isEnabled = true
      }
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      stack?.interactivePopGestureRecognizer?.delegate = edgeDelegate
      stack?.interactiveContentPopGestureRecognizer?.delegate = contentDelegate
      stack = nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard let stack, stack.viewControllers.count > 1, stack.transitionCoordinator == nil
      else { return false }
      guard gestureRecognizer === stack.interactiveContentPopGestureRecognizer,
        let pan = gestureRecognizer as? UIPanGestureRecognizer
      else { return true }
      let velocity = pan.velocity(in: stack.view)
      return velocity == .zero || DaysNavController.isSwipeBack(velocity.x, velocity.y)
    }
  }
}

extension UIView {
  /// The accessory stays outside the scroll view; only the last row needs clearance.
  func accessoryBoundary(_ windowY: CGFloat?) -> CGFloat {
    let safeBottom = bounds.height - safeAreaInsets.bottom
    guard let windowY, windowY > 0 else { return safeBottom }
    let local = convert(CGPoint(x: 0, y: windowY), from: nil).y
    return max(0, min(safeBottom, local))
  }
}

extension CGRect {
  /// The largest centered part with the shape of `size`, which is what aspect fill shows.
  func middle(shapedLike size: CGSize) -> CGRect {
    guard size.width > 0, size.height > 0 else { return self }
    let scale = min(width / size.width, height / size.height)
    return insetBy(
      dx: (width - size.width * scale) / 2, dy: (height - size.height * scale) / 2)
  }
}
