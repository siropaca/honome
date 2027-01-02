import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

/// The items and place presented before the user chose an arrangement.
public struct RecordArrangementMeal: Sendable {
  public let id: UUID
  public let items: [RecordItemView]
  public let place: RecordMealPlace

  public init(_ review: RecordMealReview) {
    self.init(id: review.id, items: review.items, place: review.place)
  }

  public init(id: UUID, items: [RecordItemView], place: RecordMealPlace) {
    self.id = id
    self.items = items.sorted { ($0.atMs, $0.id.recordKey) < ($1.atMs, $1.id.recordKey) }
    self.place = place
  }

  /// Distinct names to present when there is a choice, in capture order.
  public func nameChoices(selected: Set<UUID>) -> [RecordArrangementNameChoice] {
    let choices = names(in: items.filter { selected.contains($0.id) }).choices
    guard choices.count > 1 else { return [] }
    return choices.compactMap { candidate in
      guard let id = UUID(uuidString: candidate.itemId), let name = candidate.name else {
        return nil
      }
      return .init(itemID: id, name: name)
    }
  }

  /// Meal IDs for the place prompt, starting with the meal the user opened.
  public func placeChoices(with other: Self) -> [UUID] {
    placeCandidates(with: other).map(\.mealID)
  }

  /// The exact options shown to the user, including a kind for home and region rows.
  public func placeCandidates(with other: Self) -> [RecordArrangementPlaceChoice] {
    guard let first = RecordArrangementPlaceChoice(self),
      let second = RecordArrangementPlaceChoice(other),
      first.kind != second.kind
        || first.displayName.map({ Data($0.utf8) })
          != second.displayName.map({ Data($0.utf8) })
    else { return [] }
    return [first, second]
  }

  public var firstDay: DayKey? { items.first?.clock?.day }
}

public struct RecordArrangementNameChoice: Equatable, Sendable {
  public let itemID: UUID
  public let name: String
}

public enum RecordArrangementAction: Sendable {
  /// Selection IDs identify the displayed dishes. All members of each dish are included.
  case split(selected: Set<UUID>)
  case move(selected: Set<UUID>, to: RecordArrangementMeal)
  /// A selected place is identified by its meal ID.
  case merge(with: RecordArrangementMeal, selectedPlace: UUID?)
  /// A selected name is identified by the dish ID in the prompt.
  case pair(selected: Set<UUID>, selectedName: UUID?)
  case apart(itemID: UUID)
}

public struct RecordArrangementSaved: Equatable, Sendable {
  public let mealID: UUID
  public let itemID: UUID
  public let itemCount: Int
}

public enum RecordArrangementSelectionChange: Error, Equatable, Sendable {
  case itemsGone, itemsMoved, destinationGone, selectionNowEntireMeal, groupsChanged
  case namesChanged, placesChanged, sessionChanged
}

public enum RecordArrangementCompletion: Equatable, Sendable {
  case saved(RecordArrangementSaved)
  case chooseAgain(RecordArrangementSelectionChange)
  case insufficientSpace, operationTooLarge
}

public struct RecordArrangementPlaceChoice: Equatable, Sendable {
  public let mealID: UUID
  public let kind: PlaceRecordBodyDecisionKind
  public let displayName: String?
  private let decisionID: String

  fileprivate init?(_ meal: RecordArrangementMeal) {
    guard case .decided(let decision, let shop) = meal.place, decision.kind != .none
    else { return nil }
    mealID = meal.id
    kind = decision.kind
    displayName = shop?.name ?? decision.region?.label
    decisionID = decision.decisionId
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.mealID == rhs.mealID && lhs.kind == rhs.kind && lhs.decisionID == rhs.decisionID
      && lhs.displayName.map { Data($0.utf8) } == rhs.displayName.map { Data($0.utf8) }
  }
}

private func names(in items: [RecordItemView])
  -> (choices: [PairNameCandidate], defaultItemId: String?)
{
  pairNameChoices(
    items.map { .init(itemId: $0.id.recordKey, atMs: $0.atMs, name: $0.name, nameOp: $0.nameOp) })
}

extension RecordItemView {
  var arrangementOriginals: [UUID] { members.map(\.id) }
}

/// The context for additional local writes that must be committed with the arrangement.
struct RecordArrangementWrite {
  let body: ArrangeRecordBody
  let source: RecordArrangementMeal
  let other: RecordArrangementMeal?
  let selectedPlace: UUID?
  let atMs: Int64
}

