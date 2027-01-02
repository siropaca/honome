import HONOMECamera
import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import SwiftUI
import UIKit

/// Owns the paper, keyboard guide and both typingFields fields for the life of the card.
final class DishCardController: UIViewController, UIScrollViewDelegate, UITextViewDelegate {
  private(set) var request: DishCardRequest
  private let onDismiss: (UUID) -> Void
  var appearance: DishCardEnvironment
  var draft: DishCardDraft
  var lastReported: DishCardDraft
  let original: DishCardDraft
  let fieldUndo = UndoManager()
  let name = DishNameField()
  let memo = PaperTextView()
  let paper = UIScrollView()
  let words = UIView()
  private let paperCover = UIView()
  private let line = UIView()
  private let mealHeading = UIHostingController(rootView: AnyView(EmptyView()))
  private let guideProbe = UIView()
  private let moving = UIView()
  private let photo = UIHostingController(rootView: AnyView(EmptyView()))
  private let thumbnails = UIHostingController(rootView: AnyView(EmptyView()))
  private let photoChoice = UIHostingController(rootView: AnyView(EmptyView()))
  private let photoAgain = UIHostingController(rootView: AnyView(EmptyView()))
  private var selectedPhotoID: UUID?
  private var photos: [RecordMealPrint] { request.photo?.gallery ?? [] }
  private var selectedPrint: RecordMealPrint? {
    photos.first { $0.id == selectedPhotoID } ?? photos.first ?? request.photo
  }
  private let background = UIHostingController(rootView: AnyView(EmptyView()))
  private let grain = UIHostingController(rootView: AnyView(EmptyView()))
  private let stamps = UIHostingController(rootView: AnyView(EmptyView()))
  private let cancelButton = UIHostingController(rootView: AnyView(EmptyView()))
  private let doneButton = UIHostingController(rootView: AnyView(EmptyView()))
  private let toast = UIHostingController(rootView: AnyView(EmptyView()))
  private var overlay: UIHostingController<AnyView>?
  private let zoom = UIButton(type: .system)
  private let zoomMark = UIHostingController(rootView: AnyView(EmptyView()))
  private var hasZoomablePhoto: Bool {
    guard let print = selectedPrint, !print.photoAbsent else { return false }
    return print.image != nil || print.photoID != nil || photograph != nil
  }
  private let topShade = CAGradientLayer()
  private let lowerShade = CAGradientLayer()
  private let travel = SheetTravel()
  private var regions = CameraRegions()
  private var photoFrame = CGRect.zero
  private var navigationBottom: CGFloat = 0
  private var book = false
  private var band = false
  private var ready = false
  private var covered = false
  private var showingViewer = false
  private var finishing = false
  private var stampStartedProtected = false
  private var stampAnsweredAt: Int64?
  private let stampEpoch = ContinuousClock().now
  private var stampBegan: Duration?
  private var stampRepeatGuard = FeelingRepeatGuard()
  private var outsideCloseRequested = false
  private var dismissed = false
  private var dismissalWaiters: [CheckedContinuation<Void, Never>] = []
  private weak var mealGoneAlert: UIAlertController?
  private var photograph: CGImage?
  private var brightPhoto = false
  var writingTools = false
  var editingGroup = false
  var historyDirection: DishTextEdit.History?
  var followingHistory = false
  let draftWrites = RecordDraftWriteQueue<DishCardDraft>()
  var fieldUpdate: Task<Void, Never>?
  var caretUpdate: Task<Void, Never>?
  private var isWrittenCard: Bool { request.mealMemo == nil && selectedPrint?.photoAbsent == true }
  private var offersPhoto: Bool { isWrittenCard && request.choosePhoto != nil }
  /// Without a photo to go on the left page, the card is written over both.
  private var splitsWrittenCard: Bool { book && isWrittenCard && !offersPhoto }
  private var fadesTravel: Bool {
    appearance.reduced || isWrittenCard || (book && request.mealMemo != nil)
  }
  private var typingFields: Bool { name.isFirstResponder || memo.isFirstResponder }
  var isClosing: Bool { travel.isClosing }
  var acceptsCardInput: Bool { !finishing && !isClosing }
  private let shadeDepth: CGFloat = 28
  private var topShadeDepth: CGFloat { navigationBottom + 14 }
  private var morePaperBelow: Bool {
    paper.contentSize.height - paper.bounds.height - paper.contentOffset.y > 6
  }
  var caretViewport: CGRect {
    let top = book || band ? 0 : topShadeDepth
    let bottom = morePaperBelow ? shadeDepth : 0
    return CGRect(
      x: 0, y: paper.contentOffset.y + top, width: paper.bounds.width,
      height: max(0, paper.bounds.height - top - bottom))
  }
  var memoComposing: Bool {
    memo.markedTextRange != nil || writingTools || memo.isWritingToolsActive
  }
  var composing: Bool { name.markedTextRange != nil || memoComposing }

  /// Keeps the opening values and the original draft for comparison throughout the presentation.
  init(
    request: DishCardRequest, environment: DishCardEnvironment, onDismiss: @escaping (UUID) -> Void
  ) {
    self.request = request
    self.onDismiss = onDismiss
    self.appearance = environment
    self.draft = request.initial
    self.lastReported = request.initial
    self.original = request.original ?? request.initial
    self.photograph = request.photo?.image
    self.brightPhoto = request.photo?.image.map(Self.brightTop) ?? false
    super.init(nibName: nil, bundle: nil)
  }

  /// The card is created from a presentation request.
  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var preferredStatusBarStyle: UIStatusBarStyle {
    if band || covered || photograph == nil {
      return appearance.colorScheme == .dark ? .lightContent : .darkContent
    }
    return brightPhoto ? .darkContent : .lightContent
  }

  override var prefersStatusBarHidden: Bool { showingViewer }

