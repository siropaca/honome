import Foundation
import HONOMEAPI
import HONOMEDomain

extension ArrangementOperation {
  init(_ body: ArrangeRecordBody) {
    switch body {
    case .split(let value):
      self.init(
        op: value.op, changedAt: recordMilliseconds(value.changedAt), from: value.from,
        action: .assign(items: value.items, mealId: value.to))
    case .move(let value):
      self.init(
        op: value.op, changedAt: recordMilliseconds(value.changedAt), from: value.from,
        action: .assign(items: value.items, mealId: value.to))
    case .merge(let value):
      self.init(
        op: value.op, changedAt: recordMilliseconds(value.changedAt), from: value.from,
        action: .merge(other: value.other, earlier: value.earlier))
    case .pair(let value):
      self.init(
        op: value.op, changedAt: recordMilliseconds(value.changedAt), from: value.from,
        action: .pair(items: value.items, nameOp: value.nameOp, feelingOp: value.feelingOp))
    case .apart(let value):
      self.init(
        op: value.op, changedAt: recordMilliseconds(value.changedAt), from: value.from,
        action: .apart(items: value.items))
    }
  }

  /// The explicit targets. Merges are bound through the meals, not the notice's item ID.
  var itemKeys: [String] {
    switch action {
    case .assign(let items, _), .pair(let items, _, _), .apart(let items): items
    case .merge: []
    }
  }

  var assignment: String? {
    switch action {
    case .assign(_, let meal): meal
    case .apart: from
    default: nil
    }
  }

  var mergeMeals: [String] {
    if case .merge(let other, _) = action { return [from, other] }
    return []
  }

  var replayMeal: String {
    assignment ?? from
  }
}

extension ArrangeRecordBody {
  /// Checks the same structural constraints as the server, irrespective of arrival order.
  func validateArrangement() throws -> ArrangementOperation {
    let operation = ArrangementOperation(self)
    let first: String
    let minimum: Int
    switch self {
    case .split(let value):
      guard syncID(value.to), value.to != value.from, value.pending.map({ syncID($0) }) != false
      else { throw SyncRecordBody.ReadError.invalid }
      (first, minimum) = (value.itemId, 1)
    case .move(let value):
      guard syncID(value.to), value.to != value.from else { throw SyncRecordBody.ReadError.invalid }
      (first, minimum) = (value.itemId, 1)
    case .merge(let value):
      guard syncID(value.from), syncID(value.other), syncID(value.itemId),
        value.from != value.other,
        value.earlier == value.from || value.earlier == value.other
      else { throw SyncRecordBody.ReadError.invalid }
      return operation
    case .pair(let value):
      guard value.nameOp.map({ syncID($0) }) != false, value.feelingOp.map({ syncID($0) }) != false
      else { throw SyncRecordBody.ReadError.invalid }
      (first, minimum) = (value.itemId, 2)
    case .apart(let value):
      (first, minimum) = (value.itemId, 2)
    }
    let items = operation.itemKeys
    guard syncID(operation.from), items.count >= minimum, items.first == first,
      Set(items).count == items.count, items.allSatisfy({ syncID($0) })
    else { throw SyncRecordBody.ReadError.invalid }
    return operation
  }
}
