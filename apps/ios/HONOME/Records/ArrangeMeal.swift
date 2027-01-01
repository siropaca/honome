import HONOMECamera
import HONOMEDesign
import HONOMEShell
import SwiftUI

/// Display data captured by the presenting window. The record layer supplies the adjacent meals
/// and choice resolvers using the same snapshot for every selection in this presentation.
struct ArrangeMealSnapshot: Identifiable {
  struct Dish: Identifiable {
    let cover: RecordMealPrint
    var parts: [RecordMealPrint] = []
    var id: UUID { cover.id }
  }

  struct Meal: Identifiable {
    let id: UUID
    let place: String
    let placeKind: DaysMeal.PlaceKind
    /// Earliest first. The cover of a paired dish still occupies one slot.
    let dishes: [Dish]
  }

  struct Neighbor: Identifiable {
    enum Side: String { case before, after }
    let side: Side
    let meal: Meal
    let asksForPlace: Bool
    var id: UUID { meal.id }
  }

  struct NameChoice: Identifiable {
    let id: UUID
    let name: String
  }

  struct Names {
    let choices: [NameChoice]
    let defaultDish: UUID?
  }

  let meal: Meal
  let neighbors: [Neighbor]
  let names: ([UUID]) -> Names
  var id: UUID { meal.id }
}

struct ArrangeMealStart {
  var selected: [UUID] = []
  var question: ArrangeSelection.Question?
  /// Opens with the alert before the selected dishes become one, for the patterns.
  var confirmsPair = false
  var scrollTo: UUID?
}

/// Each ID is from the opening snapshot. The writer revalidates the choice and expands dish IDs
/// to original item IDs inside the record transaction.
enum ArrangeMealOperation: Equatable {
  case split(dishes: [UUID])
  case move(to: UUID, dishes: [UUID])
  case merge(other: UUID, placeFrom: UUID?)
  case pair(dishes: [UUID], nameFrom: UUID?)
  case apart(dish: UUID)
}

struct ArrangeMeal: View {
  let snapshot: ArrangeMealSnapshot
  private let start: ArrangeMealStart
  private let snapshotRevision: UUID?
  /// Live windows signal layout completion before dismissing. Fixtures dismiss on commit.
  private let resultPlaced: Bool?
  /// A false result keeps the sheet open, with a fresh snapshot if the selection changed.
  let commit: (UUID, ArrangeMealOperation) async -> Bool
  let close: () -> Void
  var shown: () -> Void = {}

  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var selection: ArrangeSelection
  @State private var submitting = false
  @State private var confirmation: Confirmation?
  @State private var confirming = false
  @State private var travel = SheetTravel()
  @State private var regions = CameraRegions()
  @State private var panelSize: ArrangePanel.Measurement?
  @State private var position = ScrollPosition()
  @State private var scroll: ScrollMetrics?
  @State private var extraRoom: CGFloat = 0
  @State private var cells: [UUID: CGRect] = [:]
  @State private var headings: [Heading: CGRect] = [:]
  @State private var focus: Focus?

  private enum Heading { case title, place }

  /// What the alert says before an operation, which cannot be undone.
  private struct Confirmation {
    let operation: ArrangeMealOperation
    let title: String
    var note: String?
    let action: LocalizedStringResource
  }

  private struct Focus: Equatable {
    let id: UUID
    var atTop = false
    var animated = false
    var startingOffset: CGFloat = 0
  }

  nonisolated private struct ScrollMetrics: Equatable, Sendable {
    let offset: CGFloat
    let limit: CGFloat
  }

  private struct Reveal: Equatable {
    let focus: Focus?
    let cell: CGRect?
    let cover: CGFloat
    let viewport: CGFloat
    let top: CGFloat
    let clockTop: CGFloat
    let hasBand: Bool
    let ready: Bool
    let limit: CGFloat?
  }

