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
  private var onStop: (() -> Void)?
  private var onScroll: ((String, Anchor) -> Void)?
  private var edge: CGFloat = 0
  private var titleHeight: CGFloat = 0
  var example = false
  var isInteracting: Bool { photos.isDragging || photos.isDecelerating }
  var representedMealID: String? { meal?.id }
  private let timeVisibility = DaysTimeVisibility()

  func coverTime(at rect: CGRect?) { timeVisibility.cover = rect }

  func hideRemoved(keeping visible: Set<String>) {
    for case let cell as DaysPrintCell in photos.visibleCells {
      if let id = cell.dishID, !visible.contains(id) { cell.contentView.isHidden = true }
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
    startAtEnd: Bool, image: @escaping DaysImage, gesture: UIGestureRecognizer?,
    open: @escaping (DaysMeal, DaysDish?, UIView?) -> Void,
    onScroll: @escaping (String, Anchor) -> Void, onStop: @escaping () -> Void
  ) {
    self.onScroll = nil
    self.onStop = nil
    self.meal = meal
    self.edge = edge
    self.titleHeight = titleHeight
    self.image = image
    self.open = open
    self.example = example
    title.rootView = AnyView(
      DaysPlaceLine(meal: meal, example: example, timeVisibility: timeVisibility) {
        open(meal, nil, nil)
      })
    layout.itemSize = CGSize(width: edge, height: edge)
    photos.isScrollEnabled = !example
    photos.isUserInteractionEnabled = !example
    if let gesture { photos.panGestureRecognizer.require(toFail: gesture) }
    setNeedsLayout()
    layoutIfNeeded()
    photos.reloadData()
    photos.layoutIfNeeded()
    let stride = edge + Tokens.Layout.printGap
    let end = max(0, photos.contentSize.width - photos.bounds.width)
    var offset: CGFloat = 0
    if let anchor, let index = meal.dishes.firstIndex(where: { $0.id == anchor.id }) {
      offset = anchor.atEnd ? end : (CGFloat(index) + anchor.fraction) * stride
    } else if startAtEnd {
      offset = end
    }
    photos.setContentOffset(CGPoint(x: min(offset, end), y: 0), animated: false)
    self.onScroll = onScroll
    self.onStop = onStop
  }

  func sourceView(dishID: String, photoID: String) -> UIView? {
    guard let dish = meal?.dishes.first(where: { $0.id == dishID }), dish.photo.id == photoID,
      dish.photo.state == .ready
    else { return nil }
    return photos.visibleCells.compactMap { $0 as? DaysPrintCell }.first {
      $0.dishID == dishID && $0.hasPicture && $0.button.bounds.width > 0
    }?.button
  }

  func photo(at point: CGPoint) -> (DaysMeal, DaysDish, UIView)? {
    guard let meal, let index = photos.indexPathForItem(at: photos.convert(point, from: nil)),
      let cell = photos.cellForItem(at: index) as? DaysPrintCell
    else { return nil }
    return (meal, meal.dishes[index.item], cell.button)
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
    guard let cell = cell as? DaysPrintCell, let meal else { return cell }
    let dish = meal.dishes[indexPath.item]
    cell.configure(dish: dish, image: image(dish.photo, true)) { [weak self, weak cell] in
      self?.open?(meal, dish, cell?.button)
    }
    cell.button.isAccessibilityElement = !example
    return cell
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate { onStop?() }
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { onStop?() }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard let meal, !meal.dishes.isEmpty, edge > 0 else { return }
    let stride = edge + Tokens.Layout.printGap
    let position = max(0, scrollView.contentOffset.x / stride)
    let index = min(Int(position), meal.dishes.count - 1)
    let end = max(0, scrollView.contentSize.width - scrollView.bounds.width)
    onScroll?(
      meal.id,
      .init(
        id: meal.dishes[index].id, fraction: position - CGFloat(index),
        atEnd: end > 0 && scrollView.contentOffset.x > end - 1))
  }
}

private final class DaysPrintCell: UICollectionViewCell {
  let button = UIButton(type: .custom)
  private let picture = UIImageView()
  private let waiting = UIImageView(image: UIImage(resource: .logoSymbol))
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
    waiting.tintColor = UIColor(Color.inkPlaceholder)
    waiting.alpha = 0.35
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
    waiting.frame = bounds.insetBy(dx: bounds.width / 3, dy: bounds.height / 3)
  }

  func configure(dish: DaysDish, image: UIImage?, open: @escaping () -> Void) {
    dishID = dish.id
    contentView.isHidden = false
    picture.image = dish.photo.state == .ready ? image : nil
    waiting.isHidden = picture.image != nil
    backgroundColor = .clear
    button.backgroundColor = UIColor(Color.surface)
    action = open
  }
}
