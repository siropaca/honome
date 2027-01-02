import HONOMEDesign
import SwiftUI

/// A reusable, horizontally scrolling strip. Its height is independent of its photo count.
final class DaysTray: UICollectionViewCell, UICollectionViewDataSource, UICollectionViewDelegate {
  struct Anchor {
    var id: String
    var fraction: CGFloat
    var atEnd: Bool
  }

  private let layout = UICollectionViewFlowLayout()
  private lazy var photos = UICollectionView(frame: .zero, collectionViewLayout: layout)
  private let title = UIHostingController(rootView: AnyView(EmptyView()))
  private var meal: DaysMeal?
  private var open: ((DaysMeal, DaysDish?, UIView?) -> Void)?
  private var image: DaysImage = { _, _ in nil }
  private var load: DaysPhotoLoader?
  private var appearances: [String: DaysPhoto] = [:]
  private var retainedDishIDs: Set<String>?
  private var onStop: (() -> Void)?
  private var onScroll: ((String, Anchor) -> Void)?
  private var edge: CGFloat = 0
  private var titleHeight: CGFloat = 0
  private weak var requiredGesture: UIGestureRecognizer?
  private var lastScroll: (position: CGFloat, time: CFTimeInterval)?
  private var direction: CGFloat = 1
  private(set) var movingFast = false
  var example = false
  var isInteracting: Bool { photos.isDragging || photos.isDecelerating }
  var representedMealID: String? { meal?.id }
  private let timeVisibility = DaysTimeVisibility()

  func coverTime(at rect: CGRect?) { timeVisibility.update(cover: rect) }

  var visibleDishes: [DaysDish] {
    guard let meal else { return [] }
    return photos.indexPathsForVisibleItems.sorted().compactMap { index in
      guard meal.dishes.indices.contains(index.item) else { return nil }
      let dish = meal.dishes[index.item]
      return retainedDishIDs?.contains(dish.id) == false ? nil : dish
    }
  }

  var observedDishes: [DaysDish] {
    let width = photos.bounds.width
    let x = photos.contentOffset.x
    return dishes(from: x - width, to: x + 2 * width)
  }

  var nearbyDishes: [DaysDish] {
    guard isInteracting else { return [] }
    let width = photos.bounds.width
    let x = photos.contentOffset.x
    return direction > 0
      ? dishes(from: x + width, to: x + 1.5 * width)
      : dishes(from: x - width / 2, to: x)
  }

  private func dishes(from start: CGFloat, to end: CGFloat) -> [DaysDish] {
    guard let meal, edge > 0 else { return [] }
    let step = edge + Tokens.Layout.printGap
    let origin = layout.sectionInset.left
    let lower = min(meal.dishes.count, max(0, Int(floor((start - origin) / step))))
    let upper = min(meal.dishes.count, max(lower, Int(ceil((end - origin) / step))))
    return Array(meal.dishes[lower..<upper])
  }

  func updatePhotos(_ next: [String: DaysPhoto]) {
    guard appearances != next else { return }
    appearances = next
    for index in photos.indexPathsForVisibleItems {
      guard let cell = photos.cellForItem(at: index) as? DaysPrintCell else { continue }
      configurePhoto(cell, item: index.item)
    }
  }

  func hideRemoved(keeping visible: Set<String>) {
    retainedDishIDs = visible
    for case let cell as DaysPrintCell in photos.visibleCells {
      if let id = cell.dishID { cell.contentView.isHidden = !visible.contains(id) }
    }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    layout.scrollDirection = .horizontal
    layout.minimumLineSpacing = Tokens.Layout.printGap
    layout.sectionInset.left = Tokens.Layout.screenMargin
    layout.sectionInset.right = Tokens.Layout.screenMargin
    photos.backgroundColor = .clear
    photos.showsHorizontalScrollIndicator = false
    photos.isPrefetchingEnabled = false
    photos.contentInsetAdjustmentBehavior = .never
    photos.dataSource = self
    photos.delegate = self
    photos.register(DaysPrintCell.self, forCellWithReuseIdentifier: "photo")
    photos.accessibilityIdentifier = "days.tray"
    title.view.backgroundColor = .clear
    title.safeAreaRegions = []
    contentView.addSubview(title.view)
    contentView.addSubview(photos)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    title.view.frame = CGRect(x: 0, y: 0, width: bounds.width, height: titleHeight)
    photos.frame = CGRect(
      x: 0, y: titleHeight + Tokens.DaysLayout.lineGap, width: bounds.width, height: edge)
  }