  init(
    snapshot: ArrangeMealSnapshot, start: ArrangeMealStart = .init(),
    snapshotRevision: UUID? = nil, resultPlaced: Bool? = nil,
    commit: @escaping (UUID, ArrangeMealOperation) async -> Bool,
    close: @escaping () -> Void, shown: @escaping () -> Void = {}
  ) {
    self.snapshot = snapshot
    self.start = start
    self.snapshotRevision = snapshotRevision
    self.resultPlaced = resultPlaced
    self.commit = commit
    self.close = close
    self.shown = shown
    _selection = State(
      initialValue: ArrangeSelection(
        dishes: snapshot.meal.dishes.map(\.id), selected: start.selected,
        question: start.question))
    if let id = start.scrollTo ?? start.selected.last,
      snapshot.meal.dishes.contains(where: { $0.id == id })
    {
      _focus = State(initialValue: Focus(id: id, atTop: start.scrollTo != nil))
    }
  }

  private var hasPanel: Bool {
    selection.scope != .none || !snapshot.neighbors.isEmpty
  }

  private var large: Bool { Tokens.Typography.body.scale(at: textSize) > 1.3 }
  private var offset: CGFloat { scroll?.offset ?? 0 }

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let hasBand = book || posture == .outer
        let contentWidth = size.width - (hasBand ? RecordMealBandLayout.railWidth : 0)
        let fold = book ? regions.divisions.first(where: { $0.height > $0.width }) : nil
        let pageWidth = book ? fold?.minX ?? size.width / 2 - 20 : contentWidth
        let rightStart = fold?.maxX ?? size.width / 2 + 20
        let systemTop = max(safe.safeAreaInsets.top, hasBand ? RecordMealBandLayout.pageTop : 0)
        // On the upright Duo the system controls occupy the upper right. The centered title
        // can keep its normal inset while the close button and scrolling clear that region.
        let top = posture == .innerUpright ? 30 : systemTop
        let bottom = safe.safeAreaInsets.bottom
        let panelLayout = ArrangePanel.Layout(
          size: CGSize(width: book ? contentWidth - rightStart : contentWidth, height: size.height),
          bottom: bottom, textSize: textSize, selected: selection.selected,
          question: selection.question)
        let floats = !book && hasPanel
        let cover = floats ? max(panelSize?.height ?? 0, bottom) : bottom
        let reveal = Reveal(
          focus: focus, cell: focus.flatMap { cells[$0.id] }, cover: cover,
          viewport: size.height, top: top, clockTop: systemTop, hasBand: hasBand,
          ready: !floats || panelSize?.layout == panelLayout, limit: scroll?.limit)

