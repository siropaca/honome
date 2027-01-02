import SwiftUI

/// The native dish menu's fixed sequence. A missing action omits its row.
struct DishMenuRows: View {
  var edit: (() -> Void)?
  var withOthers: (() -> Void)?
  var apart: (() -> Void)?
  var remove: (() -> Void)?
  /// Before the dish is recorded: its photo is not.
  var leaveOut: (() -> Void)?

  var isEmpty: Bool {
    edit == nil && withOthers == nil && apart == nil && remove == nil && leaveOut == nil
  }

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
    if let leaveOut {
      MenuRow(
        title: .pickLeaveOut, icon: .exclude, id: "pick.leaveOut", role: .destructive,
        action: leaveOut)
    }
  }
}
