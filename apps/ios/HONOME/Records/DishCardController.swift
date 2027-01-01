import HONOMECamera
import HONOMEDesign
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Owns the paper, keyboard guide and both typingFields fields for the life of the card.
final class DishCardController: UIViewController, UIScrollViewDelegate, UITextViewDelegate {
  private(set) var request: DishCardRequest
  private let onDismiss: (UUID) -> Void
  var appearance: DishCardEnvironment
  var draft: DishCardDraft
  var lastReported: DishCardDraft
  let original: DishCardDraft
  let fieldUndo = UndoManager()
  let name = DishCardTextView()
  let memo = DishCardTextView()
  let nameHint = UILabel()
  let memoHint = UILabel()
  let paper = UIScrollView()
  let words = UIView()
  private let paperCover = UIView()
  private let line = UIView()
  private let time = UILabel()
  private let mealPlace = UILabel()
  private let guideProbe = UIView()
  private let moving = UIView()
  private let photo = UIHostingController(rootView: AnyView(EmptyView()))
  private let thumbnails = UIHostingController(rootView: AnyView(EmptyView()))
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
  private var overlay: UIHostingController<AnyView>?
  private let zoom = UIButton(type: .system)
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
  var deferredReturn = false
  var historyDirection: DishTextEdit.History?
  var followingHistory = false
  var draftWrite: Task<Void, Never>?
  var pendingDraft: DishCardDraft?
  var fieldUpdate: Task<Void, Never>?
  var caretUpdate: Task<Void, Never>?
  private var fadesTravel: Bool { appearance.reduced || (book && request.mealMemo != nil) }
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
  var composing: Bool {
    name.markedTextRange != nil || memo.markedTextRange != nil || writingTools
      || memo.isWritingToolsActive
  }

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

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var preferredStatusBarStyle: UIStatusBarStyle {
    if band || covered || photograph == nil {
      return appearance.colorScheme == .dark ? .lightContent : .darkContent
    }
    return brightPhoto ? .darkContent : .lightContent
  }

