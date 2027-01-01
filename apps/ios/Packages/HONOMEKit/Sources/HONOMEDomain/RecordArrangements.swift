import Foundation

/// One owner's records, on the same UTC millisecond clock as the shared cases.
public struct ArrangementSave: Decodable, Sendable {
  public let itemId: String
  public let mealId: String
  public let photoId: String
  public let atMs: Int64
  public let offsetMinutes: Int?

  public init(itemId: String, mealId: String, photoId: String, atMs: Int64, offsetMinutes: Int?) {
    self.itemId = itemId
    self.mealId = mealId
    self.photoId = photoId
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
  }

  fileprivate var order: (Int64, String) { (atMs, itemId) }
}

public struct ArrangementOperation: Sendable {
  public enum Action: Sendable {
    case assign(items: [String], mealId: String)
    case merge(other: String, earlier: String)
    case pair(items: [String], nameOp: String?, feelingOp: String?)
    case apart(items: [String])
  }

  public let op: String
  public let changedAt: Int64
  public let from: String
  public let action: Action

  public init(op: String, changedAt: Int64, from: String, action: Action) {
    self.op = op
    self.changedAt = changedAt
    self.from = from
    self.action = action
  }

  fileprivate var order: (Int64, String) { (changedAt, op) }
}

public struct ArrangementItemEdit: Decodable, Sendable {
  public let itemId: String
  public let pairOp: String?
  public let edit: ItemEdit

  public init(itemId: String, pairOp: String?, edit: ItemEdit) {
    self.itemId = itemId
    self.pairOp = pairOp
    self.edit = edit
  }

  private enum CodingKeys: String, CodingKey { case itemId, pairOp }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    itemId = try container.decode(String.self, forKey: .itemId)
    pairOp = try container.decodeIfPresent(String.self, forKey: .pairOp)
    edit = try ItemEdit(from: decoder)
  }

  fileprivate var order: (Int64, String) { (edit.changedAt, edit.op) }
}

public struct ArrangedDish: Sendable {
  public let photos: [ArrangementSave]
  public let mealId: String
  public let pairOp: String?
  public let nameOp: String?
  public let feelingOp: String?
  public let fields: CurrentItemFields
}

public struct ArrangedMeal: Sendable {
  public let mealId: String
  public let sourceMealIds: [String]
  public let memo: String?
  public let placeId: String?
}

public struct RecordArrangement: Sendable {
  public let mealTargets: [String: String]
  /// Each original's effective meal, even when it is displayed with a lead in another meal.
  public let memberships: [String: String]
  public let meals: [ArrangedMeal]
  public let dishes: [ArrangedDish]
}

public struct PairNameCandidate: Decodable, Sendable {
  public let itemId: String
  public let atMs: Int64
  public let name: String?
  public let nameOp: String?

  public init(itemId: String, atMs: Int64, name: String?, nameOp: String?) {
    self.itemId = itemId
    self.atMs = atMs
    self.name = name
    self.nameOp = nameOp
  }
}

/// Offers distinct names in capture order, with a default when no choice is needed.
public func pairNameChoices(_ candidates: [PairNameCandidate])
  -> (choices: [PairNameCandidate], defaultItemId: String?)
{
  let ordered = candidates.sorted { ($0.atMs, $0.itemId) < ($1.atMs, $1.itemId) }
  var names: Set<Data> = []
  let choices = ordered.filter {
    guard let name = $0.name, !name.isEmpty else { return false }
    // JavaScript compares the code units, including different Unicode normalizations.
    return names.insert(Data(name.utf8)).inserted
  }
  return (choices, choices.count > 1 ? nil : (choices.first ?? ordered.first)?.itemId)
}

private final class PhotoGroup {
  let items: [String]
  let pair: ArrangementOperation?
  let previous: [PhotoGroup]

  init(items: [String], pair: ArrangementOperation? = nil, previous: [PhotoGroup] = []) {
    self.items = items
    self.pair = pair
    self.previous = previous
  }

  func excluding(_ selected: Set<String>) -> PhotoGroup {
    .init(items: items.filter { !selected.contains($0) }, pair: pair, previous: previous)
  }
}

private struct GroupEdits {
  let byItem: [String: [ArrangementItemEdit]]
  let byPair: [String: [ArrangementItemEdit]]
  let byOp: [String: ArrangementItemEdit]

  init(_ edits: [ArrangementItemEdit]) {
    let ordered = edits.sorted { $0.order > $1.order }
    byItem = Dictionary(grouping: ordered, by: \.itemId)
    byPair = Dictionary(grouping: ordered.filter { $0.pairOp != nil }) { $0.pairOp ?? "" }
    byOp = Dictionary(ordered.map { ($0.edit.op, $0) }, uniquingKeysWith: { first, _ in first })
  }

  func original<Value>(_ id: String, _ field: KeyPath<ItemEdit, Value?>) -> ArrangementItemEdit? {
    byItem[id]?.first { $0.edit[keyPath: field] != nil }
  }

