import SwiftUI

/// What the alert says before an arrangement, which cannot be undone. The arrangement page and the
/// menu of a dish ask with the same words.
struct ArrangeConfirmation {
  let operation: ArrangeMealOperation
  let title: String
  var note: String?
  let action: LocalizedStringResource

  /// Asks before dishes become one. Their name is the one name among them.
  static func pair(dishes: [UUID], nameFrom: UUID?) -> Self {
    .init(
      operation: .pair(dishes: dishes, nameFrom: nameFrom),
      title: RecordWords.count(dishes.count, .arrangeAskPair), action: .arrangePairYes)
  }

  /// Asks before a dish goes back to the dishes it was joined from.
  static func apart(dish: UUID, parts: Int) -> Self {
    .init(
      operation: .apart(dish: dish), title: String(localized: .arrangeAskApart),
      note: RecordWords.count(parts, .arrangeApartNote), action: .arrangeApartYes)
  }
}

extension View {
  /// Asks before an arrangement. The title stays while the alert fades, so the caller keeps the
  /// confirmation after `isPresented` clears.
  func confirmsArrangement(
    _ confirmation: ArrangeConfirmation?, isPresented: Binding<Bool>,
    confirm: @escaping (ArrangeMealOperation) -> Void
  ) -> some View {
    confirmAlert(
      Text(verbatim: confirmation?.title ?? ""), isPresented: isPresented, presenting: confirmation,
      message: { $0.note.map { Text(verbatim: $0) } }, cancelTitle: Text(.arrangeAskNo),
      cancelID: "arrange.confirm.no", confirmTitle: { Text($0.action) },
      confirmID: "arrange.confirm.yes", defaultAction: true,
      confirm: { confirm($0.operation) })
  }
}
