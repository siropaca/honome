import HONOMEDesign
import SwiftUI

enum DaysField {
  case name, memo
}

struct DaysReviewActions {
  var photo: (DaysMeal, DaysDish, CGRect, @escaping () -> CGRect?) -> Void = { _, _, _, _ in }
  var edit: (DaysMeal, DaysDish, DaysField?) -> Void = { _, _, _ in }
  var feeling: (DaysMeal, DaysDish, CGRect) -> Void = { _, _, _ in }
  var fixtureMenu: String?
  var fixtureFeeling: String?
}

final class DaysReviewController: UIViewController, UIScrollViewDelegate {
  private struct Row {
    let id: String
    let photo: UIButton
    let words: UIHostingController<AnyView>
    let bright: Bool?
    var ratio: CGFloat
  }

  private let paper = UIHostingController(rootView: PaperBackground())
  private let accessoryPaper = DaysAccessoryPaper()
  private let head = UIHostingController(rootView: AnyView(EmptyView()))
  private let pinned = UIHostingController(rootView: AnyView(EmptyView()))
  let scroll = UIScrollView()
  private let waitingCaption = UILabel()
  private let bottomEdge = DaysBottomScrollEdge()
  private var rows: [Row] = []
  private var laidOutWidth: CGFloat = 0
  private var laidOutHeight: CGFloat = 0
  private var headEnd: CGFloat = 0
  private var pinnedHeight: CGFloat = 0
  private var lastTop: CGFloat = -1
  private var lastBottom: CGFloat = -1
  private var style: UIStatusBarStyle = .default
  private var firstLayout = true
  private var openedFixtureFeeling = false
  private var needsReflow = true
  private var pendingAnchor: Anchor?
  private var textSize: DynamicTypeSize = .large
  private var day: DaysDate
  private var meal: DaysMeal
  private let image: DaysImage
  private let startDish: String?
  private let startsPinned: Bool
  var actions = DaysReviewActions()
  var isTabReview = false
  var onDetach: (() -> Void)?
  var showsGrain = true
  var accessoryTop: CGFloat? {
    didSet { if oldValue != accessoryTop { viewIfLoaded?.setNeedsLayout() } }
  }
  var book = false {
    didSet {
      if oldValue != book {
        needsReflow = true
        viewIfLoaded?.setNeedsLayout()
      }
    }
  }

  init(
    day: DaysDate, meal: DaysMeal, startDish: String?, startsPinned: Bool,
    image: @escaping DaysImage
  ) {
    self.day = day
    self.meal = meal
    self.startDish = startDish
    self.startsPinned = startsPinned
    self.image = image
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override var preferredStatusBarStyle: UIStatusBarStyle { style }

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
    view.accessibilityIdentifier = "days.review"
    scroll.accessibilityIdentifier = "days.review.scroll"
    scroll.showsVerticalScrollIndicator = false
    scroll.contentInsetAdjustmentBehavior = .never
    scroll.bottomEdgeEffect.style = .soft
    setContentScrollView(scroll, for: .bottom)
    scroll.delegate = self
    install(paper, in: view)
    view.addSubview(scroll)
    view.addSubview(accessoryPaper)
    waitingCaption.text = String(localized: .daysPhotoLoading)
    waitingCaption.textColor = UIColor(Color.ink)
    waitingCaption.textAlignment = .center
    waitingCaption.accessibilityIdentifier = "days.review.photoLoading"
    scroll.addSubview(waitingCaption)
    install(head, in: scroll)
    install(pinned, in: view)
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
    guard self.day.title != day.title || self.meal != meal else { return }
    self.day = day
    self.meal = meal
    if isViewLoaded {
      pendingAnchor = anchor()
      rebuild()
    }
  }

  private func install<Content: View>(_ host: UIHostingController<Content>, in parent: UIView) {
    host.view.backgroundColor = .clear
    host.safeAreaRegions = []
    addChild(host)
    parent.addSubview(host.view)
    host.didMove(toParent: self)
  }