  func pair<Value>(
    _ pair: String, live: Set<String>, _ field: KeyPath<ItemEdit, Value?>,
    before: ArrangementOperation? = nil
  ) -> ArrangementItemEdit? {
    byPair[pair]?.first { edit in
      edit.edit[keyPath: field] != nil && live.contains(edit.itemId)
        && (before.map { edit.order < $0.order } ?? true)
    }
  }
}

private func applyPhotoGrouping(
  _ operation: ArrangementOperation, selected: [String], pairing: Bool,
  groups: inout [String: PhotoGroup]
) {
  let selectedIDs = Set(selected)
  var seen: Set<ObjectIdentifier> = []
  let affected = selected.compactMap { groups[$0] }.filter {
    seen.insert(ObjectIdentifier($0)).inserted
  }
  if pairing {
    let joined = PhotoGroup(items: affected.flatMap(\.items), pair: operation, previous: affected)
    for id in joined.items { groups[id] = joined }
  } else {
    for group in affected {
      let remaining = group.excluding(selectedIDs)
      for id in remaining.items { groups[id] = remaining }
      for id in group.items where selectedIDs.contains(id) {
        groups[id] = PhotoGroup(items: [id])
      }
    }
  }
}

package func joinedArrangementMemos(_ memos: [String?]) -> String? {
  let text = memos.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
  return text.isEmpty ? nil : text
}

private func groupMemo(
  _ group: PhotoGroup, photos: [ArrangementSave], edits: GroupEdits
) -> (value: String?, changedAt: Int64?) {
  struct Part {
    let group: PhotoGroup
    let photos: [ArrangementSave]
    let before: ArrangementOperation?
  }

  var pending = [Part(group: group, photos: photos, before: nil)]
  var parts: [String?] = []
  var changedAt: Int64?
  while let part = pending.popLast(), let first = part.photos.first {
    let memo: ArrangementItemEdit?
    if part.photos.count > 1, let pair = part.group.pair {
      let photosByID = Dictionary(uniqueKeysWithValues: part.photos.map { ($0.itemId, $0) })
      memo = edits.pair(pair.op, live: Set(photosByID.keys), \.memo, before: part.before)
      if memo == nil {
        let previous = part.group.previous.compactMap { previous -> Part? in
          let photos = previous.items.compactMap { photosByID[$0] }.sorted { $0.order < $1.order }
          guard !photos.isEmpty else { return nil }
          return Part(group: previous, photos: photos, before: pair)
        }
        pending += previous.sorted {
          guard let left = $0.photos.first, let right = $1.photos.first else { return false }
          return left.order > right.order
        }
        continue
      }
    } else {
      memo = edits.original(first.itemId, \.memo)
    }
    parts.append(memo?.edit.memo?.value)
    if let stamp = memo?.edit.changedAt { changedAt = max(changedAt ?? stamp, stamp) }
  }
  return (joinedArrangementMemos(parts), changedAt)
}

private func arrangedDish(
  _ group: PhotoGroup, lead: ArrangementSave, photos: [ArrangementSave], mealId: String,
  edits: GroupEdits
) -> ArrangedDish {
  let first = lead.itemId
  let pair = photos.count > 1 ? group.pair : nil
  var name = edits.original(first, \.name)
  var feeling = edits.original(first, \.feeling)
  var memo = edits.original(first, \.memo).map { ($0.edit.memo?.value, $0.edit.changedAt) }
  if let pair, case .pair(_, let nameOp, let feelingOp) = pair.action {
    let live = Set(photos.map(\.itemId))
    let selectedName = nameOp.flatMap { edits.byOp[$0] }.flatMap {
      live.contains($0.itemId) && $0.edit.name?.value != nil ? $0 : nil
    }
    let chosenName =
      selectedName
      ?? photos.lazy.compactMap { edits.original($0.itemId, \.name) }
      .first { $0.edit.name?.value != nil }
    name = edits.pair(pair.op, live: live, \.name) ?? chosenName

    let selectedFeeling = feelingOp.flatMap { edits.byOp[$0] }.flatMap {
      live.contains($0.itemId) && $0.edit.feeling?.answer != nil ? $0 : nil
    }
    let namedFeeling = edits.original(chosenName?.itemId ?? first, \.feeling)
    feeling =
      edits.pair(pair.op, live: live, \.feeling)
      ?? selectedFeeling
      ?? (namedFeeling?.edit.feeling?.answer != nil ? namedFeeling : nil)
      ?? photos.lazy.compactMap { edits.original($0.itemId, \.feeling) }
      .first { $0.edit.feeling?.answer != nil }
    let combined = groupMemo(group, photos: photos, edits: edits)
    memo = combined.changedAt.map { (combined.value, $0) }
  }
  return .init(
    photos: photos, mealId: mealId, pairOp: pair?.op, nameOp: name?.edit.op,
    feelingOp: feeling?.edit.op,
    fields: .init(
      name: .init(value: name?.edit.name?.value, changedAt: name?.edit.changedAt),
      memo: .init(value: memo?.0, changedAt: memo?.1),
      feeling: .init(
        answer: feeling?.edit.feeling?.answer, changedAt: feeling?.edit.changedAt,
        answeredAt: feeling?.edit.feeling?.answeredAt)))
}