  override var prefersStatusBarHidden: Bool { showingViewer }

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
    for piece in [time, name, memo, nameHint, memoHint, line, mealPlace] { words.addSubview(piece) }
    setupFields()
    mount(stamps, in: words)
    zoom.accessibilityIdentifier = "record.dish.zoom"
    let glyphSize = CGSize(width: 16, height: 16)
    let glyph = UIGraphicsImageRenderer(size: glyphSize).image { _ in
      UIImage(resource: .mealZoomGlyph).draw(in: CGRect(origin: .zero, size: glyphSize))
    }
    var zoomStyle = UIButton.Configuration.plain()
    zoomStyle.image = glyph.withRenderingMode(.alwaysTemplate)
    zoomStyle.baseForegroundColor = UIColor(resource: .ink)
    zoomStyle.contentInsets = .zero
    zoomStyle.background.backgroundColor = UIColor(resource: .paper).withAlphaComponent(0.88)
    zoomStyle.background.cornerRadius = 14
    zoomStyle.background.backgroundInsets = NSDirectionalEdgeInsets(
      top: 8, leading: 8, bottom: 8, trailing: 8)
    zoomStyle.background.strokeColor = UIColor.white.withAlphaComponent(0.7)
    zoomStyle.background.strokeWidth = 1
    zoom.configuration = zoomStyle
    zoom.addTarget(self, action: #selector(photoTapped), for: .touchUpInside)
    thumbnails.safeAreaRegions = []
    mount(thumbnails, in: moving)
    moving.addSubview(zoom)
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

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !ready else { return }
    ready = true
    travel.shown = true
    if !request.staticFixture {
      placeBeforeEntrance()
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
  }

  /// Re-reads environment inputs while the text and the first responder remain in UIKit.
  func update(_ request: DishCardRequest, environment: DishCardEnvironment) {
    let removed = request.itemGone && !self.request.itemGone
    let returned = request.mealMemo != nil && self.request.itemGone && !request.itemGone
    let changed =
      appearance.colorScheme != environment.colorScheme
      || appearance.textSize != environment.textSize || appearance.grain != environment.grain
      || self.request.photo?.photoVersion != request.photo?.photoVersion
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
    let division = regions.divisions.first
    let pageX = isBook ? (division?.maxX ?? size.width / 2 + 12) : 0
    let contentEdge = size.width - (hasBand ? RecordMealBandLayout.railWidth : 0)
    let pageWidth = max(1, contentEdge - pageX)
    let photographWidth = isBook ? (division?.minX ?? size.width / 2 - 12) : pageWidth
    let top = max(safe.top, hasBand ? RecordMealBandLayout.pageTop : 0)
    navigationBottom = top + 52
    if book != isBook || band != hasBand {
      book = isBook
      band = hasBand
      refreshButtons()
      setNeedsStatusBarAppearanceUpdate()
    }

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
    let margin = isBook ? 24.0 : Tokens.Layout.screenMargin
    let column = min(Tokens.Layout.controlMaxWidth, max(1, pageWidth - 2 * margin))
    let inset = (pageWidth - column) / 2
    let nameLine = lineHeight(Tokens.Typography.nameField)
    let overName = Tokens.Space.space5
    let memoLine = lineHeight(Tokens.Typography.body)
    let bodyScale = Tokens.Typography.body.scale(at: appearance.textSize)
    let memoLines: CGFloat =
      writing ? (size.height < 700 && bodyScale > 1.2 ? 2 : 3) : (isBook ? 3 : 2)
    let memoFloor = memoLine * memoLines
    let nameHeight = fieldHeight(name, width: column, lineHeight: nameLine)
    let memoHeight = max(memoFloor, fieldHeight(memo, width: column, lineHeight: memoLine))
    let overFeeling: CGFloat = 14
    let minimumWords = overName + nameLine + 8 + 9 + memoFloor + overFeeling
    let extra = nameHeight - nameLine + memoHeight - memoFloor
    let squeeze = !writing && extra <= memoLine * 2.5 ? extra : 0
    let stampHeight = FeelingStamps.height(at: appearance.textSize)
    let foot = stampHeight + max(safe.bottom, 8) + 8
    let fold = posture == .innerUpright ? division?.minY ?? size.height / 2 : size.height
    let maxPhoto = photographWidth / Tokens.Photo.photoCapture
    let visiblePhoto =
      isBook
      ? size.height
      : max(0, min(maxPhoto, bottom - (writing ? 0 : foot) - minimumWords - squeeze, fold))
    photoFrame = CGRect(x: 0, y: 0, width: photographWidth, height: visiblePhoto)
    photo.view.bounds = CGRect(origin: .zero, size: photoFrame.size)
    photo.view.center = CGPoint(x: photoFrame.midX, y: photoFrame.midY)

    let start = isBook ? top : visiblePhoto
    var y = start + overName
    name.frame = CGRect(x: inset, y: y, width: column, height: nameHeight)
    nameHint.frame = CGRect(x: inset, y: y, width: column, height: nameLine)
    y += nameHeight + 8
    let hairline = 1 / (view.window?.screen.scale ?? 2)
    line.frame = CGRect(x: inset, y: y, width: column, height: Tokens.Line.hairline)
    y += 9
    memo.frame = CGRect(x: inset, y: y, width: column, height: memoHeight)
    memoHint.frame = CGRect(x: inset, y: y, width: column, height: memoLine)
    y += memoHeight
    y += overFeeling
    if memoHeight - memoFloor > memoLine * 2.5 { y += Tokens.Space.space4 }
    stamps.view.frame = CGRect(
      x: inset, y: y, width: column, height: stampHeight + hairline)
    let paperHeight = max(bottom, y + foot)
    words.frame = CGRect(x: 0, y: 0, width: pageWidth, height: paperHeight)
    paperCover.frame = CGRect(x: 0, y: start, width: pageWidth, height: paperHeight - start)
    grain.view.frame = paperCover.bounds
    paper.frame = CGRect(x: pageX, y: 0, width: pageWidth, height: bottom)
    paper.contentSize = words.bounds.size
    zoom.isHidden = request.itemGone || writing || visiblePhoto < 58
    thumbnails.view.isHidden = zoom.isHidden || photos.count < 2
    thumbnails.view.frame = CGRect(
      x: Tokens.Layout.screenMargin,
      y: visiblePhoto - RecordPhotoThumbs.side - Tokens.Space.space4 - (isBook ? safe.bottom : 0),
      width: RecordPhotoThumbs.width(for: photos.count), height: RecordPhotoThumbs.side)
    zoom.frame = CGRect(
      x: max(0, photographWidth - 44),
      y: max(
        0, visiblePhoto - 44 - (isBook ? safe.bottom : 0) - (isBook ? 0 : paper.contentOffset.y)),
      width: 44, height: 44)
    topShade.frame = CGRect(x: pageX, y: 0, width: pageWidth, height: topShadeDepth)
    lowerShade.frame = CGRect(
      x: pageX, y: max(0, bottom - shadeDepth), width: pageWidth, height: shadeDepth)
    layoutButtons(size: size, top: top)
    overlay?.view.frame = moving.bounds
    updateScrollAppearance()
  }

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
    time.frame = CGRect(x: gutter, y: y, width: column, height: 44)
    y += 44
    let placeHeight = max(
      lineHeight(Tokens.Typography.title),
      ceil(mealPlace.sizeThatFits(CGSize(width: column, height: .greatestFiniteMagnitude)).height))
    mealPlace.frame = CGRect(x: gutter, y: y, width: column, height: placeHeight)
    y += placeHeight + 8
    line.frame = CGRect(x: gutter, y: y, width: column, height: Tokens.Line.hairline)
    y += 9
    let memoLine = lineHeight(Tokens.Typography.body)
    let height = max(1, bottom)
    let padding = (writing ? 0 : safeBottom) + Tokens.Space.space4
    let textHeight = max(
      memoLine + Tokens.Space.space3, height - y - padding,
      fieldHeight(memo, width: column, lineHeight: memoLine))
    memo.frame = CGRect(x: gutter, y: y, width: column, height: textHeight)
    memoHint.frame = CGRect(x: gutter, y: y, width: column, height: memoLine)
    paper.frame = CGRect(x: pageX, y: 0, width: width, height: height)
    words.frame = CGRect(x: 0, y: 0, width: width, height: y + textHeight + padding)
    paper.contentSize = words.bounds.size
    paperCover.frame = CGRect(x: 0, y: 0, width: width, height: words.bounds.height)
    grain.view.frame = paperCover.bounds
    stamps.view.isHidden = true
    zoom.isHidden = true
    thumbnails.view.isHidden = true
    name.isHidden = true
    nameHint.isHidden = true
    topShade.frame = CGRect(x: pageX, y: 0, width: width, height: topShadeDepth)
    lowerShade.frame = CGRect(x: pageX, y: height - shadeDepth, width: width, height: shadeDepth)
  }

