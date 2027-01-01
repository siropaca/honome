import HONOMEDesign
import HONOMEShell
import SwiftUI

struct ArrangePanel: View {
  nonisolated struct Layout: Equatable, Sendable {
    let size: CGSize
    let bottom: CGFloat
    let textSize: DynamicTypeSize
    let selected: [UUID]
    let folded: Bool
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
  let fold: (Bool) -> Void
  let back: () -> Void
  let action: (Action) -> Void
  let measured: (Measurement) -> Void

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var contentSize: Measurement?

  private var width: CGFloat { layout.size.width }
  private var height: CGFloat { layout.size.height }
  private var bottom: CGFloat { layout.bottom }

  private var chosen: [ArrangeMealSnapshot.Dish] {
    snapshot.meal.dishes.filter { selection.contains($0.id) }
  }

  private var folded: Bool { selection.folded && !book && selection.question == nil }
  private var canFold: Bool { selection.scope != .none && !folded && selection.question == nil }
  private var sidePadding: CGFloat { space(Tokens.Space.space4) }

  var body: some View {
    if book {
      scroll
        .frame(height: max(0, height - bottom - 56), alignment: .top)
        .padding(.horizontal, Tokens.Layout.screenMargin)
        .frame(width: width)
    } else {
      let outerInset = Tokens.Space.space2
      let corner: CGFloat = bottom > 0 ? 40 : 26
      let shape = RoundedRectangle(cornerRadius: corner)
      let topInset = canFold ? 20 : sidePadding
      let bottomInset = max(bottom - outerInset, space(Tokens.Space.space3))
      let limit = max(1, 0.62 * height - topInset - bottomInset)
      let scrollHeight = min(limit, contentSize?.height ?? 0)
      let measurement =
        contentSize?.layout == layout
        ? Measurement(
          layout: layout, height: scrollHeight + topInset + bottomInset + 2 * outerInset)
        : nil
      VStack(spacing: 0) {
        if canFold { grabber }
        scroll.frame(height: scrollHeight)
      }
      .padding(.top, canFold ? 0 : topInset)
      .padding(.bottom, bottomInset)
      .padding(.horizontal, sidePadding)
      .frame(width: min(max(0, width - 2 * outerInset), Tokens.Layout.controlMaxWidth))
      .background(.paper, in: shape)
      .clipShape(shape)
      .overlay { shape.strokeBorder(.rule, lineWidth: Tokens.Line.hairline) }
      .shadow(color: .black.opacity(0.12), radius: 14, y: -2)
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
      } else if folded {
        foldedPanel
      } else {
        chosenPanel
      }
    }
  }