package struct MealSources {
  package let memoOrder: [String]
  package let placeOrder: [String]

  init(_ id: String) {
    memoOrder = [id]
    placeOrder = [id]
  }

  init(retained: Self, absorbed: Self, retainedFirst: Bool) {
    memoOrder =
      retainedFirst
      ? retained.memoOrder + absorbed.memoOrder : absorbed.memoOrder + retained.memoOrder
    placeOrder = retained.placeOrder + absorbed.placeOrder
  }
}

package struct MealLinks {
  var links: [String: String] = [:]
  var sources: [String: MealSources] = [:]

  package init(_ arrangements: [ArrangementOperation]) {
    let operations = Dictionary(
      arrangements.map { ($0.op, $0) }, uniquingKeysWith: { _, last in last })
    for operation in operations.values.sorted(by: { $0.order < $1.order }) {
      if case .merge(let other, let earlier) = operation.action {
        merge(from: operation.from, other: other, earlier: earlier)
      }
    }
  }

  package func sources(for meal: String) -> MealSources {
    sources[meal] ?? MealSources(meal)
  }

  package mutating func target(_ id: String) -> String {
    var root = id
    while let next = links[root] { root = next }
    if root != id { links[id] = root }
    return root
  }

  package mutating func targets() -> [String: String] {
    Dictionary(uniqueKeysWithValues: Array(links.keys).map { ($0, target($0)) })
  }

  private mutating func merge(from: String, other: String, earlier: String) {
    let retained = target(from)
    let absorbed = target(other)
    guard retained != absorbed else { return }
    let retainedFirst = target(earlier) == retained
    sources[retained] = MealSources(
      retained: sources[retained] ?? MealSources(retained),
      absorbed: sources.removeValue(forKey: absorbed) ?? MealSources(absorbed),
      retainedFirst: retainedFirst)
    links[absorbed] = retained
  }
}

/// Replays changes in logical order. Unknown saves are ignored until they can be replayed with
/// their originals. Removed originals participate in historical grouping but are never displayed.
public func resolveRecordArrangements(
  saves: [ArrangementSave], arrangements: [ArrangementOperation],
  edits: [ArrangementItemEdit], removed: Set<String> = [],
  mealMemos: [String: [MealMemoEdit]] = [:], places: [RecordPlaceDecision] = []
) -> RecordArrangement {
  let savesByID = Dictionary(saves.map { ($0.itemId, $0) }, uniquingKeysWith: { _, last in last })
  var memberships = savesByID.mapValues(\.mealId)
  var groups = savesByID.mapValues { PhotoGroup(items: [$0.itemId]) }
  var links = MealLinks(arrangements)
  let operations = Dictionary(
    arrangements.map { ($0.op, $0) }, uniquingKeysWith: { _, last in last })
  for operation in operations.values.sorted(by: { $0.order < $1.order }) {
    switch operation.action {
    case .merge:
      break
    case .assign(let items, let meal):
      for id in items { memberships[id] = meal }
    case .apart(let items):
      for id in items { memberships[id] = operation.from }
      applyPhotoGrouping(operation, selected: items, pairing: false, groups: &groups)
    case .pair(let items, _, _):
      applyPhotoGrouping(operation, selected: items, pairing: true, groups: &groups)
    }
  }

  let groupEdits = GroupEdits(edits)
  var liveMemberships: [String: String] = [:]
  var seen: Set<ObjectIdentifier> = []
  var dishes: [ArrangedDish] = []
  for save in savesByID.values.sorted(by: { $0.order < $1.order })
  where !removed.contains(save.itemId) {
    let meal = links.target(memberships[save.itemId] ?? save.mealId)
    liveMemberships[save.itemId] = meal
    guard let group = groups[save.itemId], seen.insert(ObjectIdentifier(group)).inserted else {
      continue
    }
    let photos = group.items.filter { !removed.contains($0) }.compactMap { savesByID[$0] }
      .sorted { $0.order < $1.order }
    dishes.append(arrangedDish(group, lead: save, photos: photos, mealId: meal, edits: groupEdits))
  }

  let placesByID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
  let placesByMeal = Dictionary(grouping: places, by: \.mealId)
  let meals = Set(dishes.map(\.mealId)).sorted().map { meal in
    let sources = links.sources(for: meal)
    let place = sources.placeOrder.lazy.compactMap { id in
      let local = placesByMeal[id] ?? []
      let foreignParents = local.compactMap { decision -> RecordPlaceDecision? in
        guard let parent = decision.previousId.flatMap({ placesByID[$0] }),
          parent.mealId != id
        else { return nil }
        return parent
      }
      return winningPlace(mealID: id, decisions: local + foreignParents)
    }.first
    return ArrangedMeal(
      mealId: meal, sourceMealIds: sources.memoOrder,
      memo: joinedArrangementMemos(
        sources.memoOrder.map { resolveMealMemo(mealMemos[$0] ?? [])?.value }),
      placeId: place)
  }
  return .init(
    mealTargets: links.targets(), memberships: liveMemberships, meals: meals, dishes: dishes)
}
