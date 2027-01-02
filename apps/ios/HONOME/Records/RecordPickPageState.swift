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
    /// Whether its dishes can go to another meal: one beside it, or a new one out of a meal
    /// recorded before.
    var canMoveOut = false

    /// Whether 「品をまとめる・分ける」 has anything to do with the dishes to be recorded.
    var canArrange: Bool {
      let chosen = dishes.filter { $0.standing == .chosen }
      return chosen.count > 1 || chosen.contains { !$0.more.isEmpty }
        || (canMoveOut && !chosen.isEmpty)
    }
  }

  /// A photo chosen that has not been read: it is still coming from iCloud, or did not come. Its
  /// day is not known until then, so it has no meal.
  struct Unread: Identifiable {
    enum Standing { case loading, failed }

    /// Its number in iOS's picker.
    let id: Int
    let standing: Standing
    /// The small photo, which can be there before the photo itself.
    var print: RecordMealPrint?
  }

  /// Where a meal's 「品をまとめる・分ける」 opens from. Stage 8 compares the two; one stays.
  enum ArrangeFrom { case line, title }

  enum Alert {
    /// × was pressed with something written, chosen, divided or left out.
    case discard
    /// Nothing was recorded. The page keeps what it holds, also when it is closed.
    case saveFailed
  }

  /// Newest first.
  var meals: [Meal]
  var arrangeFrom = ArrangeFrom.line
  var focusedDish: UUID?
  var notice: AppNotice?
  var saving = false
  /// In the order of iOS's picker.
  var unread: [Unread] = []
  /// 保存 was pressed with photos that have not been read.
  var asksToSaveWithout = false
  var alert: Alert?
  /// Asks before dishes become one, or one goes back to those it was.
  var arrangement: ArrangeConfirmation?

  /// Those 保存 records.
  var chosen: [Dish] { meals.flatMap(\.dishes).filter { $0.standing == .chosen } }
  var loading: Int { unread.filter { $0.standing == .loading }.count }
  var failed: Int { unread.count - loading }
  /// The only photo is not left out: that is what × does.
  var canLeaveOut: Bool { chosen.count + unread.count > 1 }
  /// Those read can be saved without waiting for the others, which are asked about.
  var canSave: Bool { !chosen.isEmpty }
  /// Why 保存 cannot be pressed, and what makes it so.
  var need: LocalizedStringResource? {
    if canSave { return nil }
    if !unread.isEmpty { return .pickNeedRead }
    let leftOut = meals.contains { $0.dishes.contains { $0.standing == .leftOut } }
    return leftOut ? .pickNeedBack : .pickNeedOther
  }

  /// The dish whose name is written after this one's.
  func next(after dish: UUID) -> UUID? {
    let chosen = chosen
    guard let index = chosen.firstIndex(where: { $0.id == dish }), index + 1 < chosen.count
    else { return nil }
    return chosen[index + 1].id
  }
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
  var takeApart: (UUID) -> Void = { _ in }
  /// The answer to what `arrangement` asks. Nil leaves the dishes as they are.
  var confirmArrangement: (ArrangeMealOperation?) -> Void = { _ in }
  /// Reads one photo again, by its number in iOS's picker.
  var readAgain: (Int) -> Void = { _ in }
  var pickAgain: () -> Void = {}
  var save: () -> Void = {}
  /// The answer about the photos that have not been read: save without them, or not yet.
  var saveWithout: (Bool) -> Void = { _ in }
  var dismissNotice: () -> Void = {}
  /// × asks first, with `alert`, when there is something to lose.
  var close: () -> Void = {}
  /// The answers to `alert`.
  var resume: () -> Void = {}
  var discard: () -> Void = {}
  var keepDraftAndClose: () -> Void = {}
}
