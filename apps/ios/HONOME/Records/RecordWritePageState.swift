import HONOMEDomain
import SwiftUI

/// Everything the writing page draws, supplied by the flow that owns the draft.
struct RecordWritePageState {
  enum Meal {
    case choose(Join?, joins: Bool)
    case addToCurrent
    case addToEarlier(day: String)

    struct Join {
      let count: Int
      let earlier: Bool
    }

    var canChangePlace: Bool {
      if case .choose = self { return true }
      return false
    }
  }

  enum Alert: Equatable { case discard, saveFailed }

  var name: String
  var meal: Meal
  var place: RecordWords.Place
  var placeNote: LocalizedStringResource?
  var picker: RecordPlacePanel.State?
  var alert: Alert?
  var focusName = true
  var saving = false

  var hasNameInput: Bool { isRecordable(photoCount: 0, name: name) }

  var previewName: String? {
    try? normalizeItemName(name, unnamedLabel: String(localized: .dishUnnamed))
  }

  var saveNote: LocalizedStringResource? {
    if previewName == nil { return .writeNeed }
    if name.utf8.count > itemEditTextByteLimit { return .dishTextTooLong }
    return nil
  }
}

struct RecordWritePageActions {
  var changeName: (String) -> Void = { _ in }
  var focusName: (Bool) -> Void = { _ in }
  var focusShop: (Bool) -> Void = { _ in }
  var selectNewMeal: (Bool) -> Void = { _ in }
  var changePlace: () -> Void = {}
  var closePlace: () -> Void = {}
  var selectPlace: (RecordPlacePanel.Selection) -> Void = { _ in }
  var openLocationSettings: () -> Void = {}
  var close: () -> Void = {}
  var save: () -> Void = {}
  var resume: () -> Void = {}
  var discard: () -> Void = {}
  var retry: () -> Void = {}
  var copyFailed: () -> Void = {}
  var closeAfterFailure: () -> Void = {}
}
