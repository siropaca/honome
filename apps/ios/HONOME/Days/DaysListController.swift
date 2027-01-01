import HONOMEDesign
import HONOMEShell
import SwiftUI

/// A flat collection of dates and meal trays. All vertical positions are known before cells exist.
final class DaysListController: UIViewController, UICollectionViewDataSource,
  UICollectionViewDelegate
{
  private enum Row: Equatable {
    case header
    case notice(LocalizedStringResource)
    case syncNotice(RecordSyncPresentation.Notice)
    case listDelay(RecordSyncPresentation.Cause)
    case loading
    case date(DaysDate)
    case meal(DaysMeal)
    var key: String {
      switch self {
      case .header: "header"
      case .loading: "loading"
      case .notice(let notice): "notice-" + notice.key
      case .syncNotice: "sync-notice"
      case .listDelay: "list-delay"
      case .date(let day): "day-" + day.id
      case .meal(let meal): "meal-" + meal.id
      }
    }
  }

  private let flow = DaysRowsLayout()
  lazy var list = UICollectionView(frame: .zero, collectionViewLayout: flow)
  private let paper = UIHostingController(rootView: PaperBackground())
  private let accessoryPaper = DaysAccessoryPaper()
  private let datePaper = UIHostingController(rootView: AnyView(EmptyView()))
  private lazy var headerSettings = UIHostingController(
    rootView: DaysSettingsButton { [weak self] in self?.settings?() })
  private let thumb = UIHostingController(rootView: AnyView(EmptyView()))
  private let ticks = UIHostingController(rootView: AnyView(EmptyView()))
  private let thumbGesture = DaysThumbGesture()
  private var months = DaysMonthScale([])
  private var monthIndex = 0
  private var thumbVisible = false
  private var drawnThumb: (month: String, held: Bool)?
  private var grip: CGPoint?
  private var gripSlot: CGFloat = 0
  private var gripScaleOffset: CGFloat = 0
  private var gripMonth: String?
  private var finger: CGPoint?
  private var edgeOffset: CGFloat = 0
  private var scaleOffset: CGFloat = 0
  private var lastScroll: (position: CGFloat, time: TimeInterval)?
  private var hideThumb: Task<Void, Never>?
  private var autoscroll: Task<Void, Never>?
  private var positioning = false
  private var scrollingToStart = false
  #if INTERNAL
    private var benchmarkScrolling = false
  #endif
  private let note = UIHostingController(rootView: DaysStartNote())
  private var rows: [Row] = []
  private var offsets: [CGFloat] = []
  private var dates: [(day: DaysDate, row: Int)] = []
  private var undatedStart: Int?
  private var mealRows: [String: Int] = [:]
  private var mealIndices: [Int] = []
  private var dateRows: [String: Int] = [:]
  private var anchors: [String: DaysTray.Anchor] = [:]
  private var layoutWidth: CGFloat = 0
  private var layoutTop: CGFloat = 0
  private var settingsAnchor: CGPoint?
  private var layoutBottom: CGFloat = 0
  private var extraBottom: CGFloat = 0
  private var textSize: DynamicTypeSize = .large
  private var pinned: String?
  private var initiallyPlaced = false
  private var updates = DaysListUpdates<DaysContent>()
  var syncNoticeAction: ((RecordSyncPresentation.Notice.Destination) -> Void)?
  var syncSignInAvailable = false
  private var content = DaysContent.unavailable

  var image: DaysImage = { _, _ in nil }
  var load: DaysPhotoLoader?
  var appearances: [String: DaysPhoto] = [:] {
    didSet {
      guard oldValue != appearances, isViewLoaded else { return }
      for case let tray as DaysTray in list.visibleCells { tray.updatePhotos(appearances) }
    }
  }
  private weak var appearanceSource: DaysLive?

  func setAppearanceSource(_ source: DaysLive?, fallback: [String: DaysPhoto]) {
    guard let source else {
      appearanceSource = nil
      appearances = fallback
      return
    }
    guard appearanceSource !== source else { return }
    appearanceSource = source
    observeAppearances(from: source)
  }

  private func observeAppearances(from source: DaysLive) {
    withObservationTracking {
      appearances = source.appearances
    } onChange: { [weak self, weak source] in
      Task { @MainActor in
        guard let self, let source, self.appearanceSource === source else { return }
        self.observeAppearances(from: source)
      }
    }
  }

  var viewportChanged: (DaysViewport) -> Void = { _ in }
  var monthJumped: () -> Void = {}
  private var lastViewport = DaysViewport()
  private var viewportTask: Task<Void, Never>?
  private var movingFast = false
  private var direction: CGFloat = 1
  var settings: (() -> Void)? {
    didSet {
      if (oldValue == nil) != (settings == nil), isViewLoaded { layoutSettings() }
    }
  }
  var open: (DaysMeal, DaysDish?, UIView?) -> Void = { _, _, _ in }
  var book = false
  var showsGrain = true
  var settingsInBand = false {
    didSet {
      if oldValue != settingsInBand { viewIfLoaded?.setNeedsLayout() }
    }
  }
  var settingsStays = false {
    didSet {
      if oldValue != settingsStays { viewIfLoaded?.setNeedsLayout() }
    }
  }
  var accessoryAdd: CGPoint?
  var accessoryTop: CGFloat? {
    didSet { if oldValue != accessoryTop { viewIfLoaded?.setNeedsLayout() } }
  }
  var interactionsEnabled = true {
    didSet {
      guard isViewLoaded, oldValue != interactionsEnabled else { return }
      list.isUserInteractionEnabled = interactionsEnabled
      thumbGesture.isEnabled = interactionsEnabled
      headerSettings.view.isUserInteractionEnabled = interactionsEnabled
      layoutThumb()
    }
  }

  @objc private func reloadVisiblePhotos() {
    guard viewIfLoaded?.window != nil else { return }
    for case let tray as DaysTray in list.visibleCells {
      tray.resumeVisiblePhotos(reloading: true)
    }
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    NotificationCenter.default.addObserver(
      self, selector: #selector(reloadVisiblePhotos),
      name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    view.clipsToBounds = true
    install(paper)
    view.addSubview(list)
    view.addSubview(accessoryPaper)
    install(headerSettings)
    install(datePaper)
    install(note)
    install(ticks)
    install(thumb)
    ticks.view.isUserInteractionEnabled = false
    thumb.view.isUserInteractionEnabled = false
    thumb.view.isHidden = true
    thumbGesture.canBegin = { [weak self] point in self?.canHold(at: point) == true }
    thumbGesture.stoppedMomentum = { [weak self] in self?.list.isDecelerating == true }
    thumbGesture.held = { [weak self] in self?.hold(at: $0) }
    thumbGesture.moved = { [weak self] in self?.moveHold(to: $0) }
    thumbGesture.released = { [weak self] in self?.releaseHold() }
    thumbGesture.missedTap = { [weak self] in self?.openPhoto(at: $0) }
    view.addGestureRecognizer(thumbGesture)
    list.panGestureRecognizer.require(toFail: thumbGesture)
    list.backgroundColor = .clear
    list.showsVerticalScrollIndicator = false
    list.isPrefetchingEnabled = false
    list.contentInsetAdjustmentBehavior = .never
    list.bottomEdgeEffect.style = .soft
    setContentScrollView(list, for: .bottom)
    list.dataSource = self
    list.delegate = self
    list.register(DaysListRowCell.self, forCellWithReuseIdentifier: "row")
    list.register(DaysTray.self, forCellWithReuseIdentifier: "meal")
    list.accessibilityIdentifier = "days.list"
    datePaper.view.isUserInteractionEnabled = false
    note.view.isUserInteractionEnabled = false
    datePaper.view.isHidden = true
    note.view.isHidden = true
    headerSettings.view.isHidden = true
    headerSettings.view.isUserInteractionEnabled = interactionsEnabled
    list.isUserInteractionEnabled = interactionsEnabled
    thumbGesture.isEnabled = interactionsEnabled
  }

  private func install<Content: View>(_ host: UIHostingController<Content>) {
    host.view.backgroundColor = .clear
    host.safeAreaRegions = []
    addChild(host)
    view.addSubview(host.view)
    host.didMove(toParent: self)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    paper.view.frame = view.bounds
    list.frame = view.bounds
    accessoryPaper.place(accessoryTop: content.state == .records ? accessoryTop : nil)
    let safe = view.safeAreaInsets
    let top = max(safe.top, settingsInBand ? RecordMealBandLayout.pageTop : 0)
    let bottom = list.bounds.height - view.accessoryBoundary(accessoryTop)
    let size = min(
      DynamicTypeSize(traitCollection.preferredContentSizeCategory) ?? .large, .xxxLarge)
    if layoutWidth != list.bounds.width || size != textSize {
      let previous = captureAnchor()
      layoutWidth = list.bounds.width
      layoutTop = top
      layoutBottom = bottom
      textSize = size
      rebuild(around: previous, reconfigureVisibleGeometry: true)
    } else if layoutBottom != bottom || layoutTop != top {
      let oldPosition = position
      let topChanged = layoutTop != top
      layoutTop = top
      layoutBottom = bottom
      updateInsets()
      if topChanged, !scrollingToStart { setPosition(oldPosition) }
    }
    if !initiallyPlaced, layoutWidth > 0, content.state != .unavailable {
      initiallyPlaced = true
      if let id = content.start.dayID { jump(to: id) }
      thumbVisible = content.start.thumb != nil
    }
    updatePinnedDate()
    updateSettingsAnchor()
    layoutSettings()
    layoutThumb()
    note.view.frame = CGRect(
      x: 0, y: view.accessoryBoundary(accessoryTop) - 149, width: layoutWidth,
      height: 145)
    note.view.isHidden = content.state != .empty || book
    let tip = accessoryAdd.map { note.view.convert($0, from: nil) }
    if note.rootView.tip != tip { note.rootView = DaysStartNote(tip: tip) }
    scheduleViewport()
  }

  /// Resolves the resting position once per layout, before the scroll translates the header.
  private func updateSettingsAnchor() {
    let bounds = list.convert(list.bounds, to: view)
    let regions = RailPlace.occlusions(in: view).map {
      $0.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }
    settingsAnchor = RailPlace.center(
      in: bounds.size, placement: .page(edge: .trailing, safeTop: layoutTop),
      occlusions: regions
    ).map { CGPoint(x: bounds.minX + $0.x, y: bounds.minY + $0.y) }
  }

  /// Moves the window's settings control with the header, across collection cell reloads. On the
  /// iPhone Duo held open upright it stays where the header first had it.
  private func layoutSettings() {
    let side = Tokens.Touch.touchLeast
    if let center = settingsAnchor, !settingsInBand, settings != nil {
      let scrollOffset = settingsStays ? 0 : -list.contentOffset.y - layoutTop
      let frame = CGRect(
        x: center.x - side / 2,
        y: center.y - side / 2 + scrollOffset,
        width: side, height: side)
      headerSettings.view.isHidden = frame.maxY <= 0
      if headerSettings.view.frame != frame { headerSettings.view.frame = frame }
    } else {
      headerSettings.view.isHidden = true
    }
    // The strip of the date slides over a button that leaves with the header, and under one that
    // stays.
    if let button = headerSettings.view, let strip = datePaper.view,
      let above = view.subviews.firstIndex(of: button),
      let below = view.subviews.firstIndex(of: strip), (above > below) != settingsStays
    {
      if settingsStays {
        view.insertSubview(button, aboveSubview: strip)
      } else {
        view.insertSubview(button, belowSubview: strip)
      }
    }
  }

  func update(_ next: DaysContent) {
    let next = next.forList()
    switch updates.submit(next, current: content, moving: isMoving) {
    case .ignore: break
    case .maskRemoved:
      for case let tray as DaysTray in list.visibleCells {
        let remaining = tray.representedMealID.flatMap { next.meal(id: $0)?.1.dishes } ?? []
        tray.hideRemoved(keeping: Set(remaining.map(\.id)))
      }
    case .apply:
      apply(next)
    }
  }

  private var isMoving: Bool {
    #if INTERNAL
      if benchmarkScrolling { return true }
    #endif
    return scrollingToStart || list.isDragging || list.isDecelerating || grip != nil
      || list.visibleCells.contains { ($0 as? DaysTray)?.isInteracting == true }
  }

  private func apply(_ next: DaysContent) {
    let previous = captureAnchor()
    if content.state == .unavailable { initiallyPlaced = false }
    content = next
    guard isViewLoaded else { return }
    rebuild(around: previous)
    view.setNeedsLayout()
  }

  private func measuredSync(_ view: some View) -> CGFloat {
    let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, textSize))
    host.safeAreaRegions = []
    return ceil(host.sizeThatFits(in: CGSize(width: layoutWidth, height: 10_000)).height)
  }

  private func syncBox(_ notice: RecordSyncPresentation.Notice) -> some View {
    let action = notice.destination.flatMap { destination -> (() -> Void)? in
      guard destination != .signIn || syncSignInAvailable, syncNoticeAction != nil else {
        return nil
      }
      return { [weak self] in self?.syncNoticeAction?(destination) }
    }
    return NoticeRow(
      icon: notice.icon, title: notice.title, note: notice.note, caution: notice.caution,
      open: action
    )
    .padding(.horizontal, Tokens.Layout.screenMargin)
    .accessibilityIdentifier("days.sync.notice")
  }

  private var example: Bool { content.state == .empty }
  private var dateHeight: CGFloat { height(Tokens.DaysText.date) }
  private var placeHeight: CGFloat { height(Tokens.DaysText.place) }

  private func mealTitleHeight(_ meal: DaysMeal) -> CGFloat {
    placeHeight + (meal.visibleMemoExcerpt == nil ? 0 : height(Tokens.DaysText.memoPreview))
  }
  private var edge: CGFloat {
    let columns: CGFloat = layoutWidth >= 550 && !book ? 4 : 3
    let reserve = columns == 3 ? Tokens.DaysLayout.printReserve : 0
    return max(
      1,
      (layoutWidth - 2 * Tokens.Layout.screenMargin
        - (columns - 1) * Tokens.Layout.printGap - reserve) / columns)
  }

  private func height(_ style: TextStyleToken) -> CGFloat {
    ceil(style.lineHeight * style.scale(at: textSize))
  }

  private func height(of row: Row) -> CGFloat {
    switch row {
    case .header: Tokens.DaysLayout.header
    case .notice(let words):
      ceil(notice(words).sizeThatFits(in: CGSize(width: layoutWidth, height: 10_000)).height)
        + Tokens.Space.space4
    case .syncNotice(let notice):
      measuredSync(syncBox(notice)) + Tokens.Space.space3
    case .listDelay(let cause):
      measuredSync(RecordListDelay(cause: cause))
    case .loading:
      2 * Tokens.Space.space3 + 3 * Tokens.Space.space4 + 5 * Tokens.DaysLayout.dateGap
        + 2 * Tokens.Space.space5 + 3 * edge
    case .date: dateHeight + Tokens.DaysLayout.dateGap
    case .meal(let meal): mealTitleHeight(meal) + Tokens.DaysLayout.lineGap + edge
    }
  }

  private func notice(_ text: LocalizedStringResource) -> UIHostingController<AnyView> {
    let host = UIHostingController(
      rootView: AnyView(noticeText(text).environment(\.dynamicTypeSize, textSize)))
    host.safeAreaRegions = []
    return host
  }

  private func noticeText(_ text: LocalizedStringResource) -> some View {
    Text(text).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      .frame(maxWidth: .infinity, alignment: .topLeading)
  }

  private struct Anchor {
    let id: String
    let offset: CGFloat
    let following: String?
    let preceding: String?
  }

  private var position: CGFloat { list.contentOffset.y + layoutTop }

  private func captureAnchor() -> Anchor? {
    guard position > 1, !rows.isEmpty else { return nil }
    let y = position + (pinned == nil ? 0 : dateHeight + Tokens.Space.space1 * 2)
    let index = lowerBound(at: y)
    guard !mealIndices.isEmpty else { return nil }
    var lo = 0
    var hi = mealIndices.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if mealIndices[mid] < index { lo = mid + 1 } else { hi = mid }
    }
    let match = min(lo, mealIndices.count - 1)
    guard mealIndices.indices.contains(match)
    else { return nil }
    func mealID(_ slot: Int) -> String? {
      guard mealIndices.indices.contains(slot), case .meal(let meal) = rows[mealIndices[slot]]
      else { return nil }
      return meal.id
    }
    guard let id = mealID(match) else { return nil }
    return .init(
      id: id, offset: offsets[mealIndices[match]] - position, following: mealID(match + 1),
      preceding: mealID(match - 1))
  }

  private func rebuild(around anchor: Anchor?, reconfigureVisibleGeometry: Bool = false) {
    var next: [Row] = []
    var starts: [CGFloat] = []
    var heights: [CGFloat] = []
    var y: CGFloat = 0
    func append(_ row: Row) {
      starts.append(y)
      let depth = height(of: row)
      heights.append(depth)
      next.append(row)
      y += depth
    }
    append(.header)
    dates = []
    undatedStart = nil
    mealRows = [:]
    mealIndices = []
    dateRows = [:]
    let syncNotice = content.syncNotice
    let listDelay = content.state == .loading ? content.listDelay : nil
    if let listDelay {
      append(.listDelay(listDelay))
    } else if content.state == .loading, syncNotice == nil {
      append(.loading)
    }
    if example {
      append(.notice(.daysEmpty))
      y += Tokens.Space.space2
    }
    if let syncNotice {
      append(.syncNotice(syncNotice))
    } else if content.state == .records, content.photoLoading ?? content.hasWaitingPhoto {
      append(.notice(.daysPhotoLoading))
    }
    let sections: [DaysDate]
    if example, var first = content.example?.first {
      first.meals = content.example?.flatMap(\.meals) ?? []
      sections = [first]
    } else {
      sections = content.state == .records ? content.days : []
    }
    for (index, day) in sections.enumerated() {
      if index > 0 { y += Tokens.DaysLayout.dayGap }
      dates.append((day, next.count))
      dateRows[day.id] = next.count
      append(.date(day))
      for (index, meal) in day.meals.enumerated() {
        if index > 0 { y += Tokens.Space.space5 }
        mealRows[meal.id] = next.count
        mealIndices.append(next.count)
        append(.meal(meal))
      }
    }
    if content.state == .records, let undated = content.undated, !undated.isEmpty {
      if !sections.isEmpty { y += Tokens.DaysLayout.dayGap }
      undatedStart = next.count
      for (index, meal) in undated.enumerated() {
        if index > 0 { y += Tokens.Space.space5 }
        mealRows[meal.id] = next.count
        mealIndices.append(next.count)
        append(.meal(meal))
      }
    }

    months = DaysMonthScale(content.days)
    let old = rows
    let oldKeys = old.map(\.key)
    let nextKeys = next.map(\.key)
    let shared = Set(oldKeys).intersection(nextKeys)
    let updated = Dictionary(uniqueKeysWithValues: old.map { ($0.key, $0) })
    func publishRows() {
      rows = next
      offsets = starts
      flow.replace(starts: starts, heights: heights, size: CGSize(width: layoutWidth, height: y))
    }
    if oldKeys == nextKeys {
      publishRows()
    } else if !old.isEmpty, !shared.isEmpty,
      oldKeys.count + nextKeys.count - shared.count * 2 <= 128,
      oldKeys.filter(shared.contains) == nextKeys.filter(shared.contains)
    {
      UIView.performWithoutAnimation {
        list.performBatchUpdates {
          publishRows()
          list.deleteItems(
            at: oldKeys.indices.filter { !shared.contains(oldKeys[$0]) }.map {
              IndexPath(item: $0, section: 0)
            })
          list.insertItems(
            at: nextKeys.indices.filter { !shared.contains(nextKeys[$0]) }.map {
              IndexPath(item: $0, section: 0)
            })
        }
      }
    } else {
      publishRows()
      list.reloadData()
    }
    let changed = list.indexPathsForVisibleItems.filter { index in
      guard next.indices.contains(index.item) else { return false }
      let row = next[index.item]
      if reconfigureVisibleGeometry {
        switch row {
        case .meal, .loading: return true
        default: break
        }
      }
      return updated[row.key].map { $0 != row } ?? false
    }
    if !changed.isEmpty { list.reconfigureItems(at: changed) }
    updateInsets()
    if let anchor,
      let row = [anchor.id, anchor.following, anchor.preceding].compactMap({ $0 })
        .compactMap({ mealRows[$0] }).first
    {
      setPosition(offsets[row] - anchor.offset)
    } else {
      setPosition(0)
    }
  }

  private func updateInsets() {
    list.contentInset = UIEdgeInsets(
      top: layoutTop, left: 0, bottom: layoutBottom + extraBottom, right: 0)
  }

  private func setPosition(_ value: CGFloat, animated: Bool = false) {
    positioning = true
    list.setContentOffset(CGPoint(x: 0, y: max(0, value) - layoutTop), animated: animated)
    positioning = false
    lastScroll = nil
  }

  func scrollToStart() {
    guard position > 1 else { return }
    scrollingToStart = !UIAccessibility.isReduceMotionEnabled
    setPosition(0, animated: scrollingToStart)
  }

  func jump(to day: String) {
    guard let row = dateRows[day] else { return }
    let target = max(0, offsets[row] - Tokens.Space.space1)
    extraBottom = max(
      0,
      target
        - (list.contentSize.height - list.bounds.height
          + layoutBottom + layoutTop))
    positioning = true
    updateInsets()
    setPosition(target)
    updatePinnedDate()
    layoutThumb()
  }

  private func lowerBound(at position: CGFloat) -> Int {
    var first = 0
    var last = offsets.count
    while first < last {
      let middle = (first + last) / 2
      if offsets[middle] <= position { first = middle + 1 } else { last = middle }
    }
    return max(0, first - 1)
  }

  private func updatePinnedDate() {
    let y = position + Tokens.Space.space2
    var first = 0
    var end = dates.count
    while first < end {
      let middle = (first + end) / 2
      if offsets[dates[middle].row] <= y { first = middle + 1 } else { end = middle }
    }
    let lastDated = first > 0 && !example ? dates[first - 1].day : nil
    let atUndated = undatedStart.map { y >= offsets[$0] } ?? false
    let date = atUndated ? nil : lastDated
    if let month = lastDated?.month ?? dates.first?.day.month,
      let index = months.marks.firstIndex(where: { $0.day.month == month })
    {
      monthIndex = index
    }
    if pinned != date?.id {
      pinned = date?.id
      datePaper.rootView =
        date.map { day in
          AnyView(
            DaysDateLabel(title: day.title)
              .frame(maxHeight: .infinity, alignment: .bottom)
              .padding(.bottom, Tokens.Space.space1)
              .background { PaperBackground().environment(\.showsPaperGrain, showsGrain) })
        } ?? AnyView(EmptyView())
      for index in list.indexPathsForVisibleItems where rows.indices.contains(index.item) {
        if case .date(let day) = rows[index.item] {
          list.cellForItem(at: index)?.contentView.isHidden = day.id == pinned
        }
      }
    }
    datePaper.view.isHidden = date == nil
    datePaper.view.frame = CGRect(
      x: 0, y: 0, width: layoutWidth, height: layoutTop + dateHeight + 2 * Tokens.Space.space1)
  }

  func zoomSource(mealID: String, dishID: String, photoID: String) -> DaysPrintCell? {
    guard let row = mealRows[mealID],
      let tray = list.cellForItem(at: IndexPath(item: row, section: 0)) as? DaysTray,
      let cell = tray.zoomSource(dishID: dishID, photoID: photoID)
    else { return nil }
    let photo = cell.button
    let box = photo.convert(photo.bounds, to: list)
    let visible = list.bounds.inset(
      by: UIEdgeInsets(
        top: datePaper.view.isHidden ? layoutTop : datePaper.view.bounds.height, left: 0,
        bottom: layoutBottom, right: 0))
    return visible.intersects(box) ? cell : nil
  }

  func sourceView(mealID: String, dishID: String, photoID: String) -> UIView? {
    zoomSource(mealID: mealID, dishID: dishID, photoID: photoID)?.button
  }

  func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int)
    -> Int
  {
    rows.count
  }

  func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
    -> UICollectionViewCell
  {
    let row = rows[indexPath.item]
    if case .meal(let meal) = row,
      let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "meal", for: indexPath)
        as? DaysTray
    {
      cell.configure(
        meal: meal, example: example, edge: edge, titleHeight: mealTitleHeight(meal),
        anchor: anchors[meal.id],
        startAtEnd: content.start.trayEnd == true, image: image, load: load,
        appearances: appearances, gesture: thumbGesture,
        open: { [weak self] in self?.open($0, $1, $2) },
        onScroll: { [weak self] in
          self?.anchors[$0] = $1
          self?.scheduleViewport()
        },
        onStop: { [weak self] in self?.settle() })
      if let pending = updates.pending {
        let remaining = pending.meal(id: meal.id)?.1.dishes ?? []
        cell.hideRemoved(keeping: Set(remaining.map(\.id)))
      }
      cell.coverTime(at: monthCover)
      if example,
        let index = content.example?.flatMap(\.meals).firstIndex(where: { $0.id == meal.id })
      {
        cell.contentView.alpha = max(
          Tokens.Opacity.exampleRecordMinimum,
          Tokens.Opacity.exampleRecord - Double(index) * Tokens.Opacity.exampleRecordStep)
      } else {
        cell.contentView.alpha = 1
      }
      return cell
    }

    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath)
    guard let rowCell = cell as? DaysListRowCell else { return cell }
    let content: AnyView
    cell.contentView.isHidden = false
    switch row {
    case .header:
      content = AnyView(DaysHeader())
    case .date(let day):
      content = AnyView(
        DaysDateLabel(title: day.title).frame(maxHeight: .infinity, alignment: .top))
      cell.contentView.isHidden = day.id == pinned
    case .notice(let text):
      content = AnyView(noticeText(text).frame(maxHeight: .infinity, alignment: .topLeading))
    case .syncNotice(let notice):
      content = AnyView(syncBox(notice).frame(maxHeight: .infinity, alignment: .top))
    case .listDelay(let cause):
      content = AnyView(RecordListDelay(cause: cause).frame(maxHeight: .infinity, alignment: .top))
    case .loading: content = AnyView(DaysLoadingRows(edge: edge))
    case .meal: content = AnyView(EmptyView())
    }
    rowCell.show(content.environment(\.dynamicTypeSize, textSize))
    return rowCell
  }

  func collectionView(
    _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
    forItemAt indexPath: IndexPath
  ) {
    (cell as? DaysTray)?.resumeVisiblePhotos()
  }

  func collectionView(
    _ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
    forItemAt indexPath: IndexPath
  ) {
    (cell as? DaysTray)?.releasePhotos()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    updatePinnedDate()
    layoutSettings()
    let now = CACurrentMediaTime()
    if !positioning, let before = lastScroll, now > before.time, before.position != position {
      direction = position > before.position ? 1 : -1
      let speed = abs(position - before.position) / (now - before.time)
      if speed >= 1_600 { movingFast = true }
    }
    scheduleViewport()
    if !positioning, grip == nil, scrollView.isTracking || scrollView.isDecelerating,
      let before = lastScroll,
      now > before.time,
      abs(position - before.position) / (now - before.time) >= 1_600,
      thumbAvailable
    {
      thumbVisible = true
      hideThumb?.cancel()
    }
    lastScroll = (position, now)
    layoutThumb()
    if !positioning, extraBottom > 0,
      position <= list.contentSize.height - list.bounds.height + layoutBottom + layoutTop
    {
      extraBottom = 0
      updateInsets()
    }
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }

  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
    scrollingToStart = false
    settle()
  }

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { scrollingToStart = false }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate { settle() }
  }

  private func settle() {
    movingFast = false
    scheduleViewport()
    if thumbVisible && grip == nil && content.start.thumb == nil { scheduleThumbHide() }
    if let pending = updates.takeWhenStill(moving: isMoving) { apply(pending) }
  }

  private func scheduleViewport() {
    guard viewportTask == nil else { return }
    viewportTask = Task { @MainActor [weak self] in
      guard let self else { return }
      viewportTask = nil
      sendViewport()
    }
  }

  private func sendViewport() {
    guard !example, content.state == .records, list.bounds.height > layoutBottom, !rows.isEmpty
    else {
      if lastViewport != DaysViewport() {
        lastViewport = DaysViewport()
        viewportChanged(lastViewport)
      }
      return
    }
    let height = list.bounds.height - layoutBottom
    let first = position
    let last = first + height
    let trays = list.indexPathsForVisibleItems.sorted().compactMap { index in
      list.cellForItem(at: index) as? DaysTray
    }
    let visible = trays.flatMap(\.visibleDishes)
    let screen = max(1, Int(ceil(layoutWidth / max(1, edge + Tokens.Layout.printGap))))
    func dishes(from start: CGFloat, to end: CGFloat, surrounding: Bool) -> [DaysDish] {
      let low = lowerBound(at: start)
      let high = lowerBound(at: end)
      guard low <= high else { return [] }
      return rows[low...high].flatMap { row -> [DaysDish] in
        guard case .meal(let meal) = row else { return [] }
        if let tray = trays.first(where: { $0.representedMealID == meal.id }) {
          return surrounding ? tray.observedDishes : []
        }
        let anchor =
          anchors[meal.id].flatMap { anchor in
            meal.dishes.firstIndex { $0.id == anchor.id }
          } ?? 0
        let lower = surrounding ? max(0, anchor - screen) : anchor
        let upper = min(meal.dishes.count, anchor + (surrounding ? 2 : 1) * screen)
        return Array(meal.dishes[lower..<upper])
      }
    }
    let observed = dishes(from: first - height, to: last + height, surrounding: true)
    let verticalAhead =
      direction > 0
      ? dishes(from: last, to: last + height / 2, surrounding: false)
      : dishes(from: first - height / 2, to: first, surrounding: false)
    let nearby = trays.flatMap(\.nearbyDishes) + verticalAhead
    let next = DaysViewport(
      visible: visible, observed: observed, nearby: nearby,
      fast: movingFast || grip != nil || trays.contains(where: \.movingFast))
    guard next != lastViewport else { return }
    lastViewport = next
    viewportChanged(next)
  }

  private var thumbAvailable: Bool {
    interactionsEnabled && months.marks.count > 1
      && list.contentSize.height - list.bounds.height >= list.bounds.height * 1.5
  }

  private var scaleTop: CGFloat { layoutTop + Tokens.MonthThumb.top }
  private var scaleBottom: CGFloat {
    max(scaleTop + 1, list.bounds.height - layoutBottom - 24)
  }
  private var step: CGFloat {
    let slots = CGFloat(max(1, months.marks.last?.slot ?? 0))
    return min(
      Tokens.MonthThumb.step,
      max(16, (scaleBottom - scaleTop - Tokens.MonthThumb.lift) / slots))
  }
  private var heldThumb: Bool { grip != nil || content.start.thumb == .held && hideThumb == nil }
  private var thumbY: CGFloat {
    let slot = CGFloat(
      months.marks.indices.contains(monthIndex) ? months.marks[monthIndex].slot : 0)
    let lift = heldThumb && !UIAccessibility.isReduceMotionEnabled ? 0 : Tokens.MonthThumb.lift
    let previewOffset: CGFloat = content.start.thumbOverPhoto == true && grip == nil ? 22 : 0
    return min(
      scaleBottom, max(scaleTop, scaleTop + slot * step - currentScaleOffset + lift + previewOffset)
    )
  }

  private var currentScaleOffset: CGFloat {
    if grip != nil { return scaleOffset }
    guard months.marks.indices.contains(monthIndex) else { return 0 }
    let slot = CGFloat(months.marks[monthIndex].slot)
    return max(0, slot * step - (scaleBottom - scaleTop) + Tokens.MonthThumb.lift)
  }

  private var monthCover: CGRect? {
    thumb.view.isHidden ? nil : view.convert(thumb.view.frame, to: nil)
  }

  private func layoutThumb() {
    let hadCover = !thumb.view.isHidden
    let show =
      thumbVisible && (thumbAvailable || content.start.thumb != nil)
      && months.marks.indices.contains(monthIndex)
    thumb.view.isHidden = !show
    ticks.view.isHidden = !show || !heldThumb || UIAccessibility.isReduceMotionEnabled
    defer {
      if show || hadCover {
        for case let tray as DaysTray in list.visibleCells { tray.coverTime(at: monthCover) }
      }
    }
    guard show else { return }
    let month = months.marks[monthIndex].day.month
    let height: CGFloat = heldThumb ? 72 : 54
    if drawnThumb?.month != month || drawnThumb?.held != heldThumb {
      thumb.rootView = AnyView(DaysMonthSlip(month: month, held: heldThumb))
      drawnThumb = (month, heldThumb)
    }
    thumb.view.frame = CGRect(
      x: layoutWidth - Tokens.MonthThumb.line - Tokens.MonthThumb.slip, y: thumbY - height / 2,
      width: Tokens.MonthThumb.line + Tokens.MonthThumb.slip, height: height)
    if !ticks.view.isHidden {
      ticks.rootView = AnyView(
        DaysMonthTicks(marks: months.marks, step: step, offset: currentScaleOffset))
      ticks.view.frame = CGRect(
        x: layoutWidth - Tokens.MonthThumb.tick - 2, y: scaleTop,
        width: Tokens.MonthThumb.tick + 2, height: scaleBottom - scaleTop)
    }
  }

  private func canHold(at point: CGPoint) -> Bool {
    guard thumbAvailable, thumbVisible else { return false }
    let line = CGPoint(x: layoutWidth - Tokens.MonthThumb.line / 2, y: thumbY)
    return abs(point.x - line.x) <= Tokens.MonthThumb.hitWidth / 2
      && abs(point.y - line.y) <= Tokens.MonthThumb.hitHeight / 2
  }

  private func hold(at point: CGPoint) {
    guard months.marks.indices.contains(monthIndex) else { return }
    list.setContentOffset(list.contentOffset, animated: false)
    hideThumb?.cancel()
    grip = point
    gripSlot = CGFloat(months.marks[monthIndex].slot)
    gripMonth = months.marks[monthIndex].day.month
    edgeOffset = 0
    gripScaleOffset = max(0, gripSlot * step - scaleBottom + scaleTop)
    scaleOffset = gripScaleOffset
    layoutThumb()
    autoscroll?.cancel()
    autoscroll = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(17)) } catch { return }
        guard let self else { return }
        guard let finger = self.finger else { continue }
        self.moveHold(to: finger, auto: true)
      }
    }
  }

  private func moveHold(to point: CGPoint, auto: Bool = false) {
    guard let grip else { return }
    if !auto, abs(point.y - grip.y) >= 6 { finger = point }
    if auto {
      let top = max(0, min(1, (scaleTop + 24 - point.y) / 24))
      let bottom = max(0, min(1, (point.y - scaleBottom + 24) / 24))
      let last = CGFloat(months.marks.last?.slot ?? 0)
      let local = gripSlot + (point.y - grip.y) / step
      edgeOffset = min(last - local, max(-local, edgeOffset + (bottom - top) * 0.2))
      scaleOffset = min(
        max(0, last * step - scaleBottom + scaleTop), max(0, gripScaleOffset + edgeOffset * step))
    }
    let nearest = months.nearest(
      to: gripSlot + (point.y - grip.y) / step + edgeOffset, keeping: monthIndex)
    guard nearest != monthIndex else { return }
    let mark = months.marks[nearest]
    jump(to: mark.day.id)
  }

  private func releaseHold() {
    guard grip != nil else { return }
    if let gripMonth, months.marks.indices.contains(monthIndex),
      months.marks[monthIndex].day.month != gripMonth
    {
      monthJumped()
    }
    gripMonth = nil
    autoscroll?.cancel()
    grip = nil
    finger = nil
    scheduleThumbHide()
    settle()
    layoutThumb()
  }

  private func scheduleThumbHide() {
    hideThumb?.cancel()
    hideThumb = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
      self?.thumbVisible = false
      self?.layoutThumb()
    }
  }

  private func openPhoto(at point: CGPoint) {
    let windowPoint = view.convert(point, to: nil)
    for case let tray as DaysTray in list.visibleCells {
      if let (meal, dish, photo) = tray.photo(at: windowPoint) {
        open(meal, dish, photo)
        return
      }
    }
  }

  #if INTERNAL
    func benchmarkScroll(by distance: CGFloat) {
      benchmarkScrolling = true
      let end = max(0, list.contentSize.height - list.bounds.height + layoutBottom + layoutTop)
      let next = min(end, max(0, position + distance))
      list.contentOffset.y = next - layoutTop
    }

    func benchmarkScrollStopped() {
      benchmarkScrolling = false
      settle()
    }

    func benchmarkMonth(_ tick: Int) {
      guard months.marks.indices.contains(monthIndex) else { return }
      let target = months.marks[(tick * 7) % months.marks.count]
      let from = CGPoint(x: layoutWidth - Tokens.MonthThumb.line / 2, y: thumbY)
      let distance = CGFloat(target.slot - months.marks[monthIndex].slot) * step
      thumbVisible = true
      hold(at: from)
      moveHold(to: CGPoint(x: from.x, y: from.y + distance))
      releaseHold()
    }
  #endif
}