extension RecordStorage {
  /// Commits the displayed selection against the current authenticated records.
  /// Callers should disable the action before awaiting and refresh on `chooseAgain`.
  public func commitArrangement(
    from shown: RecordArrangementMeal, action: RecordArrangementAction, atMs: Int64,
    usage: RecordEditUsageConsent? = nil
  ) throws -> RecordArrangementCompletion {
    do {
      return try access { store in
        try store.writeWithEditUsage(usage) { db, usage in
          try store.commitArrangement(db, from: shown, action: action, atMs: atMs, usage: usage) {
            try store.writeArrangementPlace($0, change: $1)
          }
        }
      }
    } catch let reason as RecordArrangementSelectionChange {
      return .chooseAgain(reason)
    } catch RecordStoreError.wrongSession {
      return .chooseAgain(.sessionChanged)
    } catch RecordStoreError.insufficientSpace {
      return .insufficientSpace
    } catch RecordEditError.operationTooLarge {
      return .operationTooLarge
    } catch let error where StoreError.isOutOfSpace(error) {
      return .insufficientSpace
    }
  }
}

extension RecordStore {
  func commitArrangement(
    _ db: Database, from shown: RecordArrangementMeal, action: RecordArrangementAction,
    atMs: Int64, usage: RecordEditUsageConsent?,
    additionalWrites: (Database, RecordArrangementWrite) throws -> Void = { _, _ in }
  ) throws -> RecordArrangementCompletion {
    let from = shown.id.recordKey
    let current = try arrangementMeal(db, id: shown.id)
    guard let first = current.items.first else { throw RecordArrangementSelectionChange.itemsGone }

    let target: RecordArrangementMeal?
    let selected: Set<UUID>
    switch action {
    case .split(let ids), .pair(let ids, _):
      (target, selected) = (nil, ids)
    case .move(let ids, let destination):
      target = try arrangementDestination(db, from: current, to: destination)
      selected = ids
    case .merge(let destination, _):
      target = try arrangementDestination(db, from: current, to: destination)
      selected = Set(shown.items.map(\.id))
    case .apart(let id):
      (target, selected) = (nil, [id])
    }

    let shownItems = shown.items.filter { selected.contains($0.id) }
    guard !shownItems.isEmpty, shownItems.count == selected.count else {
      throw RecordArrangementSelectionChange.itemsGone
    }
    let items = try arrangementSelection(db, shown: shownItems, current: current)
    guard let firstSelected = items.first else { throw RecordArrangementSelectionChange.itemsGone }
    var linked = try arrangementItemKeys(db, items: items)
    guard let firstOriginal = linked.first else { throw RecordArrangementSelectionChange.itemsGone }
    var selectedPlace: UUID?
    if case .merge(let destination, let chosen) = action, let target {
      let choices = current.placeCandidates(with: target)
      guard shown.placeCandidates(with: destination) == choices,
        chosen.map({ id in choices.contains { $0.mealID == id } }) ?? choices.isEmpty
      else { throw RecordArrangementSelectionChange.placesChanged }
      selectedPlace = chosen
      let otherItems = try arrangementSelection(db, shown: destination.items, current: target)
      guard !otherItems.isEmpty else { throw RecordArrangementSelectionChange.destinationGone }
      linked += try arrangementItemKeys(db, items: otherItems)
    }

    let touchedMeals = Set([from, target?.id.recordKey].compactMap { $0 })
    let changedAt = try arrangementChangedAt(db, items: Set(linked), meals: touchedMeals, now: atMs)
    let date = recordDate(changedAt)
    let op = try UUID.recordID(atMs: atMs).recordKey
    let body: ArrangeRecordBody
    let mealID: UUID
    let event: RecordEditUsageEvent
    let itemID = firstSelected.id
    let count: Int

    switch action {
    case .split, .move:
      guard shownItems.count < shown.items.count, items.count < current.items.count else {
        throw RecordArrangementSelectionChange.selectionNowEntireMeal
      }
      if let target {
        mealID = target.id
        body = .move(
          .init(
            owner: owner, op: op, changedAt: date, from: from, itemId: firstOriginal,
            to: mealID.recordKey, items: linked))
        event = .dishMove
      } else {
        mealID = try UUID.recordID(atMs: atMs)
        body = .split(
          .init(
            owner: owner, op: op, changedAt: date, from: from, itemId: firstOriginal,
            to: mealID.recordKey, items: linked,
            pending: try arrangementPendingSave(db, meal: current)))
        event = .mealSplit
      }
      count = items.count
    case .merge:
      guard let target, let otherFirst = target.items.first else {
        throw RecordArrangementSelectionChange.destinationGone
      }
      mealID = shown.id
      let earlier =
        (first.atMs, from) < (otherFirst.atMs, target.id.recordKey) ? shown.id : target.id
      body = .merge(
        .init(
          owner: owner, op: op, changedAt: date, from: from, itemId: firstOriginal,
          other: target.id.recordKey, earlier: earlier.recordKey))
      event = .mealMerge
      count = current.items.count + target.items.count
    case .pair(_, let chosen):
      guard items.count >= 2 else { throw RecordArrangementSelectionChange.itemsGone }
      let sources = try arrangementPairSources(
        db, shown: shownItems, current: items, chosen: chosen, op: op, atMs: changedAt)
      mealID = shown.id
      body = .pair(
        .init(
          owner: owner, op: op, changedAt: date, from: from, itemId: firstOriginal,
          items: linked, nameOp: sources.name, feelingOp: sources.feeling))
      event = .dishPair
      count = 1
    case .apart:
      guard linked.count >= 2, let before = shownItems.first else {
        throw RecordArrangementSelectionChange.groupsChanged
      }
      let writtenNames = before.writtenMemberNames
      guard
        writtenNames.isEmpty || before.arrangementOriginals == firstSelected.arrangementOriginals
      else { throw RecordArrangementSelectionChange.groupsChanged }
      guard writtenNames == firstSelected.writtenMemberNames else {
        throw RecordArrangementSelectionChange.namesChanged
      }
      mealID = shown.id
      body = .apart(
        .init(
          owner: owner, op: op, changedAt: date, from: from, itemId: firstOriginal, items: linked))
      event = .dishApart
      count = linked.count
    }

    try writeArrangement(db, body: body, meal: mealID.recordKey, items: linked, atMs: atMs)

    try additionalWrites(
      db,
      .init(body: body, source: current, other: target, selectedPlace: selectedPlace, atMs: atMs))
    try recordEditUsage(db, events: [event], atMs: atMs, consent: usage)
    let resultItem: UUID
    if case .merge = action {
      guard let first = try recordItems(db, meal: from).last else {
        throw RecordStoreError.notFound
      }
      resultItem = first.id
    } else {
      resultItem = itemID
    }
    return .saved(.init(mealID: mealID, itemID: resultItem, itemCount: count))
  }

