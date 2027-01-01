import HONOMEDesign
import SwiftUI

struct RecordMealMenuActions {
  let place: () -> Void
  let memo: () -> Void
  var arrange: (() -> Void)?
  let remove: () -> Void
}

struct RecordMealEditMenu: View {
  let heading: String
  let actions: RecordMealMenuActions

  var body: some View {
    RecordMealMenuGlyph()
      .overlay {
        RecordMealMenuControl(heading: heading, actions: actions)
      }
  }
}

/// UIKit exposes stable identifiers on the actual menu elements, including rows in a titled menu.
private struct RecordMealMenuControl: UIViewRepresentable {
  let heading: String
  let actions: RecordMealMenuActions

  func makeUIView(context: Context) -> UIButton {
    let button = UIButton(type: .system)
    button.accessibilityIdentifier = "days.review.mealMore"
    button.showsMenuAsPrimaryAction = true
    button.preferredMenuElementOrder = .fixed
    return button
  }

  func updateUIView(_ button: UIButton, context: Context) {
    var rows = [
      row(
        .placeChange, symbol: UIImage(named: CustomSymbol.pin.rawValue),
        id: "record.meal.changePlace", action: actions.place),
      row(
        .daysMemoEdit, symbol: UIImage(systemName: "pencil"), id: "record.meal.memo",
        action: actions.memo),
    ]
    if let arrange = actions.arrange {
      rows.append(
        row(
          .arrangeTitle, symbol: UIImage(named: CustomSymbol.merge.rawValue),
          id: "record.arrange.open",
          action: arrange))
    }
    rows.append(
      row(
        .mealRemoveMeal, symbol: UIImage(systemName: "nosign"), id: "record.removeMeal.open",
        destructive: true, action: actions.remove))
    button.menu = UIMenu(title: heading, children: rows)
  }

  private func row(
    _ title: LocalizedStringResource, symbol: UIImage?, id: String, destructive: Bool = false,
    action: @escaping () -> Void
  ) -> UIAction {
    let row = UIAction(
      title: String(localized: title),
      // Not tinted: the OS then draws it as it draws the words, whose red on glass is not systemRed.
      image: symbol,
      attributes: destructive ? .destructive : []
    ) { _ in action() }
    row.accessibilityIdentifier = id
    return row
  }
}

/// The button under the photos of the meal's sheet. `Label` sets a custom symbol above the middle of
/// Japanese words, so the two are centered here.
struct RecordArrangeLabel: View {
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let token = Tokens.Typography.subhead
    HStack(spacing: Tokens.Space.scaled(Tokens.Layout.iconLabelGap, at: textSize)) {
      Image(CustomSymbol.merge)
        .font(.system(size: token.size * token.scale(at: textSize)))
      Text(.arrangeTitle).textStyle(token).fontWeight(.medium)
    }
    .frame(minHeight: 44)
    .contentShape(.rect)
  }
}

struct RecordDishArrangeRows: View {
  var withOthers: (() -> Void)?
  var apart: (() -> Void)?

  var body: some View {
    if let withOthers {
      Button(action: withOthers) {
        Label {
          Text(.arrangeTitle)
        } icon: {
          Image(CustomSymbol.merge)
        }
      }
      .menuSymbolMatchesWords()
      .accessibilityIdentifier("record.arrange.withOthers")
    }
    if let apart {
      Button(action: apart) {
        Label {
          Text(.arrangeApart)
        } icon: {
          Image(CustomSymbol.branch)
        }
      }
      .menuSymbolMatchesWords()
      .accessibilityIdentifier("record.arrange.apart")
    }
  }
}
