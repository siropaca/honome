#if INTERNAL
  import HONOMEDesign
  import SwiftUI

  /// Shows an already open menu at a fixed route, where the OS cannot open one on demand.
  struct DrawnMenu: View {
    enum Style {
      case shownRemoval
      case shownDish
      case removalOnly

      var rowHeight: CGFloat {
        switch self {
        case .shownRemoval: Tokens.Touch.touchLeast
        case .shownDish: 46
        case .removalOnly: 66
        }
      }
    }

    let style: Style
    var heading: String?
    var edit: (() -> Void)?
    var remove: (() -> Void)?
    var wholeMeal = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusPanel)
      VStack(alignment: .leading, spacing: 0) {
        if let heading {
          Text(verbatim: heading)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
            .lineLimit(1)
            .padding(.horizontal, Tokens.Space.space4)
            .padding(.top, Tokens.Space.space2)
        }
        if let edit {
          Button(action: edit) { row(.dishEdit, icon: .edit, color: .ink) }
            .accessibilityIdentifier("record.dish.edit")
        }
        if let remove {
          Button(role: .destructive, action: remove) {
            row(wholeMeal ? .mealRemoveMeal : .mealRemove, icon: .exclude, color: .shu)
          }
          .accessibilityIdentifier(wholeMeal ? "record.removeMeal.open" : "record.meal.remove")
        } else if style == .removalOnly {
          row(.mealRemove, icon: .exclude, color: .shu)
        }
      }
      .buttonStyle(.plain)
      .padding(.vertical, style == .removalOnly ? 0 : gap(Tokens.Space.space2))
      .frame(width: style == .removalOnly ? 218 : nil)
      .background(.regularMaterial, in: shape)
      .overlay { shape.strokeBorder(.rule, lineWidth: Tokens.Line.hairline) }
    }

    /// Positions the selected dish's open menu in the sheet fixture.
    static func sheetDish(
      removal: Bool, current: Bool, edit: @escaping () -> Void, remove: @escaping () -> Void
    ) -> some View {
      DrawnMenu(
        style: removal ? .shownRemoval : .shownDish,
        edit: edit, remove: removal || current ? remove : nil
      )
      .frame(width: 224)
      .offset(y: removal ? -112 : 32)
    }

    /// Shares the drawn menu label and full-row hit area across fixture routes.
    private func row(_ title: LocalizedStringResource, icon: HonomeIconName, color: Color)
      -> some View
    {
      HStack(spacing: gap(Tokens.Space.space3)) {
        HonomeIcon(icon, size: .row)
          .frame(width: Tokens.Symbol.row)
        Text(title).textStyle(Tokens.Typography.body)
      }
      .foregroundStyle(color)
      .padding(.horizontal, gap(Tokens.Space.space4))
      .frame(
        maxWidth: .infinity, minHeight: style.rowHeight,
        alignment: style == .removalOnly ? .center : .leading
      )
      .contentShape(.rect)
    }

    /// Scales the fixture's insets with the words beside them.
    private func gap(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
  }

  /// Opens the drawn meal menu from the same control as the native menu.
  struct RecordMealMenuButton: View {
    let open: () -> Void

    var body: some View {
      RoundGlassButton(icon: .more, action: open)
        .accessibilityIdentifier("days.review.mealMore")
    }
  }

  /// Places the meal's already open menu beside its page or Duo rail button.
  struct RecordMealRemovalPopover: View {
    let heading: String
    let anchor: RecordMealMenuAnchor?
    let close: () -> Void
    let remove: () -> Void

    var body: some View {
      GeometryReader { geometry in
        let global = geometry.frame(in: .global)
        let frame = anchor?.frame.offsetBy(dx: -global.minX, dy: -global.minY)
        let right =
          frame.map {
            anchor?.onRail == true
              ? $0.minX - Tokens.Space.space2 - Tokens.Layout.screenMargin : $0.maxX
          }
          ?? geometry.size.width - Tokens.Layout.screenMargin
        let top = frame?.maxY ?? geometry.safeAreaInsets.top + 54
        ZStack(alignment: .topTrailing) {
          Color.clear.contentShape(.rect).onTapGesture(perform: close)
          DrawnMenu(style: .shownRemoval, heading: heading, remove: remove, wholeMeal: true)
            .frame(width: min(264, max(0, right - Tokens.Layout.screenMargin)))
            .padding(.top, max(0, top + Tokens.Space.space1))
            .padding(.trailing, max(0, geometry.size.width - right))
        }
        .onChange(of: geometry.size) { close() }
      }
    }
  }
#endif