  private func layoutButtons(size: CGSize, top: CGFloat) {
    let height = RecordMealBandLayout.closeSize
    // Centered on the line of the clock over them.
    let width = RecordMealBandLayout.closeSize
    let cancelX = band ? size.width - RecordMealBandLayout.railCenter - width / 2 : 16
    let doneX = band ? cancelX : size.width - 16 - width
    let y =
      band
      ? RecordMealBandLayout.controlTop(in: size, occlusions: regions.occlusions) : top + 4
    cancelButton.view.frame = CGRect(x: cancelX, y: y, width: width, height: height)
    doneButton.view.frame = CGRect(x: doneX, y: band ? y + 56 : y, width: width, height: height)
  }

  /// Redraws the current photo, place and memo fields.
  func refresh() {
    background.rootView = appearance.apply(PaperBackground())
    grain.rootView = appearance.apply(PaperBackground())
    if let meal = request.mealMemo {
      photo.rootView =
        request.itemGone
        ? appearance.apply(Color.surface) : appearance.apply(MealMemoPhotoGrid(meal: meal))
      mealPlace.text = meal.place
      mealPlace.font = fieldFont(Tokens.Typography.title)
      mealPlace.textColor = UIColor(meal.placeKind.isMuted ? Color.inkPlaceholder : Color.ink)
      mealPlace.numberOfLines = 0
    } else if request.itemGone {
      photo.rootView = appearance.apply(Color.surface)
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
          }, seed: photograph, fillsFrame: true
        ).id(print.id))
    }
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
      .overlay(alignment: .top) { Rectangle().fill(.rule).frame(height: Tokens.Line.hairline) })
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
    time.text = request.mealMemo?.title
    time.isHidden = request.mealMemo == nil
    time.font = fieldFont(Tokens.Typography.footnote)
    time.textColor = UIColor(resource: .inkSecondary)
    updateFieldStyle()
    setNeedsStatusBarAppearanceUpdate()
    view.setNeedsLayout()
  }

  func refreshButtons() {
    cancelButton.rootView = appearance.apply(
      DishCardButton(icon: Image(.cameraCloseGlyph)) {
        [weak self] in self?.cancel()
      }.accessibilityIdentifier("record.dish.cancel"))
    #if INTERNAL && targetEnvironment(simulator)
      if RecordTestStorage.id != nil,
        ProcessInfo.processInfo.arguments.contains("-record-test-dish-undo")
      {
        doneButton.rootView = appearance.apply(
          DishCardButton(icon: Image(systemName: "arrow.uturn.backward"), filled: true) {
            [weak self] in
            guard let self else { return }
            if fieldUndo.canUndo {
              fieldUndo.undo()
            } else {
              _ = textView(
                name, shouldChangeTextInRanges: [NSValue(range: .init(location: 0, length: 0))],
                replacementText: "undo fixture\nmemo fixture")
            }
          }.accessibilityIdentifier("tests.dish.undo"))
        return
      }
    #endif
    doneButton.rootView = appearance.apply(
      DishCardButton(icon: Image(systemName: "checkmark"), size: 16, filled: hasChanges) {
        [weak self] in self?.done()
      }.accessibilityIdentifier("record.dish.done"))
  }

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

  @objc private func photoTapped() {
    guard !request.itemGone, acceptsCardInput, travel.acceptsAction, overlay == nil else { return }
    if typingFields {
      view.endEditing(true)
      return
    }
    openViewer()
  }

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

  private func openViewer(at index: Int? = nil) {
    guard !request.itemGone, acceptsCardInput, travel.acceptsAction, !typingFields, overlay == nil
    else { return }
    if let index { selectPhoto(index) }
    // A photo still on its way opens too, and arrives in the viewer.
    guard var print = selectedPrint, print.image != nil || print.photoID != nil || photograph != nil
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

  @objc private func spacerTapped(_ gesture: UITapGestureRecognizer) {
    guard !book, gesture.location(in: words).y < photoFrame.height else { return }
    photoTapped()
  }

  private func photoWindowFrame() -> CGRect {
    photo.view.convert(photo.view.bounds, to: nil)
  }

  private func showOverlay(_ content: AnyView) {
    guard acceptsCardInput, overlay == nil else { return }
    let host = UIHostingController(rootView: appearance.apply(content))
    overlay = host
    mount(host, in: moving)
    host.view.frame = moving.bounds
  }

  private func hideOverlay() {
    guard let overlay else { return }
    overlay.willMove(toParent: nil)
    overlay.view.removeFromSuperview()
    overlay.removeFromParent()
    self.overlay = nil
    showingViewer = false
    setNeedsStatusBarAppearanceUpdate()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) { updateScrollAppearance() }

  private func updateScrollAppearance() {
    let scroll = max(0, paper.contentOffset.y)
    let factor =
      appearance.reduced || request.freezesMotion ? 1 : Tokens.Motion.DishCardMotion.photoTravel
    if request.mealMemo == nil {
      photo.view.transform = CGAffineTransform(translationX: 0, y: book ? 0 : -scroll * factor)
    }
    if !book {
      zoom.center.y = max(0, photoFrame.height - scroll - 22)
      thumbnails.view.frame.origin.y =
        photoFrame.height - scroll - RecordPhotoThumbs.side - Tokens.Space.space4
    }
    zoom.alpha = book || photoFrame.height - scroll > navigationBottom + 32 ? 1 : 0
    thumbnails.view.alpha = zoom.alpha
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

  func scrollToBottom() {
    view.layoutIfNeeded()
    paper.setContentOffset(
      CGPoint(x: 0, y: max(0, paper.contentSize.height - paper.bounds.height)), animated: false)
  }

  func mount(_ child: UIViewController, in parent: UIView) {
    addChild(child)
    parent.addSubview(child.view)
    child.view.backgroundColor = .clear
    child.didMove(toParent: self)
  }

  private func cancel() {
    guard acceptsCardInput, overlay == nil, presentedViewController == nil else { return }
    if hasChanges {
      showProblem(.discard)
    } else {
      discardDraft()
    }
  }

  private func discardDraft() {
    guard acceptsCardInput else { return }
    let changed = hasChanges
    setFinishing(true)
    Task {
      await draftWrite?.value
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

  private var hasChanges: Bool { composing || currentDraft().hasEdits(comparedTo: original) }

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
    guard current.hasEdits(comparedTo: original) else {
      discardDraft()
      return
    }
    setFinishing(true)
    Task { [self] in
      await draftWrite?.value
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

  private func completeFailure(_ problem: DishCardProblem) {
    if outsideCloseRequested {
      close()
    } else {
      setFinishing(false)
      showProblem(request.itemGone ? .gone : problem)
    }
  }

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
    await draftWrite?.value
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
      await draftWrite?.value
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
      await draftWrite?.value
      close()
    }
  }

  private func close(keepsDraft: Bool = false) {
    guard !travel.isClosing else { return }
    travel.isClosing = true
    setFinishing(true)
    view.endEditing(true)
    let completed = { [self] in
      dismissed = true
      request.closed(request.id, keepsDraft)
      onDismiss(request.id)
      let waiters = dismissalWaiters
      dismissalWaiters.removeAll()
      for waiter in waiters { waiter.resume() }
    }
    let finish = { [self] in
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

  private func showProblem(_ problem: DishCardProblem) {
    guard acceptsCardInput, presentedViewController == nil else { return }
    let field = [name, memo].first(where: \.isFirstResponder)
    let selection = field?.selectedRanges ?? []
    let words = request.mealMemo == nil ? currentDraft().words : currentDraft().memo
    let resources: (LocalizedStringResource, LocalizedStringResource?)
    switch problem {
    case .discard: resources = (.dishDiscardAsk, .dishDiscardNote)
    case .discardFailed: resources = (.dishDiscardFailed, .dishDiscardFailedNote)
    case .failed:
      resources = (.dishFailed, words.isEmpty ? .dishFailedNoteFeeling : .dishFailedNote)
    case .gone:
      resources =
        request.mealMemo != nil
        ? (.daysMemoGone, words.isEmpty ? nil : .daysMemoGoneNote)
        : (.dishGone, words.isEmpty ? .dishGoneNoteFeeling : .dishGoneNote)
    case .tooLong: resources = (.dishTextTooLong, nil)
    case .busy: resources = (.dishEditingElsewhere, nil)
    case .draftUnreadable: resources = (.dishDraftUnreadable, nil)
    }
    let alert = UIAlertController(
      title: String(localized: resources.0), message: resources.1.map { String(localized: $0) },
      preferredStyle: .alert)
    func action(
      _ label: LocalizedStringResource, _ style: UIAlertAction.Style = .default,
      preferred: Bool = false, _ run: @escaping () -> Void
    ) {
      let button = UIAlertAction(title: String(localized: label), style: style) { [weak alert] _ in
        // UIKit dismisses the alert on selection. Run follow-up presentations after that transition.
        if let transition = alert?.transitionCoordinator,
          transition.animate(alongsideTransition: nil, completion: { _ in run() })
        {
          return
        }
        Task { @MainActor in run() }
      }
      alert.addAction(button)
      if preferred { alert.preferredAction = button }
    }
    let resume = { [weak field] in
      if let field, !field.isFirstResponder { field.becomeFirstResponder() }
      if field?.markedTextRange == nil { field?.selectedRanges = selection }
    }
    let copy = {
      UIPasteboard.general.setItems(
        [[UTType.utf8PlainText.identifier: words]], options: [.localOnly: true])
    }
    let discard: () -> Void = { [weak self] in self?.discardDraft() }
    switch problem {
    case .discard:
      action(.dishDiscardNo, .cancel, resume)
      action(.dishDiscardYes, .destructive, discard)
    case .failed:
      action(.dishFailedAgain, preferred: true) { [weak self] in self?.done() }
      if !words.isEmpty {
        action(.dishFailedCopy) {
          copy()
          discard()
        }
      }
      action(.dishFailedClose, .destructive, discard)
    case .discardFailed:
      action(.dishDiscardFailedClose) { [weak self] in self?.close(keepsDraft: true) }
      action(.dishDiscardNo, .cancel, resume)
    case .busy, .draftUnreadable:
      action(.mealOk, .cancel, resume)
    case .gone:
      if request.mealMemo != nil {
        guard request.itemGone else { return }
        mealGoneAlert = alert
      }
      let closeGone: () -> Void = { [weak self] in
        guard let self, request.mealMemo == nil || request.itemGone else { return }
        discard()
      }
      action(.dishGoneClose, .cancel, closeGone)
      if !words.isEmpty {
        action(.dishGoneCopy, preferred: true) {
          copy()
          closeGone()
        }
      }
    case .tooLong:
      action(.dishDiscardNo, .cancel, resume)
      action(.dishCopyAll, preferred: true) {
        copy()
        resume()
      }
    }
    present(alert, animated: !request.staticFixture)
  }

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