  func writeArrangement(
    _ db: Database, body: ArrangeRecordBody, meal: String, items: [String], atMs: Int64,
    saveGroup: String? = nil
  ) throws {
    let bytes = try APICodec.encoder().encode(body)
    guard bytes.count <= RecordLimits.operationBytes else {
      throw RecordEditError.operationTooLarge
    }
    let operation = try body.validateArrangement()
    try projectArrangement(db, operation: operation, raw: bytes, madeHere: true)
    try enqueue(
      db, bytes: bytes, op: operation.op, kind: "arrange", save: nil, meal: meal,
      atMs: atMs, items: items, timingAtMs: atMs, saveGroup: saveGroup)
  }

  private func arrangementMeal(_ db: Database, id: UUID) throws -> RecordArrangementMeal {
    let items = try recordItems(db, meal: id.recordKey)
    let place: RecordMealPlace
    if let winner = try displayedPlaceDecision(db, meal: id.recordKey) {
      place = .decided(winner.decision, shop: winner.shop)
    } else {
      place = items.contains(where: \.locating) ? .locating : .unknown
    }
    return .init(id: id, items: items, place: place)
  }

  private func arrangementDestination(
    _ db: Database, from: RecordArrangementMeal, to shown: RecordArrangementMeal
  ) throws -> RecordArrangementMeal {
    let latest = try arrangementMeal(db, id: shown.id)
    guard latest.id != from.id, let day = latest.firstDay, day == from.firstDay else {
      throw RecordArrangementSelectionChange.destinationGone
    }
    return latest
  }

