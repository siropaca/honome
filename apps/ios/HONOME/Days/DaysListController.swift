import HONOMEDesign
import SwiftUI

/// A flat collection of dates and meal trays. All vertical positions are known before cells exist.
final class DaysListController: UIViewController, UICollectionViewDataSource,
  UICollectionViewDelegateFlowLayout
{
  private enum Row {
    case header
    case notice(LocalizedStringResource)
    case loading
    case date(DaysDate)
    case meal(DaysMeal)
    case gap(CGFloat)
  }

  private let flow = UICollectionViewFlowLayout()
  lazy var list = UICollectionView(frame: .zero, collectionViewLayout: flow)
  private let paper = UIHostingController(rootView: PaperBackground())
  private let accessoryPaper = DaysAccessoryPaper()
  private let datePaper = UIHostingController(rootView: AnyView(EmptyView()))
  private let thumb = UIHostingController(rootView: AnyView(EmptyView()))
  private let ticks = UIHostingController(rootView: AnyView(EmptyView()))
  private let thumbGesture = DaysThumbGesture()
  private var months = DaysMonthScale([])
  private var monthIndex = 0
  private var thumbVisible = false
  private var drawnThumb: (month: String, held: Bool)?
  private var grip: CGPoint?
  private var gripSlot: CGFloat = 0
  private var finger: CGPoint?
  private var edgeOffset: CGFloat = 0
  private var scaleOffset: CGFloat = 0
  private var lastScroll: (position: CGFloat, time: TimeInterval)?
  private var hideThumb: Task<Void, Never>?
  private var autoscroll: Task<Void, Never>?
  private var positioning = false
  private let note = UIHostingController(rootView: DaysStartNote())
  private var rows: [Row] = []
  private var offsets: [CGFloat] = []
  private var dates: [(day: DaysDate, row: Int)] = []
  private var mealRows: [String: Int] = [:]
  private var anchors: [String: DaysTray.Anchor] = [:]
  private var layoutWidth: CGFloat = 0
  private var layoutTop: CGFloat = 0
  private var layoutBottom: CGFloat = 0
  private var extraBottom: CGFloat = 0
  private var textSize: DynamicTypeSize = .large
  private var pinned: String?
  private var initiallyPlaced = false
  private var pendingContent: DaysContent?
  private var content = DaysContent.unavailable

  var image: DaysImage = { _, _ in nil }
  var settings: (() -> Void)?
  var open: (DaysMeal, DaysDish?, UIView?) -> Void = { _, _, _ in }
  var book = false
  var showsGrain = true
  var settingsInBand = false {
    didSet {
      if oldValue != settingsInBand, isViewLoaded, !rows.isEmpty {
        list.reloadItems(at: [IndexPath(item: 0, section: 0)])
      }
    }
  }
  var accessoryTop: CGFloat? {
    didSet { if oldValue != accessoryTop { viewIfLoaded?.setNeedsLayout() } }
  }
  var interactionsEnabled = true {
    didSet {
      guard isViewLoaded else { return }
      list.isUserInteractionEnabled = interactionsEnabled
      thumbGesture.isEnabled = interactionsEnabled
      layoutThumb()
    }
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    flow.minimumLineSpacing = 0
    flow.minimumInteritemSpacing = 0
    install(paper)
    view.addSubview(list)
    view.addSubview(accessoryPaper)
    install(datePaper)
    install(note)
    install(ticks)
    install(thumb)
    ticks.view.isUserInteractionEnabled = false
    thumb.view.isUserInteractionEnabled = false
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
    list.contentInsetAdjustmentBehavior = .never
    list.bottomEdgeEffect.style = .soft
    setContentScrollView(list, for: .bottom)
    list.dataSource = self
    list.delegate = self
    list.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "row")
    list.register(DaysTray.self, forCellWithReuseIdentifier: "meal")
    list.accessibilityIdentifier = "days.list"
    datePaper.view.isUserInteractionEnabled = false
    note.view.isUserInteractionEnabled = false
    datePaper.view.isHidden = true
    note.view.isHidden = true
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
    if layoutWidth != list.bounds.width || top != layoutTop || size != textSize {
      let previous = captureAnchor()
      layoutWidth = list.bounds.width
      layoutTop = top
      layoutBottom = bottom
      textSize = size
      rebuild(around: previous)
    } else if layoutBottom != bottom {
      layoutBottom = bottom
      updateInsets()
    }
    if !initiallyPlaced, layoutWidth > 0, content.state != .unavailable {
      initiallyPlaced = true
      if let id = content.start.dayID { jump(to: id) }
      thumbVisible = content.start.thumb != nil
    }
    updatePinnedDate()
    layoutThumb()
    note.view.frame = CGRect(
      x: 0, y: view.accessoryBoundary(accessoryTop) - 149, width: layoutWidth,
      height: 145)
    note.view.isHidden = content.state != .empty || book
  }

  func update(_ next: DaysContent) {
    guard next != pendingContent, next != content else { return }
    if isMoving {
      pendingContent = next
      for case let tray as DaysTray in list.visibleCells {
        let remaining = tray.representedMealID.flatMap { next.meal(id: $0)?.1.dishes } ?? []
        tray.hideRemoved(keeping: Set(remaining.map(\.id)))
      }
    } else {
      pendingContent = nil
      apply(next)
    }
  }

  private var isMoving: Bool {
    list.isDragging || list.isDecelerating || grip != nil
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

  private var example: Bool { content.state == .empty }
  private var dateHeight: CGFloat { height(Tokens.DaysText.date) }
  private var placeHeight: CGFloat { height(Tokens.DaysText.place) }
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
    case .notice: height(Tokens.Typography.footnote) + Tokens.Space.space4
    case .loading:
      2 * Tokens.Space.space3 + 3 * Tokens.Space.space4 + 5 * Tokens.DaysLayout.dateGap
        + 2 * Tokens.Space.space5 + 3 * edge
    case .date: dateHeight + Tokens.DaysLayout.dateGap
    case .meal: placeHeight + Tokens.DaysLayout.lineGap + edge
    case .gap(let value): value
    }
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
    let mealIndices = rows.indices.filter { index in
      if case .meal = rows[index] { return true }
      return false
    }
    guard let match = mealIndices.firstIndex(where: { $0 >= index }) ?? mealIndices.indices.last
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

  private func rebuild(around anchor: Anchor?) {
    rows = [.header]
    dates = []
    mealRows = [:]
    if content.state == .loading { rows.append(.loading) }
    if example {
      rows.append(.notice(.daysEmpty))
      rows.append(.gap(Tokens.Space.space2))
    }
    if content.hasWaitingPhoto { rows.append(.notice(.daysPhotoLoading)) }
    let sections: [DaysDate]
    if example, var first = content.example?.first {
      first.meals = content.example?.flatMap(\.meals) ?? []
      sections = [first]
    } else {
      sections = content.days
    }
    for (index, day) in sections.enumerated() {
      if index > 0 { rows.append(.gap(Tokens.DaysLayout.dayGap)) }
      dates.append((day, rows.count))
      rows.append(.date(day))
      for (index, meal) in day.meals.enumerated() {
        if index > 0 { rows.append(.gap(Tokens.Space.space5)) }
        mealRows[meal.id] = rows.count
        rows.append(.meal(meal))
      }
    }

    months = DaysMonthScale(content.days)
    offsets = []
    offsets.reserveCapacity(rows.count)
    var y: CGFloat = 0
    for row in rows {
      offsets.append(y)
      y += height(of: row)
    }
    list.reloadData()
    flow.invalidateLayout()
    list.layoutIfNeeded()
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

  func scrollToStart() { setPosition(0, animated: !UIAccessibility.isReduceMotionEnabled) }

  func jump(to day: String) {
    guard let row = dates.first(where: { $0.day.id == day })?.row else { return }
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
    let date = first > 0 && !example ? dates[first - 1].day : nil
    if let month = date?.month ?? dates.first?.day.month,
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

  func sourceView(mealID: String, dishID: String, photoID: String) -> UIView? {
    guard let row = mealRows[mealID],
      let tray = list.cellForItem(at: IndexPath(item: row, section: 0)) as? DaysTray,
      let photo = tray.sourceView(dishID: dishID, photoID: photoID)
    else { return nil }
    let box = photo.convert(photo.bounds, to: list)
    let visible = list.bounds.inset(
      by: UIEdgeInsets(
        top: datePaper.view.isHidden ? layoutTop : datePaper.view.bounds.height, left: 0,
        bottom: layoutBottom, right: 0))
    return visible.intersects(box) ? photo : nil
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
        meal: meal, example: example, edge: edge, titleHeight: placeHeight,
        anchor: anchors[meal.id],
        startAtEnd: content.start.trayEnd == true, image: image, gesture: thumbGesture,
        open: { [weak self] in self?.open($0, $1, $2) },
        onScroll: { [weak self] in self?.anchors[$0] = $1 },
        onStop: { [weak self] in self?.settle() })
      cell.coverTime(at: monthCover)
      if example,
        let index = content.example?.flatMap(\.meals).firstIndex(where: { $0.id == meal.id })
      {
        cell.contentView.alpha = max(0.08, 0.30 - Double(index) * 0.11)
      } else {
        cell.contentView.alpha = 1
      }
      return cell
    }

    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath)
    let content: AnyView
    cell.contentView.isHidden = false
    switch row {
    case .header: content = AnyView(DaysHeader(settings: settingsInBand ? nil : settings))
    case .date(let day):
      content = AnyView(
        DaysDateLabel(title: day.title).frame(maxHeight: .infinity, alignment: .top))
      cell.contentView.isHidden = day.id == pinned
    case .notice(let text):
      content = AnyView(
        Text(text).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    case .loading: content = AnyView(DaysLoadingRows(edge: edge))
    case .gap, .meal: content = AnyView(EmptyView())
    }
    cell.contentConfiguration = UIHostingConfiguration { content }.margins(.all, 0)
    return cell
  }

  func collectionView(
    _ collectionView: UICollectionView, layout: UICollectionViewLayout,
    sizeForItemAt indexPath: IndexPath
  ) -> CGSize {
    CGSize(width: max(1, layoutWidth), height: height(of: rows[indexPath.item]))
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    updatePinnedDate()
    let now = CACurrentMediaTime()
    if !positioning, grip == nil, scrollView.isTracking || scrollView.isDecelerating,
      let before = lastScroll,
      abs(position - before.position) / max(now - before.time, 1 / 60) >= 1_600,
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

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate { settle() }
  }

  private func settle() {
    if thumbVisible && grip == nil { scheduleThumbHide() }
    if !isMoving, let pendingContent {
      self.pendingContent = nil
      apply(pendingContent)
    }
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
      scaleBottom, max(scaleTop, scaleTop + slot * step - scaleOffset + lift + previewOffset))
  }

  private var monthCover: CGRect? {
    thumb.view.isHidden ? nil : view.convert(thumb.view.frame, to: nil)
  }

  private func layoutThumb() {
    let show = thumbVisible && thumbAvailable && months.marks.indices.contains(monthIndex)
    thumb.view.isHidden = !show
    ticks.view.isHidden = !show || !heldThumb || UIAccessibility.isReduceMotionEnabled
    defer {
      for case let tray as DaysTray in list.visibleCells { tray.coverTime(at: monthCover) }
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
      ticks.rootView = AnyView(DaysMonthTicks(marks: months.marks, step: step, offset: scaleOffset))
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
    edgeOffset = 0
    scaleOffset = max(0, gripSlot * step - scaleBottom + scaleTop + Tokens.MonthThumb.lift)
    layoutThumb()
    autoscroll?.cancel()
    autoscroll = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(17)) } catch { return }
        guard let self, let finger = self.finger else { continue }
        self.moveHold(to: finger, auto: true)
      }
    }
  }

  private func moveHold(to point: CGPoint, auto: Bool = false) {
    guard let grip else { return }
    finger = point
    if auto {
      let top = max(0, min(1, (scaleTop + 24 - point.y) / 24))
      let bottom = max(0, min(1, (point.y - scaleBottom + 24) / 24))
      let last = CGFloat(months.marks.last?.slot ?? 0)
      let local = gripSlot + (point.y - grip.y) / step
      edgeOffset = min(last - local, max(-local, edgeOffset + (bottom - top) * 0.2))
    }
    let nearest = months.nearest(
      to: gripSlot + (point.y - grip.y) / step + edgeOffset, keeping: monthIndex)
    guard nearest != monthIndex else { return }
    let mark = months.marks[nearest]
    scaleOffset = max(
      0, CGFloat(mark.slot) * step - scaleBottom + scaleTop + Tokens.MonthThumb.lift)
    jump(to: mark.day.id)
  }

  private func releaseHold() {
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
}