  /// Mounts the hosted surfaces around the UIKit editor and keyboard guide.
  override func viewDidLoad() {
    super.viewDidLoad()
    view.accessibilityIdentifier = "record.dish.card"
    view.addSubview(moving)
    moving.clipsToBounds = true
    mount(background, in: moving)
    photo.safeAreaRegions = []
    mount(photo, in: request.mealMemo == nil ? moving : words)
    paper.contentInsetAdjustmentBehavior = .never
    paper.keyboardDismissMode = .none
    paper.showsVerticalScrollIndicator = false
    paper.alwaysBounceVertical = true
    paper.delegate = self
    paper.panGestureRecognizer.addTarget(self, action: #selector(pulled))
    moving.addSubview(paper)
    paper.addSubview(words)
    words.addSubview(paperCover)
    if request.mealMemo != nil { words.sendSubviewToBack(paperCover) }
    mount(grain, in: paperCover)
    if request.mealMemo != nil {
      mealHeading.safeAreaRegions = []
      mount(mealHeading, in: words)
    }
    for piece in [name, memo, line] { words.addSubview(piece) }
    setupFields()
    photoChoice.safeAreaRegions = []
    mount(photoChoice, in: words)
    mount(stamps, in: words)
    zoom.accessibilityIdentifier = "record.dish.zoom"
    zoom.addTarget(self, action: #selector(photoTapped), for: .touchUpInside)
    thumbnails.safeAreaRegions = []
    mount(thumbnails, in: moving)
    photoAgain.safeAreaRegions = []
    mount(photoAgain, in: moving)
    moving.addSubview(zoom)
    zoomMark.safeAreaRegions = []
    mount(zoomMark, in: zoom)
    let markSize = Tokens.PhotoOverlay.zoomMarkDiameter
    let markInset = (Tokens.Touch.touchLeast - markSize) / 2
    zoomMark.view.frame = CGRect(x: markInset, y: markInset, width: markSize, height: markSize)
    zoomMark.view.isUserInteractionEnabled = false
    let photoTap = UITapGestureRecognizer(target: self, action: #selector(photoTapped))
    photo.view.addGestureRecognizer(photoTap)
    let spacerTap = UITapGestureRecognizer(target: self, action: #selector(spacerTapped(_:)))
    spacerTap.cancelsTouchesInView = false
    paper.addGestureRecognizer(spacerTap)
    moving.layer.addSublayer(lowerShade)
    moving.layer.addSublayer(topShade)
    cancelButton.safeAreaRegions = []
    doneButton.safeAreaRegions = []
    mount(cancelButton, in: moving)
    mount(doneButton, in: moving)
    toast.safeAreaRegions = []
    mount(toast, in: moving)
    let reader = CameraRegionReader.RegionView(frame: view.bounds)
    reader.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    reader.isUserInteractionEnabled = false
    reader.receive = { [weak self] shapes in
      guard let self else { return }
      regions = shapes
      view.setNeedsLayout()
    }
    view.addSubview(reader)

    guideProbe.isUserInteractionEnabled = false
    guideProbe.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(guideProbe)
    NSLayoutConstraint.activate([
      guideProbe.topAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
      guideProbe.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      guideProbe.widthAnchor.constraint(equalToConstant: 1),
      guideProbe.heightAnchor.constraint(equalToConstant: 0),
    ])
    refresh()
  }

  /// Starts the entrance and restores the requested field focus when the card is visible.
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !ready else { return }
    ready = true
    travel.shown = true
    if !request.staticFixture {
      placeBeforeEntrance()
      if isWrittenCard {
        animateWrittenCard(opening: true)
      } else {
        UIView.animate(
          .easeOut(
            duration: fadesTravel
              ? SurfaceMotion.fadeSeconds : Tokens.Motion.DishCardMotion.openMs / 1000)
        ) {
          self.moving.transform = .identity
          self.moving.alpha = 1
          self.updateScrollAppearance()
        }
      }
    }
    if let field = request.initial.focus {
      focus(field == .name ? name : memo)
      if let selection = request.initial.selection, selection.lowerBound >= 0,
        selection.upperBound <= memo.text.utf16.count
      {
        memo.selectedRange = NSRange(selection)
      }
    }
    if request.scrollToEnd { scrollToBottom() }
    request.shown()
    if let problem = request.problem {
      Task { @MainActor [weak self] in self?.showProblem(problem) }
    }
  }

  /// Hides the first drawn frame, which UIKit commits before the entrance can start.
  private func placeBeforeEntrance() {
    moving.transform =
      fadesTravel ? .identity : CGAffineTransform(translationX: 0, y: view.bounds.height)
    moving.alpha = fadesTravel ? 0 : 1
    if isWrittenCard { setWrittenCardContentAlpha(0) }
  }

  private func setWrittenCardContentAlpha(_ alpha: CGFloat) {
    paper.alpha = alpha
    photoChoice.view.alpha = photoChoice.view.superview === moving ? alpha : 1
    stamps.view.alpha = stamps.view.superview === moving ? alpha : 1
  }

  /// Covers the original slip with paper before revealing the editable name.
  private func animateWrittenCard(
    opening: Bool, completion: (@MainActor @Sendable () -> Void)? = nil
  ) {
    UIView.animateKeyframes(withDuration: SurfaceMotion.fadeSeconds, delay: 0) {
      UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.5) {
        if opening { self.moving.alpha = 1 } else { self.setWrittenCardContentAlpha(0) }
      }
      UIView.addKeyframe(withRelativeStartTime: 0.5, relativeDuration: 0.5) {
        if opening { self.setWrittenCardContentAlpha(1) } else { self.moving.alpha = 0 }
      }
    } completion: { _ in
      Task { @MainActor in completion?() }
    }
  }

  /// Re-reads environment inputs while the text and the first responder remain in UIKit.
  func update(_ request: DishCardRequest, environment: DishCardEnvironment) {
    let removed = request.itemGone && !self.request.itemGone
    let returned = request.mealMemo != nil && self.request.itemGone && !request.itemGone
    let changed =
      appearance.colorScheme != environment.colorScheme
      || appearance.textSize != environment.textSize || appearance.grain != environment.grain
      || self.request.photo?.photoAbsent != request.photo?.photoAbsent
      || self.request.photo?.photoVersion != request.photo?.photoVersion
      || self.request.photoPicked != request.photoPicked
      || self.request.photoChoiceWait != request.photoChoiceWait
      || self.request.notice != request.notice
      || self.request.photo?.gallery.map(\.photoVersion)
        != request.photo?.gallery.map(\.photoVersion)
      || self.request.mealMemo?.photos != request.mealMemo?.photos
      || self.request.mealMemo?.title != request.mealMemo?.title
      || self.request.mealMemo?.place != request.mealMemo?.place
      || self.request.mealMemo?.placeKind != request.mealMemo?.placeKind
      || appearance.reduced != environment.reduced
      || appearance.scenePhase != environment.scenePhase
      || appearance.accountWindow !== environment.accountWindow
      || appearance.horizontal != environment.horizontal
      || appearance.vertical != environment.vertical
    let previousPhotoID = selectedPrint?.id
    appearance = environment
    self.request = request
    if selectedPrint?.id != previousPhotoID {
      selectedPhotoID = nil
      photograph = selectedPrint?.image
      brightPhoto = photograph.map(Self.brightTop) ?? false
    }
    if removed, isViewLoaded {
      markRemoved()
      return
    }
    if returned, let alert = mealGoneAlert, presentedViewController === alert {
      alert.dismiss(animated: false)
    }
    guard changed || returned, isViewLoaded else { return }
    refresh()
  }

  /// Reflows the paper when the window or keyboard changes size.
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    moving.bounds = view.bounds
    moving.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
    background.view.frame = moving.bounds
    let previousViewport = paper.bounds.size
    layoutPaper()
    if !ready, !request.staticFixture { placeBeforeEntrance() }
    if typingFields, travel.pulling == 0, previousViewport != paper.bounds.size {
      keepCaretInPaper()
    }
  }

  /// Measures the photo, editor, and controls in the current device posture.
  private func layoutPaper() {
    let size = moving.bounds.size
    guard size.width > 0, size.height > 0 else { return }
    let safe = view.safeAreaInsets
    let regular = appearance.horizontal == .regular && appearance.vertical == .regular
    let detected = regions.posture(size: size, regular: regular)
    // A UIKit modal can inherit the rail inset without reporting the rail as an occlusion.
    let hasRightRail = max(safe.right, view.window?.safeAreaInsets.right ?? 0) > 40
    let posture: CameraLayout.Posture =
      detected == .phone && hasRightRail ? (regular ? .innerSideways : .outer) : detected
    let isBook = posture == .innerSideways
    let hasBand = isBook || posture == .outer
    if book != isBook || band != hasBand {
      book = isBook
      band = hasBand
      refreshButtons()
      refreshStamps()
      setNeedsStatusBarAppearanceUpdate()
    }
    let division = regions.divisions.first
    let spread = RecordEditorSpread(size: size, regions: regions, book: isBook, rail: hasBand)
    let pageX = splitsWrittenCard ? 0 : spread.rightStart
    let pageWidth = max(1, splitsWrittenCard ? spread.leftWidth : spread.rightEdge - pageX)
    let photographWidth = spread.leftWidth
    let top = max(safe.top, hasBand ? RailPlace.pageTop : 0)
    navigationBottom = top + Tokens.Touch.buttonHeight

    let writing = typingFields || guideProbe.frame.minY < size.height - safe.bottom - 1
    let bottom = writing ? min(size.height - safe.bottom, guideProbe.frame.minY) : size.height
    if let meal = request.mealMemo {
      layoutMealMemo(
        meal, pageX: pageX, width: pageWidth, top: top, bottom: bottom,
        writing: writing, safeBottom: safe.bottom)
      layoutButtons(size: size, top: top)
      updateScrollAppearance()
      return
    }
    let margin = isBook ? Tokens.Space.space6 : Tokens.Layout.screenMargin
    let column = min(Tokens.Layout.controlMaxWidth, max(1, pageWidth - 2 * margin))
    let inset = (pageWidth - column) / 2
    let nameLine = name.lineHeight(at: appearance.textSize)
    let overName = Tokens.Space.space5
    let memoLine = memoLineHeight()
    let bodyScale = Tokens.Typography.body.scale(at: appearance.textSize)
    let memoLines: CGFloat =
      writing
      ? (size.height < 700 && bodyScale > 1.2 ? 2 : 3)
      : (isBook || (isWrittenCard && !offersPhoto) ? 3 : 2)
    let memoFloor = memoLine * memoLines
    let nameHeight = name.measuredHeight(width: column, lineHeight: nameLine)
    let memoHeight = max(memoFloor, memo.measuredHeight(width: column, lineHeight: memoLine))
    let overFeeling: CGFloat = 14
    let ruleTop = Tokens.Space.space2
    let ruleBottom = Tokens.Space.space2 + Tokens.Line.hairline
    let minimumWords = overName + nameLine + ruleTop + ruleBottom + memoFloor + overFeeling
    let extra = nameHeight - nameLine + memoHeight - memoFloor
    let squeeze = !writing && extra <= memoLine * 2.5 ? extra : 0
    let stampHeight = FeelingStamps.height(at: appearance.textSize)
    let foot =
      (splitsWrittenCard ? 0 : stampHeight)
      + max(safe.bottom, Tokens.Space.space2) + Tokens.Space.space2
    let fold =
      posture == .innerUpright ? division?.minY ?? size.height / 2 : size.height
    let maxPhoto = photographWidth / Tokens.Photo.photoCapture
    /// The place of the photo, also when the dish has none yet.
    let photoFoot =
      isBook
      ? size.height
      : max(0, min(maxPhoto, bottom - (writing ? 0 : foot) - minimumWords - squeeze, fold))
    let visiblePhoto = isWrittenCard ? 0 : photoFoot
    photoFrame = CGRect(x: 0, y: 0, width: photographWidth, height: visiblePhoto)
    photo.view.bounds = CGRect(origin: .zero, size: photoFrame.size)
    photo.view.center = CGPoint(x: photoFrame.midX, y: photoFrame.midY)
    photo.view.isHidden = isWrittenCard

    let start: CGFloat
    if isWrittenCard {
      start = band ? top : navigationBottom
    } else {
      start = isBook ? top : visiblePhoto
    }
    var y = start + overName
    photoChoice.view.isHidden = true
    if offersPhoto {
      let page: UIView = isBook ? moving : words
      if photoChoice.view.superview !== page { page.addSubview(photoChoice.view) }
      let foot =
        isBook ? (writing ? bottom - margin : size.height - max(safe.bottom, margin)) : photoFoot
      let height = foot - y
      if height >= DishCardPhotoChoice.leastHeight(at: appearance.textSize) {
        photoChoice.view.isHidden = false
        photoChoice.view.frame = CGRect(
          x: isBook ? margin : inset, y: y,
          width: isBook ? photographWidth - 2 * margin : column, height: height)
      }
      // Where the name is under a photo too, also while there is no room for the frame.
      if !isBook { y = max(start, photoFoot) + overName }
    }
    name.frame = CGRect(x: inset, y: y, width: column, height: nameHeight)
    y += nameHeight + ruleTop
    let hairline = 1 / (view.window?.screen.scale ?? 2)
    line.frame = CGRect(x: inset, y: y, width: column, height: Tokens.Line.hairline)
    y += ruleBottom
    memo.frame = CGRect(x: inset, y: y, width: column, height: memoHeight)
    y += memoHeight
    y += overFeeling
    if memoHeight - memoFloor > memoLine * 2.5 { y += Tokens.Space.space4 }
    if splitsWrittenCard {
      if stamps.view.superview !== moving {
        moving.insertSubview(stamps.view, belowSubview: cancelButton.view)
      }
      let width = max(1, spread.rightEdge - spread.rightStart)
      let controls = min(Tokens.Layout.controlMaxWidth, max(1, width - 2 * margin))
      stamps.view.frame = CGRect(
        x: spread.rightStart + (width - controls) / 2, y: top + overName,
        width: controls, height: stampHeight + hairline)
    } else {
      if stamps.view.superview !== words { words.addSubview(stamps.view) }
      stamps.view.frame = CGRect(x: inset, y: y, width: column, height: stampHeight + hairline)
    }
    let paperHeight = max(bottom, y + foot)
    words.frame = CGRect(x: 0, y: 0, width: pageWidth, height: paperHeight)
    paperCover.frame = CGRect(x: 0, y: start, width: pageWidth, height: paperHeight - start)
    grain.view.frame = paperCover.bounds
    paper.frame = CGRect(x: pageX, y: 0, width: pageWidth, height: bottom)
    paper.contentSize = words.bounds.size
    zoom.isHidden = request.itemGone || !hasZoomablePhoto || writing || visiblePhoto < 58
    thumbnails.view.isHidden = zoom.isHidden || photos.count < 2
    thumbnails.view.frame = CGRect(
      x: Tokens.Layout.screenMargin,
      y: visiblePhoto - RecordPhotoThumbs.side - Tokens.Space.space4 - (isBook ? safe.bottom : 0),
      width: RecordPhotoThumbs.width(for: photos.count), height: RecordPhotoThumbs.side)
    photoAgain.view.isHidden = !request.photoPicked || zoom.isHidden
    let again = photoAgain.sizeThatFits(in: CGSize(width: column, height: visiblePhoto))
    photoAgain.view.frame = CGRect(
      x: Tokens.Layout.screenMargin,
      y: visiblePhoto - again.height - Tokens.Space.space4 - (isBook ? safe.bottom : 0),
      width: again.width, height: again.height)
    let zoomTouch = Tokens.Touch.touchLeast
    zoom.frame = CGRect(
      x: max(0, photographWidth - zoomTouch),
      y: max(
        0,
        visiblePhoto - zoomTouch - (isBook ? safe.bottom : 0) - (isBook ? 0 : paper.contentOffset.y)
      ),
      width: zoomTouch, height: zoomTouch)
    topShade.frame = CGRect(x: pageX, y: 0, width: pageWidth, height: topShadeDepth)
    lowerShade.frame = CGRect(
      x: pageX, y: max(0, bottom - shadeDepth), width: pageWidth, height: shadeDepth)
    layoutButtons(size: size, top: top)
    overlay?.view.frame = moving.bounds
    updateScrollAppearance()
  }

  /// Lays out the memo's photo grid and its single keyboard-aware text column.
  private func layoutMealMemo(
    _ meal: MealMemoCardContent, pageX: CGFloat, width: CGFloat, top: CGFloat, bottom: CGFloat,
    writing: Bool, safeBottom: CGFloat
  ) {
    if book {
      background.view.frame = CGRect(x: pageX, y: 0, width: width, height: moving.bounds.height)
    }
    let gutter = Tokens.Layout.screenMargin
    let column = max(1, width - 2 * gutter)
    let grid = MealMemoPhotoGrid.Layout(count: meal.photos.count, width: width)
    let start = band ? top : top + Tokens.DaysLayout.mealNav
    photoFrame = CGRect(x: 0, y: start, width: width, height: grid.height)
    photo.view.frame = photoFrame
    var y = photoFrame.maxY
    let headingHeight = ceil(
      mealHeading.sizeThatFits(in: CGSize(width: column, height: .greatestFiniteMagnitude)).height)
    mealHeading.view.frame = CGRect(x: gutter, y: y, width: column, height: headingHeight)
    y += headingHeight + Tokens.Space.space2
    line.frame = CGRect(x: gutter, y: y, width: column, height: Tokens.Line.hairline)
    y += Tokens.Space.space2 + Tokens.Line.hairline
    let memoLine = memoLineHeight()
    let height = max(1, bottom)
    let padding = (writing ? 0 : safeBottom) + Tokens.Space.space4
    let textHeight = max(
      memoLine + Tokens.Space.space3, height - y - padding,
      memo.measuredHeight(width: column, lineHeight: memoLine))
    memo.frame = CGRect(x: gutter, y: y, width: column, height: textHeight)
    paper.frame = CGRect(x: pageX, y: 0, width: width, height: height)
    words.frame = CGRect(x: 0, y: 0, width: width, height: y + textHeight + padding)
    paper.contentSize = words.bounds.size
    paperCover.frame = CGRect(x: 0, y: 0, width: width, height: words.bounds.height)
    grain.view.frame = paperCover.bounds
    stamps.view.isHidden = true
    zoom.isHidden = true
    thumbnails.view.isHidden = true
    name.isHidden = true
    topShade.frame = CGRect(x: pageX, y: 0, width: width, height: topShadeDepth)
    lowerShade.frame = CGRect(x: pageX, y: height - shadeDepth, width: width, height: shadeDepth)
  }

  /// Positions both controls in the UIKit host with the shared safe-area and rail geometry.
  private func layoutButtons(size: CGSize, top: CGFloat) {
    let occlusions = regions.occlusions
    let cancel = RailPlace.center(
      in: size, placement: band ? .duo : .page(edge: .leading, safeTop: top),
      occlusions: occlusions)
    let done: CGPoint?
    if band {
      done = RailPlace.center(in: size, placement: .duo, occlusions: occlusions, row: 1)
    } else {
      done = RailPlace.center(
        in: size, placement: .page(edge: .trailing, safeTop: top), occlusions: occlusions)
    }
    placeButton(cancelButton.view, at: cancel)
    placeButton(doneButton.view, at: done)
    layoutToast(size: size, top: top)
  }

  /// Lies over the buttons with a close of its own, except beside the rail.
  private func layoutToast(size: CGSize, top: CGFloat) {
    toast.view.isHidden = request.notice == nil
    for button in [cancelButton, doneButton] {
      button.view.alpha = request.notice == nil || band ? 1 : 0
    }
    guard request.notice != nil else { return }
    let spread = RecordEditorSpread(size: size, regions: regions, book: book, rail: band)
    let page = spread.rightEdge - spread.rightStart
    let width = min(
      Tokens.Layout.controlMaxWidth, max(1, page - 2 * Tokens.Layout.screenMargin))
    let height = toast.sizeThatFits(in: CGSize(width: width, height: size.height)).height
    toast.view.frame = CGRect(
      x: spread.rightStart + (page - width) / 2, y: top + Tokens.Space.space2, width: width,
      height: height)
  }

  /// Sets the common round hit area or hides a control with no clear placement.
  private func placeButton(_ view: UIView, at center: CGPoint?) {
    view.isHidden = center == nil
    guard let center else { return }
    let diameter = Tokens.Touch.touchLeast
    view.frame = CGRect(
      x: center.x - diameter / 2, y: center.y - diameter / 2,
      width: diameter, height: diameter)
  }

  /// Redraws the current photo, place and memo fields.
  func refresh() {
    background.rootView = appearance.apply(PaperBackground())
    grain.rootView = appearance.apply(PaperBackground())
    zoomMark.rootView = appearance.apply(ZoomMark())
    if let meal = request.mealMemo {
      photo.rootView =
        request.itemGone
        ? appearance.apply(Color.surface) : appearance.apply(MealMemoPhotoGrid(meal: meal))
      mealHeading.rootView = appearance.apply(
        MealHeading(
          when: meal.title, place: meal.place, muted: meal.placeKind.isMuted,
          dateHeight: Tokens.Touch.touchLeast
        ).frame(maxWidth: .infinity, alignment: .leading))
    } else if request.itemGone {
      photo.rootView = appearance.apply(Color.surface)
    } else if isWrittenCard {
      photo.rootView = AnyView(EmptyView())
    } else if let print = selectedPrint {
      let shown = selectedPhotoID ?? photos.first?.id
      thumbnails.rootView = appearance.apply(
        RecordPhotoThumbs(
          photos: photos, selected: shown, identifierPrefix: "record.dish.photoThumb",
          select: { [weak self] index in self?.selectPhoto(index) },
          more: { [weak self] index in self?.openViewer(at: index) }))
      photo.rootView = appearance.apply(
        RecordMealImage(
          print: print,
          pixels: 2048, fit: true,
          onBitmap: { [weak self] image in
            guard let self, selectedPrint?.id == print.id,
              let image, photograph !== image
            else { return }
            photograph = image
            brightPhoto = Self.brightTop(image)
            setNeedsStatusBarAppearanceUpdate()
          }, seed: photograph, fillsFrame: true, explains: true
        ).id(print.id))
    }
    let choose: () -> Void = { [weak self] in self?.choosePhoto() }
    photoChoice.rootView =
      offersPhoto
      ? appearance.apply(
        DishCardPhotoChoice(
          wait: request.photoChoiceWait, freezesMotion: request.freezesMotion, choose: choose,
          readAgain: { [weak self] in self?.request.readPhotoAgain() }))
      : AnyView(EmptyView())
    toast.rootView =
      request.notice.map { notice in
        appearance.apply(
          TopToast(notice: notice) { [weak self] in self?.request.dismissNotice() })
      } ?? AnyView(EmptyView())
    photoAgain.rootView =
      request.photoPicked
      ? appearance.apply(
        WideButton(
          title: Text(.pickChange), kind: .photo, fitsTitle: true, singleLine: true,
          action: choose
        ).accessibilityIdentifier("record.dish.changePhoto"))
      : AnyView(EmptyView())
    refreshStamps()
    refreshButtons()
    let style = UITraitCollection(
      userInterfaceStyle: appearance.colorScheme == .dark ? .dark : .light)
    let paperColor = UIColor(resource: .paper).resolvedColor(with: style)
    topShade.colors = [
      paperColor.cgColor, paperColor.cgColor, paperColor.withAlphaComponent(0).cgColor,
    ]
    topShade.locations = [0, 0.86, 1]
    lowerShade.colors = [paperColor.withAlphaComponent(0).cgColor, paperColor.cgColor]
    line.backgroundColor = UIColor(resource: .inkPlaceholder)
    updateFieldStyle()
    setNeedsStatusBarAppearanceUpdate()
    view.setNeedsLayout()
  }

  private func refreshStamps() {
    let hasContentAbove = !splitsWrittenCard
    stamps.rootView = appearance.apply(
      FeelingStamps(
        feeling: draft.feeling,
        question: nil,
        pressBegan: { [weak self] _ in
          guard let self, acceptsCardInput else { return }
          stampStartedProtected = composing
          stampBegan = stampEpoch.duration(to: ContinuousClock().now)
          stampAnsweredAt = Int64(Date().timeIntervalSince1970 * 1000)
        },
        choose: { [weak self] value in self?.chooseFeeling(value) }
      )
      .overlay(alignment: .top) {
        if hasContentAbove { PaperRule() }
      })
  }

  /// Uses the same name normalization as the edit transaction to recognize an empty name.
  func canFinish(_ draft: DishCardDraft) -> Bool {
    guard request.photo?.photoAbsent == true else { return true }
    do {
      return try normalizeItemName(draft.name, unnamedLabel: String(localized: .dishUnnamed)) != nil
    } catch {
      return true
    }
  }

  /// Updates the control faces to reflect whether the draft has changes.
  func refreshButtons() {
    cancelButton.rootView = appearance.apply(
      RoundGlassButton(icon: .close) {
        [weak self] in self?.cancel()
      }.accessibilityIdentifier("record.dish.cancel"))
    #if INTERNAL && targetEnvironment(simulator)
      if let undoFixtureButton {
        doneButton.rootView = undoFixtureButton
        return
      }
    #endif
    doneButton.rootView = appearance.apply(
      RoundGlassButton(icon: .check, appearance: hasChanges && canFinish(draft) ? .filled : .normal)
      {
        [weak self] in self?.done()
      }
      .disabled(!canFinish(draft))
      .accessibilityIdentifier("record.dish.done"))
  }

  /// Records the accepted press and keeps its timestamp with the draft.
  private func chooseFeeling(_ value: DishFeeling?) {
    defer {
      stampStartedProtected = false
      stampAnsweredAt = nil
      stampBegan = nil
    }
    guard !stampStartedProtected, !composing, acceptsCardInput, travel.acceptsAction else { return }
    let end = stampEpoch.duration(to: ContinuousClock().now)
    let repeating = value != nil && value == draft.feeling
    guard stampRepeatGuard.accept(repeating: repeating, beganAt: stampBegan ?? end, endedAt: end)
    else { return }
    draft.feeling = repeating ? nil : value
    draft.feelingAnsweredAt = stampAnsweredAt ?? Int64(Date().timeIntervalSince1970 * 1000)
    reportDraft()
    refresh()
  }

  /// Hands over to the owner of the card, which gives the photo back in `request.photo`.
  private func choosePhoto() {
    guard !request.itemGone, acceptsCardInput, travel.acceptsAction, overlay == nil else { return }
    view.endEditing(true)
    request.choosePhoto?()
  }

  /// Dismisses the keyboard first or opens the photo at its current position.
  @objc private func photoTapped() {
    guard !request.itemGone, acceptsCardInput, travel.acceptsAction, overlay == nil else { return }
    if typingFields {
      view.endEditing(true)
      return
    }
    openViewer()
  }

  /// Changes the active photo and tells the owning window which version to prioritize.
  private func selectPhoto(_ index: Int) {
    guard acceptsCardInput, travel.acceptsAction, !typingFields,
      photos.indices.contains(index), selectedPrint?.id != photos[index].id
    else { return }
    let photo = photos[index]
    selectedPhotoID = photo.id
    request.photoChosen(photo.photoID)
    photograph = photo.image
    brightPhoto = photograph.map(Self.brightTop) ?? false
    refresh()
  }

  /// Opens the selected photo with the card's frame as the source for the transition.
  private func openViewer(at index: Int? = nil) {
    guard !request.itemGone, acceptsCardInput, travel.acceptsAction, !typingFields, overlay == nil
    else { return }
    if let index { selectPhoto(index) }
    // A photo still on its way opens too, and arrives in the viewer.
    guard hasZoomablePhoto, var print = selectedPrint
    else { return }
    showingViewer = true
    setNeedsStatusBarAppearanceUpdate()
    let seed = photograph
    print.gallery = photos
    print.gallerySelected = { [weak self] id in
      guard let self, let index = photos.firstIndex(where: { $0.id == id }) else { return }
      selectPhoto(index)
    }
    if let seed { print.image = seed }
    showOverlay(
      AnyView(
        RecordMealViewer(
          print: print, seed: seed, source: photoWindowFrame(),
          returnFrame: { [weak self] in self?.photoWindowFrame() },
          close: { [weak self] in self?.hideOverlay() })))
  }

  /// Makes the clear area of the paper above the fields respond like the photo.
  @objc private func spacerTapped(_ gesture: UITapGestureRecognizer) {
    guard !book, gesture.location(in: words).y < photoFrame.height else { return }
    photoTapped()
  }

  /// Provides the photo's live window coordinates for the viewer transition.
  private func photoWindowFrame() -> CGRect {
    photo.view.convert(photo.view.bounds, to: nil)
  }

  /// Mounts a viewer over the moving card.
  private func showOverlay(_ content: AnyView) {
    guard acceptsCardInput, overlay == nil else { return }
    let host = UIHostingController(rootView: appearance.apply(content))
    overlay = host
    mount(host, in: moving)
    host.view.frame = moving.bounds
  }

  /// Removes the hosted viewer and restores the card's status bar.
  private func hideOverlay() {
    guard let overlay else { return }
    overlay.willMove(toParent: nil)
    overlay.view.removeFromSuperview()
    overlay.removeFromParent()
    self.overlay = nil
    showingViewer = false
    setNeedsStatusBarAppearanceUpdate()
  }

  /// Updates the photo and navigation shading as the paper scrolls.
  func scrollViewDidScroll(_ scrollView: UIScrollView) { updateScrollAppearance() }

  /// Keeps the zoom mark attached to the moving photo during the paper scroll.
  private func updateScrollAppearance() {
    let scroll = max(0, paper.contentOffset.y)
    let factor =
      appearance.reduced || request.freezesMotion ? 1 : Tokens.Motion.DishCardMotion.photoTravel
    if request.mealMemo == nil {
      photo.view.transform = CGAffineTransform(translationX: 0, y: book ? 0 : -scroll * factor)
    }
    if !book {
      zoom.center.y = max(0, photoFrame.height - scroll - Tokens.Touch.touchLeast / 2)
      thumbnails.view.frame.origin.y =
        photoFrame.height - scroll - RecordPhotoThumbs.side - Tokens.Space.space4
      photoAgain.view.frame.origin.y =
        photoFrame.height - scroll - photoAgain.view.frame.height - Tokens.Space.space4
    }
    zoom.alpha = book || photoFrame.height - scroll > navigationBottom + 32 ? 1 : 0
    thumbnails.view.alpha = zoom.alpha
    photoAgain.view.alpha = zoom.alpha
    let overlap =
      request.mealMemo == nil ? scroll - max(0, photoFrame.height - navigationBottom) : scroll
    let cap = book || band ? 0 : min(1, max(0, overlap / 16))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    topShade.opacity = Float(cap)
    lowerShade.opacity = morePaperBelow ? 1 : 0
    CATransaction.commit()
    if covered != (cap > 0.5) {
      covered = cap > 0.5
      setNeedsStatusBarAppearanceUpdate()
    }
  }

  /// Follows a dismissal pull and applies the same close rules as the cancel action.
  @objc private func pulled(_ pan: UIPanGestureRecognizer) {
    guard acceptsCardInput else { return }
    let delta = pan.translation(in: view)
    switch pan.state {
    case .began:
      travel.beginCardPull(atTop: paper.contentOffset.y <= 1 && !hasSelection)
    case .changed:
      let offset = travel.moveCardPull(delta)
      if offset > 0 {
        if paper.contentOffset.y != 0 { paper.contentOffset.y = 0 }
        if !appearance.reduced { moving.transform = CGAffineTransform(translationX: 0, y: offset) }
      }
    case .ended, .cancelled, .failed:
      let velocity = pan.velocity(in: view).y
      let dismiss = travel.endCardPull(velocity: velocity, cancelled: pan.state != .ended)
      UIView.animate(.smooth(duration: Tokens.Motion.DishCardMotion.closeMs / 1000)) {
        self.moving.transform = .identity
      }
      if dismiss {
        if typingFields { view.endEditing(true) } else { cancel() }
      }
    default: break
    }
  }

  /// Reveals the end of the paper after the layout has settled.
  func scrollToBottom() {
    view.layoutIfNeeded()
    paper.setContentOffset(
      CGPoint(x: 0, y: max(0, paper.contentSize.height - paper.bounds.height)), animated: false)
  }

  /// Adds a child controller and makes its view transparent over the card.
  func mount(_ child: UIViewController, in parent: UIView) {
    addChild(child)
    parent.addSubview(child.view)
    child.view.backgroundColor = .clear
    child.didMove(toParent: self)
  }

  /// Asks before discarding a changed draft.
  private func cancel() {
    guard acceptsCardInput, overlay == nil, presentedViewController == nil else { return }
    if hasChanges {
      showProblem(.discard)
    } else {
      discardDraft()
    }
  }

  /// Discards the stored draft before closing or showing the recovery alert.
  private func discardDraft() {
    guard acceptsCardInput else { return }
    let changed = hasChanges
    setFinishing(true)
    Task {
      await draftWrites.flush()
      do {
        try await request.discard()
        close()
      } catch {
        if changed, !request.itemGone {
          completeFailure(.discardFailed)
        } else {
          close(keepsDraft: true)
        }
      }
    }
  }

  private var hasChanges: Bool {
    composing || request.photoPicked || currentDraft().hasEdits(comparedTo: original)
  }

  /// Waits for accepted input to settle before attempting to finish the edit.
  private func done() {
    guard acceptsCardInput, travel.acceptsAction, overlay == nil,
      !writingTools, !memo.isWritingToolsActive
    else {
      return
    }
    let pressedAt = RecordClock.milliseconds()
    for field in [name, memo] where field.markedTextRange != nil { field.unmarkText() }
    view.endEditing(true)
    guard !typingFields, !composing else { return }
    settleHistoryAndName()
    reportDraft()
    let current = draft
    guard canFinish(current) else { return }
    guard request.photoPicked || current.hasEdits(comparedTo: original) else {
      discardDraft()
      return
    }
    setFinishing(true)
    Task { [self] in
      await draftWrites.flush()
      switch await request.save(current, pressedAt) {
      case .saved:
        if request.itemGone, request.mealMemo == nil { completeFailure(.gone) } else { close() }
      case .failed: completeFailure(.failed)
      case .gone: completeFailure(.gone)
      case .tooLong: completeFailure(.tooLong)
      case .busy: completeFailure(.busy)
      }
    }
  }

  /// Suspends card interaction and input updates while the current write finishes.
  private func setFinishing(_ value: Bool) {
    finishing = value
    moving.isUserInteractionEnabled = acceptsCardInput
    name.isEditable = acceptsCardInput
    memo.isEditable = acceptsCardInput
    name.sharedUndo = acceptsCardInput ? fieldUndo : nil
    memo.sharedUndo = acceptsCardInput ? fieldUndo : nil
    if value {
      fieldUpdate?.cancel()
      caretUpdate?.cancel()
    }
  }

  /// Returns to editing or completes a pending external close after a failed save.
  private func completeFailure(_ problem: DishCardProblem) {
    if outsideCloseRequested {
      close()
    } else {
      setFinishing(false)
      showProblem(request.itemGone ? .gone : problem)
    }
  }

  /// Shows the gone state while retaining the words already entered.
  private func markRemoved() {
    hideOverlay()
    photograph = nil
    refresh()
    guard !finishing else { return }
    if let shown = presentedViewController {
      shown.dismiss(animated: false) { [weak self] in self?.showProblem(.gone) }
    } else {
      showProblem(.gone)
    }
  }

  /// Commits marked text and drains the existing draft queue without changing the presentation.
  func checkpointDraft() async {
    if isViewLoaded, !finishing, !isClosing {
      for field in [name, memo] where field.markedTextRange != nil { field.unmarkText() }
      settleHistoryAndName()
      reportDraft(force: true)
    }
    await draftWrites.flush()
    await waitForPersistence()
  }

  /// Waits for the write, ending before dismissal animations or a new confirmation.
  private func waitForPersistence() async {
    while finishing, !isClosing, !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(16))
    }
  }

  /// Captures the still-live input before moving the card out of its window.
  func parkAndClose(retainUnwritten: (() -> Void)? = nil) async -> Bool {
    await waitForPersistence()
    guard !Task.isCancelled else { return false }
    if !isClosing {
      guard isViewLoaded else { return false }
      for field in [name, memo] where field.markedTextRange != nil { field.unmarkText() }
      guard !composing else { return false }
      settleHistoryAndName()
      let snapshot = currentDraft()
      setFinishing(true)
      await draftWrites.flush()
      if let park = request.park, await !park(snapshot) {
        guard let retainUnwritten else {
          setFinishing(false)
          return false
        }
        retainUnwritten()
      }
      close()
    }
    if !dismissed {
      await withCheckedContinuation { dismissalWaiters.append($0) }
    }
    return true
  }

  /// Retires the card while preserving any edit it still owns.
  func closeFromOutside() {
    if request.park != nil {
      Task { _ = await parkAndClose() }
      return
    }
    guard !travel.isClosing, !outsideCloseRequested else { return }
    outsideCloseRequested = true
    guard !finishing else { return }
    if isViewLoaded {
      for field in [name, memo] where field.markedTextRange != nil { field.unmarkText() }
      settleHistoryAndName()
      reportDraft()
    }
    setFinishing(true)
    Task {
      await draftWrites.flush()
      close()
    }
  }

  /// Runs the exit transition once and returns ownership to the presenting window.
  private func close(keepsDraft: Bool = false) {
    guard !travel.isClosing else { return }
    travel.isClosing = true
    setFinishing(true)
    view.endEditing(true)
    let completed: @MainActor @Sendable () -> Void = { [self] in
      dismissed = true
      request.closed(request.id, keepsDraft)
      onDismiss(request.id)
      let waiters = dismissalWaiters
      dismissalWaiters.removeAll()
      for waiter in waiters { waiter.resume() }
    }
    let finish: @MainActor @Sendable () -> Void = { [self] in
      if let alert = presentedViewController {
        alert.dismiss(animated: false) {
          self.dismiss(animated: false, completion: completed)
        }
      } else {
        dismiss(animated: false, completion: completed)
      }
    }
    guard !request.staticFixture, viewIfLoaded?.window != nil else {
      finish()
      return
    }
    if isWrittenCard {
      animateWrittenCard(opening: false, completion: finish)
      return
    }
    UIView.animate(
      .easeOut(
        duration: fadesTravel
          ? SurfaceMotion.fadeSeconds : Tokens.Motion.DishCardMotion.closeMs / 1000)
    ) {
      if self.fadesTravel {
        self.moving.alpha = 0
      } else {
        self.moving.transform = CGAffineTransform(
          translationX: 0, y: self.view.bounds.height)
      }
    } completion: {
      finish()
    }
  }

  /// Presents the appropriate native alert and preserves the active field selection.
  private func showProblem(_ problem: DishCardProblem) {
    guard acceptsCardInput, presentedViewController == nil else { return }
    let field = [name, memo].first(where: \.isFirstResponder)
    let selection = field?.selectedRanges ?? []
    let words = request.mealMemo == nil ? currentDraft().words : currentDraft().memo
    let resume = { [weak field] in
      if let field, !field.isFirstResponder { field.becomeFirstResponder() }
      if field?.markedTextRange == nil { field?.selectedRanges = selection }
    }
    let discard: () -> Void = { [weak self] in self?.discardDraft() }
    let copyFailed: () -> Void = { [weak self] in self?.showProblem(problem) }
    let alert: UIAlertController
    switch problem {
    case .discard:
      alert = KeptWordsAlert.discard(resume: resume, discard: discard)
    case .failed:
      alert = KeptWordsAlert.failed(
        words: words, message: words.isEmpty ? .dishFailedNoteFeeling : .dishFailedNote,
        retry: { [weak self] in self?.done() }, copyFailed: copyFailed, close: discard)
    case .discardFailed:
      alert = KeptWordsAlert.discardFailed(resume: resume) { [weak self] in
        self?.close(keepsDraft: true)
      }
    case .busy, .draftUnreadable:
      alert = KeptWordsAlert.make(problem == .busy ? .dishEditingElsewhere : .dishDraftUnreadable)
      KeptWordsAlert.addAction(to: alert, .mealOk, style: .cancel, resume)
    case .gone:
      if request.mealMemo != nil {
        guard request.itemGone else { return }
        alert = KeptWordsAlert.make(.daysMemoGone, words.isEmpty ? nil : .daysMemoGoneNote)
        mealGoneAlert = alert
      } else {
        alert = KeptWordsAlert.make(.dishGone, words.isEmpty ? .dishGoneNoteFeeling : .dishGoneNote)
      }
      let closeGone: () -> Void = { [weak self] in
        guard let self, request.mealMemo == nil || request.itemGone else { return }
        discard()
      }
      KeptWordsAlert.addAction(to: alert, .dishGoneClose, style: .cancel, closeGone)
      if !words.isEmpty {
        KeptWordsAlert.addCopy(
          to: alert, .dishGoneCopy, words: words, preferred: true, failed: copyFailed,
          copied: closeGone)
      }
    case .tooLong:
      alert = KeptWordsAlert.tooLong(words: words, resume: resume)
    }
    present(alert, animated: !request.staticFixture)
  }

  /// Samples the top of the photo to choose a readable status-bar appearance.
  nonisolated static func brightTop(_ image: CGImage) -> Bool {
    let width = image.width / 3
    let height = max(1, Int(CGFloat(image.height) * 0.08))
    guard width > 0, let linear = CGColorSpace(name: CGColorSpace.linearSRGB) else { return false }
    var sum = 0.0
    for x in [0, image.width - width] {
      guard let sample = image.cropping(to: CGRect(x: x, y: 0, width: width, height: height)),
        let context = CGContext(
          data: nil, width: 16, height: 4, bitsPerComponent: 8, bytesPerRow: 64, space: linear,
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
        let data = context.data?.assumingMemoryBound(to: UInt8.self)
      else { return false }
      context.interpolationQuality = .high
      context.draw(sample, in: CGRect(x: 0, y: 0, width: 16, height: 4))
      for pixel in stride(from: 0, to: 256, by: 4) {
        sum +=
          0.2126 * Double(data[pixel]) + 0.7152 * Double(data[pixel + 1])
          + 0.0722 * Double(data[pixel + 2])
      }
    }
    return sum / (128 * 255) >= 0.18
  }
}
