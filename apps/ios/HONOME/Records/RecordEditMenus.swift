import SwiftUI

struct RecordMealMenuActions {
  var add: RecordWayRows?
  let place: () -> Void
  let memo: () -> Void
  var arrange: (() -> Void)?
  let remove: () -> Void
}

struct RecordMealEditMenu: View {
  let heading: String
  let actions: RecordMealMenuActions

  var body: some View {
    Menu {
      Section {
        if let add = actions.add {
          Menu {
            add
          } label: {
            MenuRow.Label(title: .mealAdd, icon: .plus)
              .accessibilityIdentifier("record.meal.add")
          }
          .accessibilityIdentifier("record.meal.add")
        }
        MenuRow(
          title: .placeChange, icon: .pin, id: "record.meal.changePlace", action: actions.place)
        MenuRow(title: .daysMemoEdit, icon: .edit, id: "record.meal.memo", action: actions.memo)
        if let arrange = actions.arrange {
          MenuRow(title: .arrangeTitle, icon: .merge, id: "record.arrange.open", action: arrange)
        }
        MenuRow(
          title: .mealRemoveMeal, icon: .exclude, id: "record.removeMeal.open",
          role: .destructive, action: actions.remove)
      } header: {
        Text(verbatim: heading)
      }
    } label: {
      RoundGlassFace(icon: .more)
    }
    .buttonStyle(.plain)
    .menuOrder(.fixed)
    .accessibilityIdentifier("days.review.mealMore")
  }
}
