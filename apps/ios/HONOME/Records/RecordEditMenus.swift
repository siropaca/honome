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
    RoundGlassFace(icon: .more)
      .overlay {
        RecordMealMenuControl(heading: heading, actions: actions)
      }
  }
}

/// UIKit exposes stable identifiers on the actual menu elements, including rows in a titled menu.
private struct RecordMealMenuControl: UIViewRepresentable {
  let heading: String
  let actions: RecordMealMenuActions

  /// Installs the native menu on a control with a stable identifier.
  func makeUIView(context: Context) -> UIButton {
    let button = UIButton(type: .system)
    button.accessibilityIdentifier = "days.review.mealMore"
    button.showsMenuAsPrimaryAction = true
    button.preferredMenuElementOrder = .fixed
    return button
  }

  /// Rebuilds the fixed menu in display order for the current meal.
  func updateUIView(_ button: UIButton, context: Context) {
    var rows = [
      row(
        .placeChange, symbol: .pin,
        id: "record.meal.changePlace", action: actions.place),
      row(
        .daysMemoEdit, symbol: .edit, id: "record.meal.memo",
        action: actions.memo),
    ]
    if let arrange = actions.arrange {
      rows.append(
        row(
          .arrangeTitle, symbol: .merge,
          id: "record.arrange.open",
          action: arrange))
    }
    rows.append(
      row(
        .mealRemoveMeal, symbol: .exclude, id: "record.removeMeal.open",
        destructive: true, action: actions.remove))
    button.menu = UIMenu(title: heading, children: rows)
  }

  /// Gives UIKit the original artwork and the semantic role of the row.
  private func row(
    _ title: LocalizedStringResource, symbol: HonomeIconName, id: String, destructive: Bool = false,
    action: @escaping () -> Void
  ) -> UIAction {
    let row = UIAction(
      title: String(localized: title),
      // UIKit adapts the artwork and the words together to the menu's glass.
      image: symbol.nativeImage(),
      attributes: destructive ? .destructive : []
    ) { _ in action() }
    row.accessibilityIdentifier = id
    return row
  }
}