  private var grabber: some View {
    Button {
      setFold(true)
    } label: {
      Capsule()
        .fill(.inkPlaceholder.opacity(0.6))
        .frame(width: 36, height: 5)
        .frame(maxWidth: .infinity)
        .padding(.top, space(Tokens.Space.space2))
        .frame(height: 20, alignment: .top)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("arrange.fold")
    .gesture(
      DragGesture(minimumDistance: 12).onEnded {
        if $0.translation.height >= 12 { setFold(true) }
      })
  }

  private var foldedPanel: some View {
    Button {
      setFold(false)
    } label: {
      HStack(spacing: space(Tokens.Space.space3)) {
        printRow(chosen, edge: 36, max: large ? 2 : 3)
        countLabel(chosen.count, .arrangeChosen)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.up")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(.inkSecondary)
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("arrange.unfold")
    .gesture(
      DragGesture(minimumDistance: 12).onEnded {
        if $0.translation.height <= -12 { setFold(false) }
      })
  }

  private var mergePanel: some View {
    VStack(alignment: .leading, spacing: 0) {
      panelTitle(.arrangeWholeMeals)
      ForEach(snapshot.neighbors) { neighbor in
        HStack(spacing: space(Tokens.Space.space3)) {
          HStack(spacing: Tokens.Space.space1) {
            ForEach(neighbor.meal.dishes.prefix(large ? 1 : 2)) { dish in
              ArrangePrint(print: dish.cover, edge: 44)
            }
          }
          VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: neighbor.meal.place)
              .textStyle(Tokens.Typography.name, face: .minchoBold)
              .foregroundStyle(neighbor.meal.placeKind == .none ? Color.inkPlaceholder : .ink)
              .lineLimit(1)
            Text(neighbor.side == .before ? .arrangeBefore : .arrangeAfter)
              .textStyle(Tokens.Typography.footnote)
              .foregroundStyle(.inkSecondary)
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
            case .home: RecordPlaceGlyph(kind: .home, size: iconSize)
            case .shop: RecordPlaceGlyph(kind: .shop, size: iconSize)
            case .area, .none: symbol("mappin")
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
    let splits = selection.scope == .partial
    let moves = splits || !snapshot.neighbors.isEmpty
    return VStack(alignment: .leading, spacing: 0) {
      if moves {
        VStack(spacing: space(Tokens.Space.space2)) {
          if splits {
            tile(id: "arrange.action.split", action: .split) {
              Image(CustomSymbol.branch)
                .font(.system(size: iconSize * 0.78))
                .frame(width: iconSize, height: iconSize)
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
      if dishes.count > 1 || (dishes.count == 1 && (splits || dishes.first?.parts.count ?? 0 > 1)) {
        if moves {
          Rectangle().fill(.rule)
            .frame(height: Tokens.Line.hairline)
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

  private func moveTileMinimum(_ neighbor: ArrangeMealSnapshot.Neighbor, splits: Bool) -> CGFloat {
    let type = Tokens.Typography.subhead
    let count = String(localized: moveLabel(neighbor, splits: splits)).count
    return 2 * Tokens.Space.space2 + iconSize + 6 + CGFloat(count) * type.size
      * type.scale(at: textSize)
  }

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
      action: splits ? .move(neighbor.id) : .merge(neighbor), minHeight: max(52, height)
    ) {
      symbol(neighbor.side == .before ? "arrow.left" : "arrow.right")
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
      }
    }
    .frame(minWidth: beside ? moveTileMinimum(neighbor, splits: splits) : 0)
  }

  private func pairTile(_ dishes: [ArrangeMealSnapshot.Dish]) -> some View {
    let names = snapshot.names(selection.selected)
    return tile(id: "arrange.action.pair", action: .pair) {
      symbol("arrow.triangle.merge").rotationEffect(.degrees(90))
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

  private func apartTile(_ dish: ArrangeMealSnapshot.Dish) -> some View {
    tile(id: "arrange.action.apart", action: .apart(dish.id)) {
      symbol("arrow.triangle.branch").rotationEffect(.degrees(90))
    } label: {
      VStack(alignment: .leading, spacing: space(Tokens.Space.space2)) {
        actionLabel(.arrangeApart)
        if dish.parts.count > 2 {
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: space(Tokens.Space.space3)) {
              ForEach(dish.parts) { part in
                partColumn(part).frame(width: 135, alignment: .leading)
              }
            }
          }
          .scrollIndicators(.hidden)
        } else {
          HStack(alignment: .top, spacing: space(Tokens.Space.space3)) {
            ForEach(dish.parts) { part in
              partColumn(part).frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      }
    }
  }

  private func partColumn(_ part: RecordMealPrint) -> some View {
    VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
      ArrangePrint(print: part, edge: 52)
      ArrangeDishName(name: part.name, lines: 2)
    }
  }

  private func printRow(_ dishes: [ArrangeMealSnapshot.Dish], edge: CGFloat, max: Int) -> some View
  {
    let shown = dishes.prefix(dishes.count > max ? max - 1 : max)
    return HStack(spacing: Tokens.Space.space1) {
      ForEach(shown) { dish in
        ArrangePrint(print: dish.cover, edge: edge)
      }
      if dishes.count > shown.count {
        ArrangeMoreLabel(count: dishes.count - shown.count)
          .foregroundStyle(.inkSecondary)
          .frame(width: edge, height: edge)
          .background(
            edge == 56 ? Color.paper : .surface, in: .rect(cornerRadius: Tokens.Radius.radiusPhoto))
      }
    }
  }

  private func panelTitle(_ title: LocalizedStringResource, back: (() -> Void)? = nil) -> some View
  {
    HStack(spacing: space(Tokens.Space.space3)) {
      actionLabel(title)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let back { textButton(.arrangeBack, id: "arrange.back", perform: back) }
    }
    .frame(minHeight: 44)
  }

  private func tile<Glyph: View, Label: View>(
    id: String, action: Action, minHeight: CGFloat = 52,
    @ViewBuilder glyph: () -> Glyph, @ViewBuilder label: () -> Label
  ) -> some View {
    Button {
      self.action(action)
    } label: {
      HStack(alignment: .top, spacing: 6) {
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
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  private func symbol(_ name: String) -> some View {
    Image(systemName: name)
      .font(.system(size: iconSize * 0.78, weight: .regular))
      .frame(width: iconSize, height: iconSize)
  }

  private var iconSize: CGFloat { 20 * Tokens.Typography.subhead.scale(at: textSize) }

  private func textButton(
    _ title: LocalizedStringResource, id: String, perform: @escaping () -> Void
  ) -> some View {
    Button(action: perform) {
      Text(title)
        .textStyle(Tokens.Typography.subhead)
        .fontWeight(.semibold)
        .foregroundStyle(.gold)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  private func actionLabel(_ value: LocalizedStringResource) -> some View {
    Text(value)
      .textStyle(Tokens.Typography.subhead)
      .fontWeight(.semibold)
      .fixedSize(horizontal: false, vertical: true)
      .frame(
        minHeight: Tokens.Typography.subhead.lineHeight
          * Tokens.Typography.subhead.scale(at: textSize))
  }

  private func countLabel(_ count: Int, _ suffix: LocalizedStringResource) -> some View {
    Text(verbatim: "\(count)\(String(localized: suffix))")
      .textStyle(Tokens.Typography.subhead)
      .fontWeight(.semibold)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func optionLabel(_ value: String) -> some View {
    Text(verbatim: value)
      .textStyle(Tokens.Typography.name, face: .minchoBold)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func setFold(_ folded: Bool) {
    withAnimation(
      .easeOut(duration: reduced ? RecordMotionView.fade : Tokens.Motion.QuietMotion.enterMs / 1000)
    ) {
      fold(folded)
    }
  }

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
      if !loadsWhenVisible || visible {
        RecordMealImage(print: print, pixels: 700, largePlaceholder: edge >= 84)
      } else {
        Rectangle().fill(.surface)
      }
    }
    .frame(width: edge, height: edge)
    .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
    .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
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

struct ArrangeMoreLabel: View {
  let count: Int

  var body: some View {
    Text(verbatim: count.formatted(.number.sign(strategy: .always())))
      .textStyle(Tokens.Typography.footnote, placeCap: 1.2)
  }
}