        ZStack(alignment: .topLeading) {
          PaperBackground()
          page(
            width: pageWidth, columns: (posture == .innerUpright ? 4 : 3) - (large ? 1 : 0),
            top: top, clockTop: systemTop, cover: cover, hasBand: hasBand)
          if hasPanel {
            if book {
              panel(book: true, layout: panelLayout)
                .padding(.top, top + Tokens.Space.space4)
                .padding(.leading, rightStart)
            } else {
              panel(book: false, layout: panelLayout)
                .frame(width: contentWidth, height: size.height, alignment: .bottom)
            }
          }
          closeButton
            .position(
              hasBand
                ? RecordMealBandLayout.closePosition(in: size, occlusions: regions.occlusions)
                : CGPoint(x: size.width - 38, y: systemTop + 26))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { CameraRegionReader { regions = $0 } }
        .modifier(
          SheetTravelEffect(
            travel: travel, distance: size.height, canPull: !submitting && offset <= 1,
            pullArea: CGRect(
              x: full.frame(in: .global).minX, y: full.frame(in: .global).minY,
              width: pageWidth, height: top + 52),
            close: close)
        )
        .onChange(of: reveal, initial: true) { _, value in
          if value.ready { revealPhoto(value) }
        }
      }
      .ignoresSafeArea(.container)
    }
    .ignoresSafeArea(.keyboard)
    // The title stays while the alert fades, so the confirmation is not cleared with it.
    .alert(
      Text(verbatim: confirmation?.title ?? ""), isPresented: $confirming, presenting: confirmation
    ) { asked in
      Button(.arrangeAskNo, role: .cancel) {}
        .accessibilityIdentifier("arrange.confirm.no")
      Button(asked.action) { run(asked.operation) }
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("arrange.confirm.yes")
    } message: { asked in
      if let note = asked.note { Text(verbatim: note) }
    }
    .onChange(of: snapshotRevision) {
      confirming = false
      selection = .init(
        dishes: snapshot.meal.dishes.map(\.id), selected: start.selected,
        question: start.question)
      focus = nil
      extraRoom = 0
      position.scrollTo(edge: .top)
    }
    .onChange(of: resultPlaced) {
      if resultPlaced == true { travel.dismiss(reduced: reduced, close: close) }
    }
    .onChange(of: travel.finishedOpening && focus == nil, initial: true) { _, ready in
      if ready {
        shown()
        if start.confirmsPair { perform(.pair) }
      }
    }
  }

  private func page(
    width: CGFloat, columns: Int, top: CGFloat, clockTop: CGFloat, cover: CGFloat, hasBand: Bool
  ) -> some View {
    let margin = Tokens.Layout.screenMargin
    let gap = Tokens.Layout.printGap
    let edge = max(0, (width - 2 * margin - CGFloat(columns - 1) * gap) / CGFloat(columns))
    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Text(.arrangeTitle)
          .textStyle(Tokens.Typography.body, placeCap: 1.2)
          .fontWeight(.semibold)
          .lineLimit(1)
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named("arrange.content"))
          } action: {
            headings[.title] = $0
          }
          .padding(.horizontal, hasBand ? 0 : 52)
          .frame(maxWidth: .infinity)
          .frame(height: 52)
          .accessibilityIdentifier("arrange.title")
        Text(verbatim: snapshot.meal.place)
          .textStyle(Tokens.DaysText.place)
          .foregroundStyle(snapshot.meal.placeKind == .none ? Color.inkPlaceholder : .ink)
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named("arrange.content"))
          } action: {
            headings[.place] = $0
          }
          .padding(.top, Tokens.DaysLayout.mealNav - 52)
          .padding(.bottom, space(Tokens.Space.space3))
        // Lay out every row so a starting photo has a position before any scrolling.
        // The prints themselves are loaded only as their cells become visible.
        Grid(
          alignment: .topLeading, horizontalSpacing: gap,
          verticalSpacing: space(Tokens.Space.space4)
        ) {
          ForEach(Array(stride(from: 0, to: snapshot.meal.dishes.count, by: columns)), id: \.self) {
            start in
            GridRow(alignment: .top) {
              ForEach(start..<min(start + columns, snapshot.meal.dishes.count), id: \.self) {
                index in
                let dish = snapshot.meal.dishes[index]
                photo(dish, index: index, edge: edge)
                  .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named("arrange.content"))
                  } action: {
                    cells[dish.id] = $0
                  }
              }
            }
          }
        }
      }
      .padding(.top, top)
      .padding(.horizontal, margin)
      .padding(.bottom, cover + space(Tokens.Space.space5) + extraRoom)
      .frame(width: width, alignment: .topLeading)
      .coordinateSpace(.named("arrange.content"))
    }
    .scrollPosition($position)
    .onScrollGeometryChange(for: ScrollMetrics.self) {
      ScrollMetrics(
        offset: $0.contentOffset.y + $0.contentInsets.top,
        limit: max(
          0,
          $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom
            - $0.containerSize.height))
    } action: {
      scroll = $1
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .frame(width: width)
    .mask(alignment: .top) {
      if !hasBand && offset > 8 {
        VStack(spacing: 0) {
          Color.clear.frame(height: max(0, clockTop - 12))
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
            .frame(height: 12)
          Color.black
        }
      } else {
        Color.black
      }
    }
  }

  private func photo(_ dish: ArrangeMealSnapshot.Dish, index: Int, edge: CGFloat) -> some View {
    let chosen = selection.contains(dish.id)
    let asking = selection.question != nil
    return Button {
      guard travel.acceptsAction, !submitting, !asking else { return }
      if selection.toggle(dish.id) {
        focus = Focus(id: dish.id, animated: !reduced, startingOffset: max(0, offset))
      } else if focus?.id == dish.id {
        focus = nil
      }
    } label: {
      VStack(alignment: .leading, spacing: space(Tokens.Space.space2)) {
        ArrangePrint(print: dish.cover, edge: edge, loadsWhenVisible: true)
          .overlay {
            if chosen {
              RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto).fill(.paper.opacity(0.32))
            }
          }
          .overlay(alignment: .bottomLeading) {
            if let second = dish.parts.dropFirst().first {
              ArrangePrint(print: second, edge: 36, loadsWhenVisible: true)
                .overlay {
                  if dish.parts.count > 2 {
                    ArrangeMoreLabel(count: dish.parts.count - 2)
                      .foregroundStyle(.white)
                      .frame(maxWidth: .infinity, maxHeight: .infinity)
                      .background(
                        .black.opacity(0.45), in: .rect(cornerRadius: Tokens.Radius.radiusPhoto))
                  }
                }
                .overlay {
                  RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
                    .strokeBorder(.paper, lineWidth: Tokens.Line.noteRule)
                }
                .padding(Tokens.Space.space1)
            }
          }
          .overlay(alignment: .bottomTrailing) {
            if !asking || chosen {
              let fill = chosen ? Color.black.opacity(0.92) : Color.black.opacity(0.24)
              Circle()
                .fill(fill)
                .overlay {
                  Circle().strokeBorder(.white, lineWidth: Tokens.Line.noteRule)
                }
                .overlay {
                  if chosen { RecordPlaceGlyph(kind: .check, size: 15).foregroundStyle(.white) }
                }
                .frame(width: 24, height: 24)
                .padding(7)
            }
          }
        ArrangeDishName(name: dish.cover.name, lines: 2)
      }
      .frame(width: edge, alignment: .leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .allowsHitTesting(!asking && !submitting)
    .accessibilityIdentifier("arrange.photo.\(index)")
    .id(dish.id)
  }

  private func panel(book: Bool, layout: ArrangePanel.Layout) -> some View {
    ArrangePanel(
      snapshot: snapshot, selection: selection, book: book, large: large,
      layout: layout,
      back: { selection.back() },
      action: perform, measured: { panelSize = $0 }
    )
    .allowsHitTesting(!submitting)
  }

  private var closeButton: some View {
    Button {
      guard !submitting else { return }
      travel.dismiss(reduced: reduced, close: close)
    } label: {
      Image(.cameraCloseGlyph)
        .renderingMode(.template).resizable().frame(width: 20, height: 20)
        .foregroundStyle(.ink)
        .frame(width: 44, height: 44)
        .recordGlass()
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .allowsHitTesting(!submitting)
    .accessibilityIdentifier("arrange.close")
  }

  /// The panel is allowed to keep its size. Scroll only as far as needed to uncover the selected
  /// photo and its name, adding room at the end of the page when it would otherwise run out.
  private func revealPhoto(_ reveal: Reveal) {
    guard let focus = reveal.focus, let limit = reveal.limit, let cell = reveal.cell else {
      return
    }
    let topEdge = reveal.top + Tokens.DaysLayout.mealNav
    var target =
      focus.atTop
      ? max(0, cell.minY - topEdge)
      : max(focus.startingOffset, cell.maxY + Tokens.Space.space2 + reveal.cover - reveal.viewport)
    if !focus.atTop && target <= focus.startingOffset {
      self.focus = nil
      return
    }
    if !focus.atTop && !reveal.hasBand {
      let clockStart = reveal.clockTop - 12
      let clockEnd = reveal.clockTop + 48
      let titleSpans = headings.values.map { $0.minY...$0.maxY }
      let photoSpans = cells.flatMap { id, frame -> [ClosedRange<CGFloat>] in
        let photoBottom = frame.minY + frame.width
        let circle = (photoBottom - 31)...(photoBottom - 7)
        if selection.contains(id) { return [circle, photoBottom...max(photoBottom, frame.maxY)] }
        return selection.question == nil ? [circle] : []
      }
      for span in (titleSpans + photoSpans).sorted(by: { $0.lowerBound < $1.lowerBound })
      where span.lowerBound < target + clockEnd && span.upperBound > target + clockStart {
        target = span.upperBound - clockStart
      }
    }

    // ScrollGeometry reports the additional room after layout, so the command cannot be clamped
    // against the old content height.
    if target > limit + 0.5 {
      extraRoom += target - limit + 1
      return
    }
    Task { @MainActor in
      guard self.focus == focus else { return }
      withAnimation(
        focus.animated ? .easeOut(duration: Tokens.Motion.QuietMotion.enterMs / 1000) : nil
      ) {
        position.scrollTo(y: target)
      }
      self.focus = nil
    }
  }

  private func perform(_ button: ArrangePanel.Action) {
    guard travel.acceptsAction, !submitting, !confirming else { return }
    let dishes = selection.selected
    switch button {
    case .split:
      confirm(
        .split(dishes: dishes), title: counted(dishes.count, .arrangeAskSplit),
        action: .arrangeSplitYes)
    case .move(let id):
      guard let other = snapshot.neighbors.first(where: { $0.id == id }) else { return }
      confirm(
        .move(to: id, dishes: dishes),
        title: counted(
          dishes.count, other.side == .before ? .arrangeAskMoveBefore : .arrangeAskMoveAfter),
        note: placed(other, .arrangeMoveNote), action: .arrangeMoveYes)
    case .merge(let other):
      if other.asksForPlace {
        selection.ask(.place(other: other.id))
        return
      }
      confirm(
        .merge(other: other.id, placeFrom: nil),
        title: String(
          localized: other.side == .before ? .arrangeAskMergeBefore : .arrangeAskMergeAfter),
        note: placed(other, .arrangeMergeNote), action: .arrangeMerge)
    case .pair:
      let names = snapshot.names(dishes)
      if names.choices.count > 1 {
        selection.ask(.name)
        return
      }
      confirm(
        .pair(dishes: dishes, nameFrom: names.defaultDish),
        title: counted(dishes.count, .arrangeAskPair), action: .arrangePairYes)
    case .apart(let id):
      let parts = snapshot.meal.dishes.first { $0.id == id }?.parts.count ?? 0
      confirm(
        .apart(dish: id), title: String(localized: .arrangeAskApart),
        note: counted(parts, .arrangeApartNote), action: .arrangeApartYes)
    // An answer at the foot, with a way back beside it, is the confirmation itself.
    case .place(let other, let place): run(.merge(other: other, placeFrom: place))
    case .name(let dish): run(.pair(dishes: dishes, nameFrom: dish))
    }
  }

  private func confirm(
    _ operation: ArrangeMealOperation, title: String, note: String? = nil,
    action: LocalizedStringResource
  ) {
    confirmation = .init(operation: operation, title: title, note: note, action: action)
    confirming = true
  }

  private func counted(_ count: Int, _ suffix: LocalizedStringResource) -> String {
    "\(count)\(String(localized: suffix))"
  }

  /// Says which meal the other one is. A meal without a place has nothing to be told by.
  private func placed(
    _ other: ArrangeMealSnapshot.Neighbor, _ suffix: LocalizedStringResource
  ) -> String? {
    guard other.meal.placeKind != .none else { return nil }
    let open = "「"  // check-literals: allow quotation mark
    return "\(open)\(other.meal.place)\(String(localized: suffix))"
  }

  private func run(_ operation: ArrangeMealOperation) {
    guard travel.acceptsAction, !submitting else { return }
    submitting = true
    Task {
      if await commit(snapshot.id, operation) {
        if resultPlaced == nil { travel.dismiss(reduced: reduced, close: close) }
      } else {
        submitting = false
      }
    }
  }

  private func space(_ base: CGFloat) -> CGFloat {
    Tokens.Space.scaled(base, at: textSize)
  }
}