  func configure(
    meal: DaysMeal, example: Bool, edge: CGFloat, titleHeight: CGFloat, anchor: Anchor?,
    startAtEnd: Bool, image: @escaping DaysImage, load: DaysPhotoLoader?,
    appearances: [String: DaysPhoto], gesture: UIGestureRecognizer?,
    open: @escaping (DaysMeal, DaysDish?, UIView?) -> Void,
    onScroll: @escaping (String, Anchor) -> Void, onStop: @escaping () -> Void
  ) {
    let previous = self.meal
    let changedItems = previous?.dishes.map(\.id) != meal.dishes.map(\.id)
    let changedCount = (previous?.dishes.count ?? 0) != meal.dishes.count
    let changedEdge = self.edge != edge
    let changedSize = changedEdge || self.titleHeight != titleHeight
    self.onScroll = nil
    self.onStop = nil
    movingFast = false
    lastScroll = nil
    self.meal = meal
    retainedDishIDs = nil
    self.edge = edge
    self.titleHeight = titleHeight
    self.image = image
    self.load = load
    self.open = open
    if previous != meal || self.example != example {
      title.rootView = AnyView(
        DaysPlaceLine(meal: meal, example: example, timeVisibility: timeVisibility) {
          open(meal, nil, nil)
        })
    }
    self.example = example
    photos.isScrollEnabled = !example
    photos.isUserInteractionEnabled = !example
    if let gesture, requiredGesture !== gesture {
      photos.panGestureRecognizer.require(toFail: gesture)
      requiredGesture = gesture
    }
    if changedSize {
      layout.itemSize = CGSize(width: edge, height: edge)
      setNeedsLayout()
    }
    if changedCount {
      self.appearances = appearances
      photos.reloadData()
    } else {
      updatePhotos(appearances)
      if changedEdge || changedItems || previous?.dishes != meal.dishes {
        for index in photos.indexPathsForVisibleItems {
          guard let cell = photos.cellForItem(at: index) as? DaysPrintCell else { continue }
          configurePhoto(cell, item: index.item)
        }
      }
    }
    if changedItems || changedSize {
      let stride = edge + Tokens.Layout.printGap
      let width =
        CGFloat(meal.dishes.count) * stride - Tokens.Layout.printGap
        + layout.sectionInset.left + layout.sectionInset.right
      let end = max(0, width - contentView.bounds.width)
      var offset: CGFloat = 0
      if let anchor, let index = meal.dishes.firstIndex(where: { $0.id == anchor.id }) {
        offset = anchor.atEnd ? end : (CGFloat(index) + anchor.fraction) * stride
      } else if startAtEnd {
        offset = end
      }
      photos.setContentOffset(CGPoint(x: min(offset, end), y: 0), animated: false)
    }
    self.onScroll = onScroll
    self.onStop = onStop
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    releasePhotos()
    open = nil
    onScroll = nil
    onStop = nil
  }

  func releasePhotos() {
    for case let cell as DaysPrintCell in photos.visibleCells { cell.releasePicture() }
  }

  func resumeVisiblePhotos(reloading: Bool = false) {
    for index in photos.indexPathsForVisibleItems {
      guard let cell = photos.cellForItem(at: index) as? DaysPrintCell else { continue }
      configurePhoto(cell, item: index.item, reloading: reloading)
    }
  }

  func zoomSource(dishID: String, photoID: String) -> DaysPrintCell? {
    guard let dish = meal?.dishes.first(where: { $0.id == dishID }), dish.photo.id == photoID
    else { return nil }
    return photos.visibleCells.compactMap { $0 as? DaysPrintCell }.first {
      $0.dishID == dishID && $0.hasPicture && $0.button.bounds.width > 0
    }
  }

