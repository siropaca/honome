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
      row(.placeChange, symbol: "mappin", id: "record.meal.changePlace", action: actions.place),
      row(.daysMemoEdit, symbol: "pencil", id: "record.meal.memo", action: actions.memo),
    ]
    if let arrange = actions.arrange {
      rows.append(
        row(
          .arrangeTitle, symbol: RecordArrangeLabel.splitSymbol, id: "record.arrange.open",
          action: arrange))
    }
    rows.append(
      row(
        .mealRemoveMeal, symbol: "nosign", id: "record.removeMeal.open",
        destructive: true, action: actions.remove))
    button.menu = UIMenu(title: heading, children: rows)
  }

  private func row(
    _ title: LocalizedStringResource, symbol: String, id: String, destructive: Bool = false,
    action: @escaping () -> Void
  ) -> UIAction {
    let row = UIAction(
      title: String(localized: title),
      image: UIImage(systemName: symbol)?.withTintColor(
        menuSymbolColor(destructive: destructive), renderingMode: .alwaysOriginal),
      attributes: destructive ? .destructive : []
    ) { _ in action() }
    row.accessibilityIdentifier = id
    return row
  }
}

struct RecordArrangeLabel: View {
  static let splitSymbol = "arrow.triangle.branch"

  var body: some View {
    Label(.arrangeTitle, systemImage: Self.splitSymbol)
  }
}

struct RecordDishArrangeRows: View {
  var withOthers: (() -> Void)?
  var apart: (() -> Void)?

  var body: some View {
    if let withOthers {
      Button(action: withOthers) {
        Label(.arrangeWithOthers, systemImage: "arrow.triangle.merge")
      }
      .menuSymbolMatchesWords()
      .accessibilityIdentifier("record.arrange.withOthers")
    }
    if let apart {
      Button(action: apart) {
        Label(.arrangeApart, systemImage: RecordArrangeLabel.splitSymbol)
      }
      .menuSymbolMatchesWords()
      .accessibilityIdentifier("record.arrange.apart")
    }
  }
}
