import HONOMEDesign
import HONOMEShell
import SwiftUI

struct ArrangePanel: View {
  nonisolated struct Layout: Equatable, Sendable {
    let size: CGSize
    let bottom: CGFloat
    let textSize: DynamicTypeSize
    let selected: [UUID]
    let question: ArrangeSelection.Question?
  }

  nonisolated struct Measurement: Equatable, Sendable {
    let layout: Layout
    let height: CGFloat
  }

  enum Action {
    case split
    case move(UUID)
    case merge(ArrangeMealSnapshot.Neighbor)
    case place(other: UUID, from: UUID)
    case pair
    case name(UUID)
    case apart(UUID)
  }

  let snapshot: ArrangeMealSnapshot
  let selection: ArrangeSelection
  let book: Bool
  let large: Bool
  let layout: Layout
  let back: () -> Void
  let action: (Action) -> Void
  let measured: (Measurement) -> Void

  @Environment(\.dynamicTypeSize) private var textSize
  @State private var contentSize: Measurement?

  private var width: CGFloat { layout.size.width }
  private var height: CGFloat { layout.size.height }
  private var bottom: CGFloat { layout.bottom }

  private var chosen: [ArrangeMealSnapshot.Dish] {
    snapshot.meal.dishes.filter { selection.contains($0.id) }
  }

  private var sidePadding: CGFloat { space(Tokens.Space.space4) }