  func photo(at point: CGPoint) -> (DaysMeal, DaysDish, UIView)? {
    guard let meal, let index = photos.indexPathForItem(at: photos.convert(point, from: nil)),
      let cell = photos.cellForItem(at: index) as? DaysPrintCell, !cell.contentView.isHidden
    else { return nil }
    return (meal, resolved(meal.dishes[index.item]), cell.button)
  }

  func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int)
    -> Int
  {
    meal?.dishes.count ?? 0
  }

  func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
    -> UICollectionViewCell
  {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath)
    guard let cell = cell as? DaysPrintCell else { return cell }
    configurePhoto(cell, item: indexPath.item)
    cell.button.isAccessibilityElement = !example
    return cell
  }

  private func resolved(_ source: DaysDish) -> DaysDish {
    var dish = source
    if let appearance = appearances[dish.id], appearance.id == dish.photo.id,
      (appearance.state == .none) == (dish.photo.state == .none)
    {
      dish.photo = appearance
    }
    return dish
  }

  private func configurePhoto(_ cell: DaysPrintCell, item: Int, reloading: Bool = false) {
    guard let meal, meal.dishes.indices.contains(item) else { return }
    let dish = resolved(meal.dishes[item])
    cell.configure(
      dish: dish, edge: edge, image: image(dish.photo, true), load: load, reloading: reloading,
      loaded: { [weak self] in
        self?.showReadyPrints()
      },
      open: { [weak self, weak cell] in
        self?.open?(meal, dish, cell?.hasPicture == true ? cell?.button : nil)
      })
    cell.contentView.isHidden = retainedDishIDs?.contains(dish.id) == false
  }

  func collectionView(
    _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
    forItemAt indexPath: IndexPath
  ) {
    if let cell = cell as? DaysPrintCell { configurePhoto(cell, item: indexPath.item) }
    Task { @MainActor [weak self] in self?.showReadyPrints() }
  }

  func collectionView(
    _ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
    forItemAt indexPath: IndexPath
  ) {
    (cell as? DaysPrintCell)?.releasePicture()
    Task { @MainActor [weak self] in self?.showReadyPrints() }
  }

  private func showReadyPrints() {
    for index in photos.indexPathsForVisibleItems.sorted() {
      guard let cell = photos.cellForItem(at: index) as? DaysPrintCell,
        !cell.contentView.isHidden
      else { continue }
      guard cell.reveal() else { break }
    }
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate { settle() }
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }

  private func settle() {
    lastScroll = nil
    movingFast = false
    onStop?()
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard let meal, !meal.dishes.isEmpty, edge > 0 else { return }
    let x = scrollView.contentOffset.x
    let now = CACurrentMediaTime()
    if isInteracting, let before = lastScroll, now > before.time, x != before.position {
      direction = x > before.position ? 1 : -1
      if abs(x - before.position) / (now - before.time) >= 1_600 { movingFast = true }
    }
    lastScroll = (x, now)
    let stride = edge + Tokens.Layout.printGap
    let position = max(0, x / stride)
    let index = min(Int(position), meal.dishes.count - 1)
    let end = max(0, scrollView.contentSize.width - scrollView.bounds.width)
    onScroll?(
      meal.id,
      .init(
        id: meal.dishes[index].id, fraction: position - CGFloat(index),
        atEnd: end > 0 && scrollView.contentOffset.x > end - 1))
  }
}

final class DaysPrintCell: UICollectionViewCell {
  let button = UIButton(type: .custom)
  private let picture = UIImageView()
  private let waiting = UIImageView(image: PhotoPlaceholder.watermarkImage)
  private var status: UIView?
  private var representedPhoto: DaysPhoto?
  private var loading: Task<Void, Never>?
  private var received = false
  private var pendingImage: UIImage?
  private weak var swipePhoto: UIImageView?
  private var action: (() -> Void)?
  private(set) var dishID: String?
  var hasPicture: Bool { picture.image != nil }

