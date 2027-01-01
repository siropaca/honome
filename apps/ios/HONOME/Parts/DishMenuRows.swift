import SwiftUI

/// The native dish menu's fixed sequence. A missing action omits its row.
struct DishMenuRows: View {
  var edit: (() -> Void)?
  var withOthers: (() -> Void)?
  var apart: (() -> Void)?
  var remove: (() -> Void)?

  var body: some View {
    if let edit {
      row(.dishEdit, icon: .edit, id: "record.dish.edit", action: edit)
        .menuSymbolMatchesWords()
    }
    if let withOthers {
      row(.arrangeTitle, icon: .merge, id: "record.arrange.withOthers", action: withOthers)
        .menuSymbolMatchesWords()
    }
    if let apart {
      row(.arrangeApart, icon: .split, id: "record.arrange.apart", action: apart)
        .menuSymbolMatchesWords()
    }
    if let remove {
      row(.mealRemove, icon: .exclude, id: "record.meal.remove", role: .destructive, action: remove)
    }
  }

  /// Leaves the native menu in charge of sizing the symbol and coloring destructive rows.
  private func row(
    _ title: LocalizedStringResource, icon: HonomeIconName, id: String, role: ButtonRole? = nil,
    action: @escaping () -> Void
  ) -> some View {
    Button(role: role, action: action) {
      icon.nativeLabel(title)
    }
    .accessibilityIdentifier(id)
  }
}