  var body: some View {
    if book {
      scroll
        .frame(height: max(0, height - bottom - 56), alignment: .top)
        .padding(.horizontal, Tokens.Layout.screenMargin)
        .frame(width: width)
    } else {
      let outerInset = Tokens.Space.space2
      let corner = bottom > 0 ? Tokens.Radius.radiusDock : Tokens.Radius.radiusDockFlush
      let shape = RoundedRectangle(cornerRadius: corner)
      let topInset = sidePadding
      let bottomInset = max(bottom - outerInset, space(Tokens.Space.space3))
      let limit = max(1, 0.62 * height - topInset - bottomInset)
      let scrollHeight = min(limit, contentSize?.height ?? 0)
      let measurement =
        contentSize?.layout == layout
        ? Measurement(
          layout: layout, height: scrollHeight + topInset + bottomInset + 2 * outerInset)
        : nil
      scroll
        .frame(height: scrollHeight)
        .padding(.top, topInset)
        .padding(.bottom, bottomInset)
        .padding(.horizontal, sidePadding)
        .frame(width: min(max(0, width - 2 * outerInset), Tokens.Layout.controlMaxWidth))
        .background { PaperBackground().clipShape(shape) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.rule, lineWidth: Tokens.Line.hairline) }
        .paperShadow(
          opacity: Tokens.SurfaceShadow.ArrangeDock.opacity,
          radius: Tokens.SurfaceShadow.ArrangeDock.radius, y: Tokens.SurfaceShadow.ArrangeDock.y
        )
        .padding(outerInset)
        .onChange(of: measurement, initial: true) { _, value in
          if let value { measured(value) }
        }
    }
  }

  private var scroll: some View {
    ScrollView {
      panelContents
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.ink)
        .onGeometryChange(for: Measurement.self) {
          Measurement(layout: layout, height: $0.size.height)
        } action: {
          contentSize = $0
        }
        .id(selection.question)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
  }

  @ViewBuilder private var panelContents: some View {
    switch selection.question {
    case .place(let other):
      if let meal = snapshot.neighbors.first(where: { $0.id == other })?.meal {
        placePanel(meal)
      }
    case .name:
      namePanel
    case nil:
      if selection.scope == .none {
        mergePanel
      } else {
        chosenPanel
      }
    }
  }

  private var mergePanel: some View {
    VStack(alignment: .leading, spacing: 0) {
      panelTitle(.arrangeWholeMeals)
      ForEach(snapshot.mergeable) { neighbor in
        HStack(spacing: space(Tokens.Space.space3)) {
          prints(of: neighbor)
          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: neighbor.meal.place)
              .textStyle(Tokens.Typography.name, face: .minchoBold)
              .foregroundStyle(neighbor.meal.placeKind.isMuted ? Color.inkPlaceholder : .ink)
              .lineLimit(1)
            Text(neighbor.side == .before ? .arrangeBefore : .arrangeAfter)
              .textStyle(Tokens.Typography.footnote)
              .foregroundStyle(.inkSecondary)
            if neighbor.recorded { recordedNote }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          textButton(.arrangeMerge, id: "arrange.merge.\(neighbor.side.rawValue)") {
            action(.merge(neighbor))
          }
        }
        .frame(minHeight: 64)
      }
    }
  }

  private func prints(of neighbor: ArrangeMealSnapshot.Neighbor) -> some View {
    HStack(spacing: Tokens.Space.space1) {
      ForEach(neighbor.meal.dishes.prefix(large ? 1 : 2)) { dish in
        ArrangePrint(print: dish.cover, edge: Tokens.Touch.touchLeast)
      }
    }
  }

  private var recordedNote: some View {
    Text(.arrangeRecorded)
      .textStyle(Tokens.Typography.footnote)
      .foregroundStyle(.inkSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// Offers the two places when merging requires an explicit choice.
  private func placePanel(_ other: ArrangeMealSnapshot.Meal) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      let shops = snapshot.meal.placeKind == .shop && other.placeKind == .shop
      panelTitle(shops ? .arrangeWhichShop : .arrangeWhichPlace, back: back)
      VStack(spacing: space(Tokens.Space.space2)) {
        ForEach([snapshot.meal, other]) { meal in
          tile(
            id: "arrange.place.\(meal.id.uuidString)",
            action: .place(other: other.id, from: meal.id)
          ) {
            switch meal.placeKind {
            case .home: symbol(.home)
            case .shop: symbol(.shop)
            case .area, .locating, .none: symbol(.pin)
            }
          } label: {
            optionLabel(meal.place)
          }
        }
      }
      .padding(.top, space(Tokens.Space.space1))
    }
  }

  private var namePanel: some View {
    VStack(alignment: .leading, spacing: 0) {
      panelTitle(.arrangeWhichName, back: back)
      VStack(spacing: space(Tokens.Space.space2)) {
        ForEach(snapshot.names(selection.selected).choices) { choice in
          tile(id: "arrange.name.\(choice.id.uuidString)", action: .name(choice.id)) {
            EmptyView()
          } label: {
            optionLabel(choice.name)
          }
        }
      }
      .padding(.top, space(Tokens.Space.space1))
    }
  }

  private var chosenPanel: some View {
    let dishes = chosen
    let splits =
      switch snapshot.leaving {
      case .some: selection.scope == .partial
      case .all: true
      case .none: false
      }
    let moves = splits || !snapshot.neighbors.isEmpty
    return VStack(alignment: .leading, spacing: 0) {
      if moves {
        VStack(spacing: space(Tokens.Space.space2)) {
          if splits {
            tile(id: "arrange.action.split", action: .split) {
              symbol(.split)
            } label: {
              actionLabel(.arrangeSplit)
            }
          }
          if !snapshot.neighbors.isEmpty {
            let gap = Tokens.Space.space2
            let nameWidth = snapshot.neighbors.reduce(CGFloat.zero) { width, neighbor in
              width + moveTileMinimum(neighbor, splits: splits)
            }
            let sideBySide =
              !large && nameWidth + gap <= width - 2 * (Tokens.Space.space2 + sidePadding)
            let layout =
              sideBySide
              ? AnyLayout(HStackLayout(spacing: gap))
              : AnyLayout(VStackLayout(spacing: gap))
            layout {
              ForEach(snapshot.neighbors) { moveTile($0, splits: splits, beside: sideBySide) }
            }
          }
        }
      }
      if dishes.count > 1
        || (dishes.count == 1
          && (selection.scope == .partial || dishes.first?.parts.count ?? 0 > 1))
      {
        if moves {
          PaperRule()
            .padding(.vertical, space(Tokens.Space.space3))
        }
        Group {
          if dishes.count > 1 {
            pairTile(dishes)
          } else if let dish = dishes.first, dish.parts.count > 1 {
            apartTile(dish)
          } else {
            Text(.arrangePairNeeds)
              .textStyle(Tokens.Typography.footnote)
              .foregroundStyle(.inkSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.top, moves ? 0 : space(Tokens.Space.space1))
      }
    }
  }

  /// Names the operation and its destination based on the current selection.
  private func moveLabel(_ neighbor: ArrangeMealSnapshot.Neighbor, splits: Bool)
    -> LocalizedStringResource
  {
    switch (neighbor.side, splits) {
    case (.before, true): .arrangeMoveBefore
    case (.after, true): .arrangeMoveAfter
    case (.before, false): .arrangeMergeBefore
    case (.after, false): .arrangeMergeAfter
    }
  }

  /// Reserves room for the label before allowing adjacent destinations side by side.
  private func moveTileMinimum(_ neighbor: ArrangeMealSnapshot.Neighbor, splits: Bool) -> CGFloat {
    let type = Tokens.Typography.subhead
    let count = String(localized: moveLabel(neighbor, splits: splits)).count
    return 2 * Tokens.Space.space2 + iconSize + Tokens.Layout.iconLabelGap + CGFloat(count)
      * type.size
      * type.scale(at: textSize)
  }

  /// Shows a destination, its place, and the operation that uses it.
  private func moveTile(
    _ neighbor: ArrangeMealSnapshot.Neighbor, splits: Bool, beside: Bool
  ) -> some View {
    let title = Tokens.Typography.subhead
    let place = Tokens.Typography.caption
    let height =
      2 * Tokens.Space.space2 + title.lineHeight * title.scale(at: textSize)
      + place.lineHeight * place.scale(at: textSize)
    return tile(
      id: "arrange.action.\(neighbor.side.rawValue)",
      action: splits ? .move(neighbor.id) : .merge(neighbor),
      minHeight: max(Tokens.Touch.buttonHeight, height)
    ) {
      symbol(neighbor.side == .before ? .arrowLeft : .arrowRight)
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        actionLabel(moveLabel(neighbor, splits: splits))
        Text(verbatim: neighbor.meal.place)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .lineLimit(1)
          .frame(
            minHeight: Tokens.Typography.caption.lineHeight
              * Tokens.Typography.caption.scale(at: textSize))
        if neighbor.recorded {
          HStack(spacing: space(Tokens.Space.space2)) {
            prints(of: neighbor)
            recordedNote
          }
          .padding(.top, space(Tokens.Space.space1))
        }
      }
    }
    .frame(minWidth: beside ? moveTileMinimum(neighbor, splits: splits) : 0)
  }

  /// Previews the selected dishes and any single available name.
  private func pairTile(_ dishes: [ArrangeMealSnapshot.Dish]) -> some View {
    let names = snapshot.names(selection.selected)
    return tile(id: "arrange.action.pair", action: .pair) {
      symbol(.merge)
    } label: {
      VStack(alignment: .leading, spacing: space(Tokens.Space.space2)) {
        countLabel(dishes.count, .arrangePair)
        let layout =
          large
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: space(Tokens.Space.space2)))
          : AnyLayout(HStackLayout(spacing: space(Tokens.Space.space3)))
        layout {
          printRow(dishes, edge: 56, max: 3)
          if names.choices.count <= 1 {
            ArrangeDishName(name: names.choices.first?.name ?? "")
          }
        }
      }
    }
  }

  /// Shows the photos that will become separate dishes.
  private func apartTile(_ dish: ArrangeMealSnapshot.Dish) -> some View {
    tile(id: "arrange.action.apart", action: .apart(dish.id)) {
      symbol(.split)
    } label: {
      VStack(alignment: .leading, spacing: space(Tokens.Space.space2)) {
        actionLabel(.arrangeApart)
        // Three stand side by side even on the narrowest iPhone, where no scrolling takes the press.
        if dish.parts.count > 3 {
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Tokens.Layout.printGap) {
              ForEach(dish.parts) { part in partColumn(part) }
            }
          }
          .scrollIndicators(.hidden)
        } else {
          HStack(alignment: .top, spacing: Tokens.Layout.printGap) {
            ForEach(dish.parts) { part in partColumn(part) }
          }
        }
      }
    }
  }

  /// Pairs one photo with its name in the separation preview.
  private func partColumn(_ part: RecordMealPrint) -> some View {
    VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
      ArrangePrint(print: part, edge: 72)
      if !part.photoAbsent {
        ArrangeDishName(name: part.name, lines: 2)
      }
    }
    .frame(width: 72, alignment: .leading)
  }

  /// Shows as many covers as fit, reserving the final slot for the remainder.
  private func printRow(_ dishes: [ArrangeMealSnapshot.Dish], edge: CGFloat, max: Int) -> some View
  {
    let shown = dishes.prefix(dishes.count > max ? max - 1 : max)
    return HStack(spacing: Tokens.Space.space1) {
      ForEach(shown) { dish in
        ArrangePrint(print: dish.cover, edge: edge)
      }
      if dishes.count > shown.count {
        PhotoOverflowCount(count: dishes.count - shown.count, overPhoto: false)
          .frame(width: edge, height: edge)
          .background(
            edge == 56 ? Color.paper : .surface, in: .rect(cornerRadius: Tokens.Radius.radiusPhoto))
      }
    }
  }

  /// Keeps an optional back action beside the dock's heading.
  private func panelTitle(_ title: LocalizedStringResource, back: (() -> Void)? = nil) -> some View
  {
    HStack(spacing: space(Tokens.Space.space3)) {
      actionLabel(title)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let back { textButton(.arrangeBack, id: "arrange.back", perform: back) }
    }
    .frame(minHeight: Tokens.Touch.touchLeast)
  }

  /// Builds the full row hit area for a dock choice.
  private func tile<Glyph: View, Label: View>(
    id: String, action: Action, minHeight: CGFloat = Tokens.Touch.buttonHeight,
    @ViewBuilder glyph: () -> Glyph, @ViewBuilder label: () -> Label
  ) -> some View {
    Button {
      self.action(action)
    } label: {
      HStack(alignment: .top, spacing: Tokens.Layout.iconLabelGap) {
        glyph().frame(
          minHeight: Tokens.Typography.subhead.lineHeight
            * Tokens.Typography.subhead.scale(at: textSize))
        label().frame(maxWidth: .infinity, alignment: .leading)
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(Tokens.Space.space2)
      .frame(minHeight: minHeight)
      .background(.surface, in: .rect(cornerRadius: Tokens.Radius.radiusField))
      .contentShape(.rect(cornerRadius: Tokens.Radius.radiusField))
    }
    .buttonStyle(PressStyle.words)
    .accessibilityIdentifier(id)
  }

  /// Uses the same icon metrics to draw a tile and to budget its line width.
  private func symbol(_ name: HonomeIconName) -> some View {
    HonomeIcon(name, size: .beside(Tokens.Typography.subhead))
      .frame(width: iconSize, height: iconSize)
  }

  private var iconSize: CGFloat {
    HonomeIcon.Size.beside(Tokens.Typography.subhead).points(at: textSize)
  }

  /// Gives the dock's inline action the shared feedback and touch height.
  private func textButton(
    _ title: LocalizedStringResource, id: String, perform: @escaping () -> Void
  ) -> some View {
    InkTextButton(title: Text(title), action: perform)
      .fixedSize(horizontal: true, vertical: false)
      .accessibilityIdentifier(id)
  }

  /// Sets the main label and reserves a full line at the current text size.
  private func actionLabel(_ value: LocalizedStringResource) -> some View {
    Text(value)
      .textStyle(Tokens.Typography.subheadStrong)
      .fixedSize(horizontal: false, vertical: true)
      .frame(
        minHeight: Tokens.Typography.subhead.lineHeight
          * Tokens.Typography.subhead.scale(at: textSize))
  }

  /// Draws the selected dish count with compact counter spacing.
  private func countLabel(_ count: Int, _ suffix: LocalizedStringResource) -> some View {
    let token = Tokens.Typography.subheadStrong
    return JapaneseCounter.display(
      RecordWords.count(count, suffix), pointSize: token.size * token.scale(at: textSize),
      compactInlineNumber: true
    )
    .textStyle(token)
    .fixedSize(horizontal: false, vertical: true)
  }

  /// Sets the chosen name or place in the same face as the meal name.
  private func optionLabel(_ value: String) -> some View {
    Text(verbatim: value)
      .textStyle(Tokens.Typography.name, face: .minchoBold)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// Scales dock spacing with the selected text size.
  private func space(_ base: CGFloat) -> CGFloat {
    Tokens.Space.scaled(base, at: textSize)
  }
}

struct ArrangePrint: View {
  let print: RecordMealPrint
  let edge: CGFloat
  var loadsWhenVisible = false
  @State private var visible = false

  var body: some View {
    Group {
      if print.photoAbsent {
        DishSlip(name: print.name, width: edge)
      } else if !loadsWhenVisible || visible {
        RecordMealImage(print: print, pixels: 700)
      } else {
        Rectangle().fill(.surface)
      }
    }
    .frame(width: edge, height: edge)
    .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
    .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
  }
}

/// Shares the selection mark's geometry on photos and on the paper name squares.
struct ArrangePickBadge: View {
  static let diameter = Tokens.Space.space6
  static let inset = Tokens.PhotoOverlay.arrangePickInset

  let chosen: Bool
  let onPhoto: Bool

  private var fill: Color {
    if onPhoto {
      return .black.opacity(
        chosen ? Tokens.Opacity.arrangePickSelected : Tokens.Opacity.arrangePickIdle)
    }
    return chosen ? .ink : .clear
  }

  var body: some View {
    Circle()
      .fill(fill)
      .overlay {
        Circle().strokeBorder(
          onPhoto ? Color.white : .inkSecondary,
          lineWidth: onPhoto ? Tokens.Line.noteRule : Tokens.Line.hairline)
      }
      .overlay {
        if chosen {
          HonomeIcon(.check, size: .notice).foregroundStyle(onPhoto ? Color.white : .paper)
        }
      }
      .frame(width: Self.diameter, height: Self.diameter)
      .padding(Self.inset)
  }
}

struct ArrangeDishName: View {
  let name: String
  var lines: Int?

  var body: some View {
    Group {
      if name.isEmpty { Text(.dishUnnamed) } else { Text(verbatim: name) }
    }
    .textStyle(Tokens.Typography.nameSmall)
    .foregroundStyle(name.isEmpty ? Color.inkPlaceholder : .ink)
    .lineLimit(lines)
    .fixedSize(horizontal: false, vertical: true)
  }
}
