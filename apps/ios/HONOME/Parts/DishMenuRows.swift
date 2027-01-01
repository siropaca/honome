import SwiftUI

/// The native dish menu's fixed sequence. A missing action omits its row.
struct DishMenuRows: View {
  var edit: (() -> Void)?
  var withOthers: (() -> Void)?
  var apart: (() -> Void)?
  var remove: (() -> Void)?

  var body: some View {
    if let edit {
      MenuRow(title: .dishEdit, icon: .edit, id: "record.dish.edit", action: edit)
    }
    if let withOthers {
      MenuRow(
        title: .arrangeTitle, icon: .merge, id: "record.arrange.withOthers", action: withOthers)
    }
    if let apart {
      MenuRow(title: .arrangeApart, icon: .split, id: "record.arrange.apart", action: apart)
    }
    if let remove {
      MenuRow(
        title: .mealRemove, icon: .exclude, id: "record.meal.remove", role: .destructive,
        action: remove)
    }
  }
}