/// Only allocates layout attributes for rows intersecting UIKit's requested rectangle.
private final class DaysRowsLayout: UICollectionViewLayout {
  private var starts: [CGFloat] = []
  private var heights: [CGFloat] = []
  private var size: CGSize = .zero
  override var collectionViewContentSize: CGSize { size }

  func replace(starts: [CGFloat], heights: [CGFloat], size: CGSize) {
    guard self.starts != starts || self.heights != heights || self.size != size else { return }
    self.starts = starts
    self.heights = heights
    self.size = size
    invalidateLayout()
  }

  override func layoutAttributesForItem(at indexPath: IndexPath)
    -> UICollectionViewLayoutAttributes?
  {
    guard starts.indices.contains(indexPath.item) else { return nil }
    let row = indexPath.item
    let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
    attributes.frame = CGRect(x: 0, y: starts[row], width: size.width, height: heights[row])
    return attributes
  }

  override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]?
  {
    var low = 0
    var high = starts.count
    while low < high {
      let mid = (low + high) / 2
      if starts[mid] + heights[mid] <= rect.minY { low = mid + 1 } else { high = mid }
    }
    var result: [UICollectionViewLayoutAttributes] = []
    for row in low..<starts.count {
      if starts[row] >= rect.maxY { break }
      if let value = layoutAttributesForItem(at: IndexPath(item: row, section: 0)) {
        result.append(value)
      }
    }
    return result
  }
}

/// The collection already ends at the page edge, so the row takes its cell's full bounds.
private final class DaysListRowCell: UICollectionViewCell {
  private let host = UIHostingController(rootView: AnyView(EmptyView()))

  override init(frame: CGRect) {
    super.init(frame: frame)
    host.safeAreaRegions = []
    host.view.backgroundColor = .clear
    contentView.addSubview(host.view)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    host.view.frame = contentView.bounds
  }

  func show(_ content: some View) {
    host.rootView = AnyView(
      content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading))
  }
}
