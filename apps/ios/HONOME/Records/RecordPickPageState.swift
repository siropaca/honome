import HONOMEDesign
import SwiftUI

/// Everything the page of the chosen photos draws, supplied by the flow that owns the draft.
struct RecordPickPageState {
  /// Which meal the dishes go into.
  enum Title {
    /// A meal of its own. The day is nil for today.
    case fresh(day: String?)
    case current
    case earlier(day: String)

    var words: String {
      switch self {
      case .fresh(nil): String(localized: .mealFresh)
      case .fresh(let day?): day + String(localized: .pickFreshOn)
      case .current: String(localized: .mealNow)
      case .earlier(let day): RecordWords.addTo(day)
      }
    }

    var canChangePlace: Bool {
      if case .fresh = self { return true }
      return false
    }
  }

  struct Dish: Identifiable {
    /// Its photo. The name is the draft's own, below.
    let print: RecordMealPrint
    var name = ""
    var id: UUID { print.id }
  }

  struct Meal: Identifiable {
    let id: UUID
    let title: Title
    var place: RecordWords.Place
    var placeNote: LocalizedStringResource?
    var time: String?
    /// Earliest first.
    var dishes: [Dish]
    /// Whether it has dishes to divide, or a meal beside it to join.
    let canArrange: Bool
  }

  /// Where a meal's 「品をまとめる・分ける」 opens from. Stage 8 compares the two; one stays.
  enum ArrangeFrom { case line, title }

  /// Newest first.
  var meals: [Meal]
  var arrangeFrom = ArrangeFrom.line
  var focusedDish: UUID?
  var notice: AppNotice?
  var saving = false

  /// The only photo is not left out: that is what × does.
  var canLeaveOut: Bool { meals.reduce(0) { $0 + $1.dishes.count } > 1 }
}

struct RecordPickPageActions {
  var changeName: (UUID, String) -> Void = { _, _ in }
  /// The name with the text still being converted, which 保存 takes as it is.
  var changeMarkedName: (UUID, String?) -> Void = { _, _ in }
  var focusName: (UUID, Bool) -> Void = { _, _ in }
  var enlarge: (UUID) -> Void = { _ in }
  var changePlace: (UUID) -> Void = { _ in }
  /// The meal, and the dish it was asked from.
  var arrange: (UUID, UUID?) -> Void = { _, _ in }
  var leaveOut: (UUID) -> Void = { _ in }
  var pickAgain: () -> Void = {}
  var save: () -> Void = {}
  var dismissNotice: () -> Void = {}
  var close: () -> Void = {}
}