  private func rebuild() {
    for row in rows {
      row.words.willMove(toParent: nil)
      row.words.view.removeFromSuperview()
      row.words.removeFromParent()
      row.photo.removeFromSuperview()
    }
    rows = meal.dishes.map(makeRow)
    scroll.bringSubviewToFront(waitingCaption)
    let title = Text(verbatim: meal.place)
      .foregroundStyle(meal.placeKind == .none ? .inkPlaceholder : .ink)
    let when = Text(verbatim: day.title + " · " + meal.time)
      .foregroundStyle(.inkSecondary)
    head.rootView = AnyView(
      VStack(alignment: .leading, spacing: 0) {
        when.textStyle(Tokens.Typography.footnote)
        title.textStyle(Tokens.DaysText.mealTitle)
      }
      .padding(.horizontal, Tokens.Layout.screenMargin)
      // This spacing belongs to the photo boundary, after any meal note.
      .padding(.bottom, Tokens.Space.space3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityIdentifier("days.review.head"))
    pinned.rootView = AnyView(
      Button { [weak self] in
        self?.toTop()
      } label: {
        VStack(alignment: .leading, spacing: 0) {
          title.textStyle(Tokens.Typography.name)
            .fontWeight(.semibold).lineLimit(1)
          Text(verbatim: day.title + " " + meal.time)
            .foregroundStyle(.inkSecondary)
            .textStyle(Tokens.Typography.caption)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, book ? Tokens.Layout.screenMargin : 66)
        .padding(.trailing, Tokens.Layout.screenMargin)
        .padding(.bottom, Tokens.Space.space1)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("days.review.pinned")
      .background { PaperBackground().environment(\.showsPaperGrain, showsGrain) })
    needsReflow = true
    view.setNeedsLayout()
  }

  private func makeRow(_ dish: DaysDish) -> Row {
    let photo = UIButton(type: .custom)
    photo.accessibilityIdentifier = "days.review.photo"
    photo.clipsToBounds = true
    let original = image(dish.photo, false)
    if let original {
      let picture = UIImageView(image: original)
      picture.translatesAutoresizingMaskIntoConstraints = false
      picture.contentMode = .scaleAspectFill
      photo.addSubview(picture)
      NSLayoutConstraint.activate([
        picture.topAnchor.constraint(equalTo: photo.topAnchor),
        picture.bottomAnchor.constraint(equalTo: photo.bottomAnchor),
        picture.leadingAnchor.constraint(equalTo: photo.leadingAnchor),
        picture.trailingAnchor.constraint(equalTo: photo.trailingAnchor),
      ])
      let badge = UIView()
      let glyph = UIImageView(image: UIImage(resource: .mealZoomGlyph))
      badge.translatesAutoresizingMaskIntoConstraints = false
      glyph.translatesAutoresizingMaskIntoConstraints = false
      badge.isUserInteractionEnabled = false
      badge.backgroundColor = UIColor(Color.paper).withAlphaComponent(0.88)
      badge.layer.cornerRadius = 14
      glyph.tintColor = UIColor(Color.ink)
      glyph.contentMode = .scaleAspectFit
      badge.addSubview(glyph)
      photo.addSubview(badge)
      NSLayoutConstraint.activate([
        badge.trailingAnchor.constraint(equalTo: photo.trailingAnchor, constant: -8),
        badge.bottomAnchor.constraint(equalTo: photo.bottomAnchor, constant: -8),
        badge.widthAnchor.constraint(equalToConstant: 28),
        badge.heightAnchor.constraint(equalTo: badge.widthAnchor),
        glyph.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
        glyph.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        glyph.widthAnchor.constraint(equalToConstant: 16),
        glyph.heightAnchor.constraint(equalTo: glyph.widthAnchor),
      ])
      photo.addAction(UIAction { [weak self] _ in self?.openPhoto(dish.id) }, for: .touchUpInside)
    } else {
      let waiting = UIImageView(image: UIImage(resource: .logoSymbol))
      waiting.translatesAutoresizingMaskIntoConstraints = false
      waiting.tintColor = UIColor(Color.rule)
      waiting.contentMode = .scaleAspectFit
      photo.backgroundColor = UIColor(Color.surface)
      photo.addSubview(waiting)
      NSLayoutConstraint.activate([
        waiting.centerXAnchor.constraint(equalTo: photo.centerXAnchor),
        waiting.centerYAnchor.constraint(equalTo: photo.centerYAnchor),
        waiting.widthAnchor.constraint(
          equalTo: photo.widthAnchor,
          multiplier: DaysWaitingPhoto.markShare
            * min(1, 1 / max(dish.photo.aspectRatio, 0.1))),
        waiting.heightAnchor.constraint(equalTo: waiting.widthAnchor),
      ])
      photo.isEnabled = false
      photo.accessibilityIdentifier = "days.review.waitingPhoto"
    }
    scroll.addSubview(photo)
    let words = UIHostingController(
      rootView: AnyView(
        DaysReviewWords(
          dish: dish, fixedMenu: actions.fixtureMenu == dish.id,
          edit: { [weak self] field in
            guard let self else { return }
            self.actions.edit(self.meal, dish, field)
          },
          feeling: { [weak self] frame in
            guard let self else { return }
            self.actions.feeling(self.meal, dish, frame)
          })))
    install(words, in: scroll)
    return Row(
      id: dish.id, photo: photo, words: words,
      bright: original?.cgImage.map(DishCardController.brightTop),
      ratio: max(0.1, dish.photo.aspectRatio))
  }

  func photoRect(_ id: String, in destination: UIView?) -> CGRect? {
    guard let photo = rows.first(where: { $0.id == id })?.photo,
      photo.bounds.width > 0
    else { return nil }
    return photo.convert(photo.bounds, to: destination)
  }

  func openPhoto(_ id: String) {
    guard let dish = meal.dishes.first(where: { $0.id == id }), dish.photo.state == .ready,
      let source = photoRect(id, in: nil)
    else { return }
    actions.photo(meal, dish, source, { [weak self] in self?.photoRect(id, in: nil) })
  }

  private func toTop() {
    scroll.setContentOffset(.zero, animated: !UIAccessibility.isReduceMotionEnabled)
  }

  private struct Anchor {
    let id: String
    let progress: CGFloat
    let neighbors: [String]
  }

  private func anchor() -> Anchor? {
    let y = scroll.contentOffset.y + pinnedHeight
    guard y >= headEnd,
      let index = rows.firstIndex(where: { $0.photo.frame.maxY + $0.words.view.bounds.height > y })
    else { return nil }
    let row = rows[index]
    let frame = row.photo.frame
    return .init(
      id: row.id, progress: (y - frame.minY) / max(1, frame.height),
      neighbors: Array(rows.dropFirst(index + 1).prefix(1).map(\.id))
        + rows.prefix(index).suffix(1).map(\.id))
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    paper.view.frame = view.bounds
    scroll.frame = view.bounds
    accessoryPaper.place(accessoryTop: book ? nil : accessoryTop)
    reflowIfNeeded()
    if isTabReview { bottomEdge.connect(scroll, from: self) }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if isTabReview { bottomEdge.detachAccessory() }
  }

  private func reflowIfNeeded() {
    let width = view.bounds.width
    let height = view.bounds.height
    let windowTop = max(
      0,
      (view.window?.safeAreaInsets.top ?? 0)
        - view.convert(CGPoint.zero, to: nil).y)
    let top = max(windowTop, book ? 24 : 0)
    let bottom = height - view.accessoryBoundary(accessoryTop)
    guard width > 0, height > 0,
      needsReflow || width != laidOutWidth || height != laidOutHeight || top != lastTop
        || bottom != lastBottom
    else { return }
    let at = pendingAnchor ?? anchor()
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
    let bar = navigationController?.navigationBar
    let barBottom = bar.map { $0.convert($0.bounds, to: view).maxY } ?? 0
    let begin = book ? top : max(top, barBottom, view.safeAreaInsets.top)
    let headHeight = measuredHeight(of: head)
    head.view.frame = CGRect(x: 0, y: begin, width: width, height: headHeight)
    headEnd = begin + headHeight
    let name = Tokens.Typography.name
    let caption = Tokens.Typography.caption
    pinnedHeight =
      top
      + ceil(name.lineHeight * name.scale(at: size) + caption.lineHeight * caption.scale(at: size))
      + Tokens.Space.space3
    pinned.view.frame = CGRect(x: 0, y: 0, width: width, height: pinnedHeight)
    var y = headEnd
    for row in rows {
      let depth = width / row.ratio
      row.photo.frame = CGRect(x: 0, y: y, width: width, height: depth)
      y += depth
      let words = measuredHeight(of: row.words)
      row.words.view.frame = CGRect(x: 0, y: y, width: width, height: words)
      y += words
    }
    let selected = rows.first(where: { $0.id == startDish }) ?? rows.first
    let waiting = selected?.photo
    waitingCaption.isHidden = waiting?.isEnabled != false
    if let waiting, !waiting.isEnabled {
      let style = Tokens.Typography.footnote
      waitingCaption.font = .systemFont(ofSize: style.size * style.scale(at: size))
      waitingCaption.frame = waiting.frame
    }
    let lastStart = rows.last?.photo.frame.minY ?? 0
    scroll.contentSize = CGSize(
      width: width, height: max(y + bottom, lastStart - pinnedHeight + view.bounds.height))
    if firstLayout {
      firstLayout = false
      if let startDish, startDish != rows.first?.id,
        let row = rows.first(where: { $0.id == startDish })
      {
        let remainder = startsPinned ? max(0, row.photo.frame.height - 120) : 0
        scroll.contentOffset.y = row.photo.frame.minY - pinnedHeight + remainder
      }
    } else if let at {
      let ids = [at.id] + at.neighbors
      if let row = ids.lazy.compactMap({ id in self.rows.first(where: { $0.id == id }) }).first {
        scroll.contentOffset.y = max(
          0, row.photo.frame.minY + row.photo.frame.height * at.progress - pinnedHeight)
      }
    }
    scrollViewDidScroll(scroll)
    if !openedFixtureFeeling, let id = actions.fixtureFeeling,
      let dish = meal.dishes.first(where: { $0.id == id }),
      let row = rows.first(where: { $0.id == id })
    {
      openedFixtureFeeling = true
      let frame = row.words.view.convert(row.words.view.bounds, to: nil).offsetBy(dx: 0, dy: 40)
      Task { @MainActor [weak self] in
        guard let self else { return }
        actions.feeling(meal, dish, frame)
      }
    }
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    let y = scroll.contentOffset.y
    pinned.view.isHidden = y + pinnedHeight < headEnd - 1 || y <= 0
    let photo = rows.first { $0.photo.frame.minY <= y && $0.photo.frame.maxY > y }
    let bright = !book && pinned.view.isHidden ? photo?.bright : nil
    let next = bright.map { $0 ? UIStatusBarStyle.darkContent : .lightContent } ?? .default
    if style != next {
      style = next
      setNeedsStatusBarAppearanceUpdate()
      navigationController?.setNeedsStatusBarAppearanceUpdate()
    }
  }
}

private struct DaysReviewWords: View {
  let dish: DaysDish
  let fixedMenu: Bool
  let edit: (DaysField?) -> Void
  let feeling: (CGRect) -> Void
  @State private var line: CGRect = .zero

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: Tokens.Space.space2) {
        Button {
          edit(.name)
        } label: {
          DishNameLine(name: dish.name ?? "", reviewing: true)
            .padding(.vertical, Tokens.Space.space5 / 2)
            .frame(minHeight: 44, alignment: .topLeading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("days.review.name")
        Spacer(minLength: 0)
        Menu {
          Button {
            edit(nil)
          } label: {
            Label(.dishEdit, systemImage: "pencil")
          }
          .accessibilityIdentifier("record.dish.edit")
        } label: {
          RecordMealDots()
            .frame(width: 44, height: 44, alignment: .trailing)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("days.review.more")
        .overlay(alignment: .bottomTrailing) {
          if fixedMenu {
            Button {
              edit(nil)
            } label: {
              Label(.dishEdit, systemImage: "pencil")
                .textStyle(Tokens.Typography.body)
                .foregroundStyle(.ink)
                .padding(.horizontal, Tokens.Space.space5)
                .frame(width: 174, height: 48, alignment: .leading)
                .glassEffect(in: .capsule)
            }
            .buttonStyle(.plain)
            .offset(y: 48)
          }
        }
      }
      .zIndex(fixedMenu ? 1 : 0)
      DishFeelingLine(feeling: dish.feeling) { feeling(line) }
        .onGeometryChange(for: CGRect.self) {
          $0.frame(in: .global)
        } action: {
          line = $0
        }
      if let memo = dish.memo, !memo.isEmpty {
        Button {
          edit(.memo)
        } label: {
          Text(verbatim: memo).textStyle(Tokens.Typography.subhead).foregroundStyle(.ink)
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("days.review.memo")
        .padding(.bottom, Tokens.Space.space2)
      }
    }
    .padding(.horizontal, Tokens.Layout.screenMargin)
    .padding(.bottom, Tokens.Space.space8)
  }
}
