import Foundation
import HONOMEDomain
import Testing

func readAdjacentRecordMeals(_ input: JSONValue) throws -> JSONValue {
  struct Input: Decodable {
    let mealId: String
    let complete: Bool
    let meals: [RecordMealStart]
  }
  let value = try input.read(Input.self)
  let result = adjacentRecordMeals(
    mealId: value.mealId, complete: value.complete, meals: value.meals)
  let reversed = adjacentRecordMeals(
    mealId: value.mealId, complete: value.complete, meals: value.meals.reversed())
  #expect(result.previous == reversed.previous)
  #expect(result.next == reversed.next)
  return try .object(["previous": .write(result.previous), "next": .write(result.next)])
}

func readPairNameChoices(_ input: JSONValue) throws -> JSONValue {
  let result = try pairNameChoices(input.read([PairNameCandidate].self))
  let choices = try result.choices.map { choice in
    try JSONValue.object([
      "itemId": .write(choice.itemId), "name": .write(choice.name), "nameOp": .write(choice.nameOp),
    ])
  }
  return try .object(["choices": .array(choices), "defaultItemId": .write(result.defaultItemId)])
}

private struct OperationCase: Decodable {
  let op: String
  let changedAt: Int64
  let from: String
  let action: String
  let to: String?
  let other: String?
  let earlier: String?
  let items: [String]?
  let nameOp: String?
  let feelingOp: String?

  func operation() throws -> ArrangementOperation {
    let action: ArrangementOperation.Action
    switch self.action {
    case "move", "split":
      action = try .assign(items: #require(items), mealId: #require(to))
    case "merge":
      action = try .merge(other: #require(other), earlier: #require(earlier))
    case "pair":
      action = try .pair(items: #require(items), nameOp: nameOp, feelingOp: feelingOp)
    default:
      try #require(self.action == "apart")
      action = try .apart(items: #require(items))
    }
    return .init(op: op, changedAt: changedAt, from: from, action: action)
  }
}

private func checkNameArrival(
  saves: [ArrangementSave], photos: [ArrangementPhoto], operations: [ArrangementOperation],
  edits: [ArrangementItemEdit], removed: [String]
) {
  let count = saves.count + photos.count + operations.count + edits.count + removed.count
  // Each subset is the prefix of some receipt order.
  for mask in 0..<(1 << count) {
    var index = 0
    func received<T>(_ events: [T]) -> [T] {
      events.filter { _ in
        defer { index += 1 }
        return mask & (1 << index) != 0
      }
    }
    let result = resolveRecordArrangements(
      saves: received(saves), photos: received(photos), arrangements: received(operations),
      edits: received(edits), removed: Set(received(removed)))
    for dish in result.dishes where dish.members.allSatisfy({ $0.method == .written }) {
      #expect(
        isRecordable(photoCount: dish.photos.count, name: dish.fields.name.value),
        "Unnamed written dish after receiving event subset \(mask)")
    }
  }
}

func readRecordArrangements(_ input: JSONValue) throws -> JSONValue {
  struct Input: Decodable {
    struct Removal: Decodable { let itemId: String }
    struct Memo: Decodable {
      let mealId: String
      let op: String
      let changedAt: Int64
      let memo: ItemEditValue<String>
    }
    let saves: [ArrangementSave]
    let photos: [ArrangementPhoto]
    let arrangements: [OperationCase]
    let edits: [ArrangementItemEdit]
    let removals: [Removal]
    let mealMemos: [Memo]?
    let places: [RecordPlaceDecision]?
    let checkNameArrival: Bool?
  }
  let value = try input.read(Input.self)
  let memos = Dictionary(grouping: value.mealMemos ?? [], by: \.mealId).mapValues {
    $0.map { MealMemoEdit(op: $0.op, changedAt: $0.changedAt, value: $0.memo.value) }
  }
  let operations = try value.arrangements.map { try $0.operation() }
  let removed = Set(value.removals.map(\.itemId))
  let result = resolveRecordArrangements(
    saves: value.saves, photos: value.photos, arrangements: operations, edits: value.edits,
    removed: removed, mealMemos: memos, places: value.places ?? [])
  if case .object(let fields) = input, let face = fields["face"] {
    #expect(try JSONValue.write(result.dishes.first?.photos.first?.photoId) == face)
  }
  if value.checkNameArrival == true {
    checkNameArrival(
      saves: value.saves, photos: value.photos, operations: operations, edits: value.edits,
      removed: value.removals.map(\.itemId))
  }
  let output = try arrangementAnswer(result)
  let replayed = try arrangementAnswer(
    resolveRecordArrangements(
      saves: value.saves.reversed(), photos: value.photos.reversed(),
      arrangements: operations.reversed() + operations,
      edits: value.edits.reversed() + value.edits, removed: removed,
      mealMemos: memos.mapValues { $0.reversed() + $0 },
      places: (value.places ?? []).reversed()))
  #expect(output == replayed)
  return output
}

private func arrangementAnswer(_ result: RecordArrangement) throws -> JSONValue {
  let meals = try result.meals.map { meal in
    try JSONValue.object([
      "mealId": .write(meal.mealId), "sourceMealIds": .write(meal.sourceMealIds),
      "memo": .write(meal.memo), "placeId": .write(meal.placeId),
    ])
  }
  let dishes = try result.dishes.map { dish in
    let lead = try #require(dish.members.first)
    let members = try dish.members.map { member in
      try JSONValue.object([
        "itemId": .write(member.itemId), "mealId": .write(member.mealId),
        "atMs": .write(member.atMs), "offsetMinutes": .write(member.offsetMinutes),
        "method": .write(member.method.rawValue), "name": .write(member.name),
      ])
    }
    let photos = dish.photos.map { photo in
      JSONValue.object(["itemId": .string(photo.itemId), "photoId": .string(photo.photoId)])
    }
    return try JSONValue.object([
      "itemId": .write(lead.itemId), "mealId": .write(dish.mealId),
      "atMs": .write(lead.atMs), "offsetMinutes": .write(lead.offsetMinutes),
      "pairOp": .write(dish.pairOp), "photos": .array(photos),
      "members": .array(members), "editItemId": .write(dish.editItemId),
      "name": .write(dish.fields.name.value), "nameOp": .write(dish.nameOp),
      "feeling": .write(dish.fields.feeling.answer), "feelingOp": .write(dish.feelingOp),
      "memo": .write(dish.fields.memo.value),
    ])
  }
  return try .object([
    "mealTargets": .write(result.mealTargets), "meals": .array(meals), "dishes": .array(dishes),
  ])
}
