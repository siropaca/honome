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
    enum Standing { case chosen, leftOut, recorded }

    /// Its photo. The name is the draft's own, below.
    let print: RecordMealPrint
    /// The other photos made one dish with it.
    var more: [RecordMealPrint] = []
    var name = ""
    var standing = Standing.chosen
    /// The photo before it that looks the same. They are made one dish only when asked.
    var similar: RecordMealPrint?
    var id: UUID { print.id }
    var photos: [RecordMealPrint] { [print] + more }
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
  /// The photos still coming from iCloud and those that did not come. Their day is not known until
  /// they are read, so they have no meal.
  var loading = 0
  var unread = 0
  /// 保存 was pressed with photos that did not come.
  var asksToSaveWithout = false

  /// Those 保存 records.
  var chosen: [Dish] { meals.flatMap(\.dishes).filter { $0.standing == .chosen } }
  /// The only photo is not left out: that is what × does.
  var canLeaveOut: Bool { chosen.count + loading + unread > 1 }
  var alone: Bool { meals.reduce(0) { $0 + $1.dishes.count } + loading + unread == 1 }
  /// A photo on its way is waited for; the ones that did not come are asked about.
  var canSave: Bool { !chosen.isEmpty && loading == 0 }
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
  var putBack: (UUID) -> Void = { _ in }
  var showRecord: (UUID) -> Void = { _ in }
  var joinSimilar: (UUID) -> Void = { _ in }
  var readAgain: () -> Void = {}
  var pickAgain: () -> Void = {}
  var save: () -> Void = {}
  /// The answer about the photos that did not come: save without them, or not yet.
  var saveWithout: (Bool) -> Void = { _ in }
  var dismissNotice: () -> Void = {}
  var close: () -> Void = {}
}