  override init(frame: CGRect) {
    super.init(frame: frame)
    button.layer.cornerRadius = Tokens.Radius.radiusPhoto
    button.clipsToBounds = true
    button.accessibilityIdentifier = "days.photo"
    button.addAction(UIAction { [weak self] _ in self?.action?() }, for: .touchUpInside)
    picture.contentMode = .scaleAspectFill
    waiting.contentMode = .scaleAspectFit
    waiting.tintColor = UIColor(PhotoPlaceholder.watermarkTint)
    button.addSubview(picture)
    button.addSubview(waiting)
    contentView.addSubview(button)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    button.frame = bounds
    picture.frame = bounds
    waiting.frame = PhotoPlaceholder.markFrame(in: bounds)
    status?.frame = bounds
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    releasePicture()
  }

  func releasePicture() {
    swipePhoto?.removeFromSuperview()
    loading?.cancel()
    loading = nil
    dishID = nil
    representedPhoto = nil
    received = false
    pendingImage = nil
    picture.image = nil
    status?.removeFromSuperview()
    status = nil
    button.accessibilityValue = nil
  }

  func configure(
    dish: DaysDish, edge: CGFloat, image: UIImage?, load: DaysPhotoLoader?, reloading: Bool,
    loaded: @escaping () -> Void,
    open: @escaping () -> Void
  ) {
    let previous = representedPhoto
    let samePhoto = dishID == dish.id && previous?.id == dish.photo.id
    if !samePhoto { swipePhoto?.removeFromSuperview() }
    let changed =
      reloading || !samePhoto
      || previous.map { dish.photo.requiresNewPreview(comparedTo: $0) } == true
      || (picture.image == nil && previous?.state != dish.photo.state)
    dishID = dish.id
    contentView.isHidden = false
    action = open
    status?.removeFromSuperview()
    status = nil
    // The button hides the drawn name from UI tests, so they read it here.
    button.accessibilityValue =
      dish.photo.state == .none ? dish.photo.caption ?? dish.name : nil
    if dish.photo.state == .none
      || (dish.photo.state.unavailable && image == nil && (!samePhoto || picture.image == nil))
    {
      let view = UIHostingConfiguration {
        if dish.photo.state == .none {
          // Anchor a full-size slip even when the host is measured with only the visible width.
          GeometryReader { _ in
            DishSlip(name: dish.photo.caption ?? dish.name, width: edge)
          }
        } else {
          PhotoPlaceholder(state: dish.photo.state, name: dish.name)
        }
      }.margins(.all, 0).makeContentView()
      view.isUserInteractionEnabled = false
      view.frame = bounds
      button.addSubview(view)
      status = view
    }
    guard changed else { return }
    representedPhoto = dish.photo
    loading?.cancel()
    pendingImage = nil
    if !samePhoto || image != nil { picture.image = image }
    received =
      picture.image != nil || load == nil || dish.photo.state == .none
      || dish.photo.state.unavailable
    waiting.isHidden = picture.image != nil || dish.photo.state == .none || status != nil
    backgroundColor = .clear
    button.backgroundColor = UIColor(PhotoPlaceholder.ground)
    if image == nil, let load, dish.photo.state != .none {
      loading = Task { [weak self] in
        let result = await load(dish.photo, .tray)
        guard !Task.isCancelled, let self, dishID == dish.id, representedPhoto == dish.photo
        else { return }
        pendingImage = result.map { UIImage(cgImage: $0.image) }
        received = true
        loaded()
      }
    }
  }

  func reveal() -> Bool {
    if let pendingImage {
      picture.image = pendingImage
      waiting.isHidden = true
      status?.removeFromSuperview()
      status = nil
      self.pendingImage = nil
    }
    return received
  }

  /// UIKit keeps the zoom source suppressed during a slide. Show its bitmap independently.
  func showPhotoDuringSwipe() -> (() -> Void)? {
    guard let image = picture.image else { return nil }
    swipePhoto?.removeFromSuperview()
    let copy = UIImageView(image: image)
    copy.frame = button.frame
    copy.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    copy.contentMode = picture.contentMode
    copy.layer.cornerRadius = button.layer.cornerRadius
    copy.clipsToBounds = true
    contentView.addSubview(copy)
    swipePhoto = copy
    return { [weak copy] in copy?.removeFromSuperview() }
  }
}