  /// Validates each original against the current group. Only a tombstone can shrink a selection.
  private func arrangementSelection(
    _ db: Database, shown: [RecordItemView], current: RecordArrangementMeal
  ) throws -> [RecordItemView] {
    let originals = shown.flatMap(\.arrangementOriginals)
    let removed = Set(
      try String.fetchAll(
        db,
        sql: """
          SELECT r.item_id FROM json_each(?) AS keys
          CROSS JOIN removed_items r ON r.account_id = ? AND r.item_id = keys.value
          """, arguments: [arrangementKeys(originals.map(\.recordKey)), owner]))
    var byOriginal: [UUID: RecordItemView] = [:]
    for item in current.items {
      for original in item.arrangementOriginals { byOriginal[original] = item }
    }
    let surviving = try shown.compactMap { before -> RecordItemView? in
      let ids = before.arrangementOriginals.filter { !removed.contains($0.recordKey) }
      guard let first = ids.first else { return nil }
      guard let after = byOriginal[first] else {
        throw RecordArrangementSelectionChange.itemsMoved
      }
      guard after.arrangementOriginals == ids,
        ids.count == 1 || before.pairOp == after.pairOp
      else { throw RecordArrangementSelectionChange.groupsChanged }
      return after
    }
    return surviving.sorted { ($0.atMs, $0.id.recordKey) < ($1.atMs, $1.id.recordKey) }
  }

  private func arrangementItemKeys(_ db: Database, items: [RecordItemView]) throws -> [String] {
    try String.fetchAll(
      db,
      sql: """
        SELECT i.item_id FROM json_each(?) AS keys
        CROSS JOIN items i ON i.account_id = ? AND i.item_id = keys.value
        ORDER BY i.at, i.item_id
        """,
      arguments: [arrangementKeys(items.flatMap(\.arrangementOriginals).map(\.recordKey)), owner])
  }

  private func arrangementPendingSave(_ db: Database, meal: RecordArrangementMeal) throws -> String?
  {
    guard case .locating = meal.place else { return nil }
    return try String.fetchOne(
      db,
      sql: """
        SELECT l.save_id FROM json_each(?) AS keys
        CROSS JOIN items i ON i.account_id = ? AND i.item_id = keys.value
        JOIN item_locations l ON l.account_id = i.account_id AND l.item_id = i.item_id
          AND l.op = (SELECT x.op FROM item_locations x
            WHERE x.account_id = i.account_id AND x.item_id = i.item_id
            ORDER BY x.op <> x.save_id DESC, x.resolved_at DESC, x.op DESC LIMIT 1)
        WHERE l.state = 'pending' ORDER BY i.at DESC, i.item_id DESC LIMIT 1
        """,
      arguments: [
        arrangementKeys(meal.items.flatMap(\.arrangementOriginals).map(\.recordKey)), owner,
      ])
  }

  private func arrangementPairSources(
    _ db: Database, shown: [RecordItemView], current: [RecordItemView], chosen: UUID?,
    op: String, atMs: Int64
  ) throws -> (name: String?, feeling: String?) {
    let before = names(in: shown).choices
    let latest = names(in: current)
    let hasPrompt = before.count > 1
    if hasPrompt || latest.choices.count > 1 {
      guard hasPrompt, before.count == latest.choices.count,
        zip(before, latest.choices).allSatisfy({
          $0.itemId == $1.itemId && $0.name.map { Data($0.utf8) } == $1.name.map { Data($0.utf8) }
        }),
        let chosen, latest.choices.contains(where: { $0.itemId == chosen.recordKey })
      else { throw RecordArrangementSelectionChange.namesChanged }
    }
    let nameID = hasPrompt ? chosen?.recordKey : latest.defaultItemId
    let named = current.first { $0.id.recordKey == nameID }
    let nameOp = latest.choices.first { $0.itemId == nameID }?.nameOp
    let withFeeling =
      named?.feelingAnswer != nil ? named : current.first { $0.feelingAnswer != nil }
    let feelingOp = try withFeeling.flatMap { item -> String? in
      if item.pairOp != nil,
        let op = try arrangedDishes(db, leads: [item.id.recordKey])[item.id.recordKey]?.feelingOp
      {
        return op
      }
      return try arrangementFeelingOp(db, item: item)
    }

    let memo = current.compactMap(\.memo).filter { !$0.isEmpty }.joined(separator: "\n")
    if !memo.isEmpty, let lead = current.first {
      let edit = ItemEdit(op: op, changedAt: atMs, memo: .init(value: memo))
      _ = try encodeItemEdit(
        db, item: lead.id.recordKey, edit: edit,
        offsetMinutes: lead.offsetMinutes ?? 0, pairOp: op)
    }
    return (nameOp, feelingOp)
  }

  private func arrangementFeelingOp(_ db: Database, item: RecordItemView) throws -> String? {
    try String.fetchOne(
      db,
      sql: """
        SELECT op FROM item_edits WHERE account_id = ? AND item_id = ? AND field = 'feeling'
        ORDER BY changed_at DESC, op DESC LIMIT 1
        """, arguments: [owner, item.id.recordKey])
  }
}
