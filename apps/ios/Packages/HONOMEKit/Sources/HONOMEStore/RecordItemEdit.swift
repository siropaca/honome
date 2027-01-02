import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

public enum RecordEditError: Error, Equatable {
  case operationTooLarge, itemGone
  case feelingInProgress, staleFeelingRound, feelingAlreadySent
  case invalidEdit, invalidText, staleDraftRevision, unreadableDraft
}

public enum RecordEditCompletion: Equatable, Sendable {
  case saved, unchanged, itemGone
}

struct RecordItemEditDestination {
  let itemID: UUID
  let mealID: UUID
  let pairOp: UUID?
  let requiresName: Bool
  let displayedFields: CurrentItemFields
  let editTimes: RecordItemEditContext.OriginalEditTimes
}

extension RecordStorage {
  /// Saves the card's committed input and outgoing work as one transaction.
  public func completeItemEdit(
    _ payload: RecordEditDraftPayload, expectedRevision: Int64, unnamedLabel: String, atMs: Int64,
    offsetMinutes: Int, usage: RecordEditUsageConsent? = nil
  ) throws -> RecordEditCompletion {
    try completeItemEdit(
      payload, expectedRevision: expectedRevision, unnamedLabel: unnamedLabel, atMs: atMs,
      offsetMinutes: offsetMinutes, usage: usage, question: nil)
  }

  public func completeItemEdit(
    _ payload: RecordEditDraftPayload, expectedRevision: Int64, unnamedLabel: String, atMs: Int64,
    offsetMinutes: Int,
    usage: RecordEditUsageConsent? = nil, question: RecordFeelingQuestionOpening?
  ) throws -> RecordEditCompletion {
    try access { store in
      try store.writeWithEditUsage(usage) { db, usage in
        try store.completeItemEdit(
          db, payload: payload, expectedRevision: expectedRevision, unnamedLabel: unnamedLabel,
          atMs: atMs,
          offsetMinutes: offsetMinutes, usage: usage, question: question)
      }
    }
  }
}

extension RecordStore {
  func completeItemEdit(
    _ db: Database, payload: RecordEditDraftPayload, expectedRevision: Int64, unnamedLabel: String,
    atMs: Int64,
    offsetMinutes: Int, usage: RecordEditUsageConsent?, question: RecordFeelingQuestionOpening?
  ) throws -> RecordEditCompletion {
    let start = payload.start
    let item = start.itemID.recordKey
    let revision = try nextItemEditDraftRevision(db, item: item, expected: expectedRevision)
    // The text-only commit cannot consume a selected photo.
    guard payload.photo == nil else { throw RecordEditError.invalidEdit }
    guard
      let target = try itemEditDestination(
        db, itemID: start.itemID, editItemID: start.editItemID, pairOp: start.pairOp)
    else { return .itemGone }
    guard !hasUnderPhotoFeeling(itemID: start.itemID, editItemID: target.itemID) else {
      throw RecordEditError.feelingInProgress
    }
    let name: String?
    let memo: String?
    do {
      name = try normalizeItemName(payload.name, unnamedLabel: unnamedLabel)
    } catch ItemEditValueError.invalidText {
      throw RecordEditError.invalidText
    }
    guard
      !payload.requiresName(whenUnattached: target.requiresName)
        || isRecordable(photoCount: 0, name: name)
    else {
      throw RecordEditError.invalidText
    }
    let retargeted = target.itemID != (start.editItemID ?? start.itemID)
    let baseline = retargeted ? target.displayedFields : start.fields
    let previousMemo = retargeted ? displayedMemo(baseline.memo.value) : baseline.memo.value
    switch finalizeMemo(payload.memo, previous: previousMemo) {
    case .unchanged: memo = previousMemo
    case .changed(let value): memo = value
    case .tooLong: throw RecordEditError.operationTooLarge
    case .invalidText: throw RecordEditError.invalidText
    }
    let nameChanged = !sameItemText(name, baseline.name.value)
    let memoChanged = !sameItemText(memo, previousMemo)
    let feelingChanged = payload.feelingAnswer != baseline.feeling.answer
    let meal = target.mealID.recordKey
    let fromQuestion = question?.matches(meal: meal, ticket: ticket) == true

    var events: [RecordEditUsageEvent] = []
    if nameChanged || memoChanged || feelingChanged {
      let feeling: ItemFeelingEdit<Int64>?
      if feelingChanged {
        let changedInCard = payload.feelingAnswer != start.fields.feeling.answer
        guard let answeredAt = payload.feelingAnsweredAt ?? (changedInCard ? nil : atMs)
        else { throw RecordEditError.invalidEdit }
        feeling = .init(
          answer: payload.feelingAnswer, answeredAt: answeredAt,
          surface: fromQuestion ? "askedCard" : "card")
        if changedInCard {
          let surface: RecordFeelingUsageSurface = fromQuestion ? .askedCard : .card
          events.append(
            payload.feelingAnswer == nil ? .feelingCleared(surface) : .feelingSet(surface))
          if payload.feelingAnswer != nil,
            try claimMealQuestionAnswer(
              db, meal: meal, atMs: atMs, fromOpenedQuestion: fromQuestion)
          {
            events.append(.askAnswered)
          }
        }
      } else {
        feeling = nil
      }
      if nameChanged, start.fields.name.value == nil, name != nil { events.append(.nameSet) }
      var observed: [Int64?] = []
      if nameChanged {
        observed += [
          start.fields.name.changedAt, start.originalEditTimes?.name, target.editTimes.name,
        ]
      }
      if memoChanged {
        observed += [
          start.fields.memo.changedAt, start.originalEditTimes?.memo, target.editTimes.memo,
        ]
      }
      if feelingChanged {
        observed += [
          start.fields.feeling.changedAt, start.originalEditTimes?.feeling,
          target.editTimes.feeling,
        ]
      }
      let edit = try ItemEdit(
        op: UUID.recordID(atMs: atMs).recordKey,
        changedAt: nextItemEditChangedAt(nowMs: atMs, observedChangedAt: observed),
        name: nameChanged ? .init(value: name) : nil,
        memo: memoChanged ? .init(value: memo) : nil, feeling: feeling)
      try writeItemEdit(
        db, item: target.itemID.recordKey, edit: edit, atMs: atMs, offsetMinutes: offsetMinutes,
        pairOp: target.pairOp?.recordKey)
    }
    try invalidateItemEditDraft(db, item: item, revision: revision, atMs: atMs)
    try recordEditUsage(db, events: events, atMs: atMs, consent: usage)
    return nameChanged || memoChanged || feelingChanged ? .saved : .unchanged
  }

  /// Writes the immutable UTF-8 body and its local projection using the same field values.
  func writeItemEdit(
    _ db: Database, item: String, edit: ItemEdit, atMs: Int64, offsetMinutes: Int,
    pairOp: String? = nil, saveGroup: String? = nil
  ) throws {
    let encoded = try encodeItemEdit(
      db, item: item, edit: edit, offsetMinutes: offsetMinutes, pairOp: pairOp)
    try enqueue(
      db, bytes: encoded.bytes, op: edit.op, kind: encoded.body.kind, save: nil, meal: nil,
      atMs: atMs, items: [item], saveGroup: saveGroup)
    try projectItemEdit(db, encoded.body, local: true)
  }

  /// Encodes and validates an edit without changing the database.
  func encodeItemEdit(
    _ db: Database, item: String, edit: ItemEdit, offsetMinutes: Int, pairOp: String?
  ) throws -> (body: EditRecordBody, bytes: Data) {
    guard (-840...840).contains(offsetMinutes), let build, build.number > 0,
      let install = try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1")
        .flatMap(UUID.init(uuidString:)), install.uuid.6 >> 4 == 4, install.uuid.8 >> 6 == 2
    else { throw RecordEditError.invalidEdit }
    let maxWireTime: Int64 = 253_402_300_799_999
    guard (0...maxWireTime).contains(edit.changedAt),
      edit.feeling.map({ (0...maxWireTime).contains($0.answeredAt) }) ?? true
    else { throw RecordEditError.invalidEdit }
    let feeling: EditRecordBodyFeeling?
    if let answer = edit.feeling {
      let value = answer.value.flatMap { EditRecordBodyFeelingValue(rawValue: $0.rawValue) }
      guard answer.value == nil || value != nil else { throw RecordEditError.invalidEdit }
      feeling = .init(
        value: value, answeredAt: recordDate(answer.answeredAt), surface: answer.surface,
        declined: answer.answer == .declined ? true : nil)
    } else {
      feeling = nil
    }
    let body = EditRecordBody(
      owner: owner, op: edit.op, changedAt: recordDate(edit.changedAt),
      itemId: item, pairOp: pairOp, installId: install.recordKey, build: build.number,
      offsetMin: offsetMinutes,
      name: edit.name.map { .init(value: $0.value) },
      memo: edit.memo.map { .init(value: $0.value) }, feeling: feeling)
    let bytes = try APICodec.encoder().encode(body)
    guard bytes.count <= RecordLimits.operationBytes else {
      throw RecordEditError.operationTooLarge
    }
    return (body, bytes)
  }

  /// Uses the same immutable projection for local writes, received bodies and recovery.
  func projectItemEdit(
    _ db: Database, _ body: EditRecordBody, local: Bool = false
  ) throws {
    var fields: [(field: String, value: String?, answeredAt: Int64?)] = []
    if let value = body.name { fields.append(("name", value.value, nil)) }
    if let value = body.memo { fields.append(("memo", value.value, nil)) }
    if let value = body.feeling {
      fields.append(
        (
          "feeling",
          value.declined == true ? FeelingAnswer.declined.rawValue : value.value?.rawValue,
          recordMilliseconds(value.answeredAt)
        ))
    }
    let previous = try Row.fetchAll(
      db,
      sql: """
        SELECT item_id, pair_op, field, value, changed_at, answered_at FROM item_edits
        WHERE account_id = ? AND op = ?
        """, arguments: [owner, body.op])
    let changedAt = recordMilliseconds(body.changedAt)
    if !previous.isEmpty {
      guard previous.count == fields.count,
        fields.allSatisfy({ field in
          previous.contains { row in
            row["field"] as String == field.field
              && row["item_id"] as String == body.itemId
              && row["changed_at"] as Int64 == changedAt
              && row["answered_at"] as Int64? == field.answeredAt
              && ((row["pair_op"] as String?) == nil || row["pair_op"] as String? == body.pairOp)
              && (sameItemText(row["value"], field.value)
                || (field.field == "feeling" && field.value == FeelingAnswer.declined.rawValue
                  && (row["value"] as String?) == nil))
          }
        })
      else { throw RecordSyncError.invalidBody }
      if let pairOp = body.pairOp {
        try db.execute(
          sql: """
            UPDATE item_edits SET pair_op = ?
            WHERE account_id = ? AND op = ? AND pair_op IS NULL
            """, arguments: [pairOp, owner, body.op])
      }
      if body.feeling?.declined == true {
        try db.execute(
          sql: """
            UPDATE item_edits SET value = 'declined'
            WHERE account_id = ? AND op = ? AND field = 'feeling' AND value IS NULL
            """, arguments: [owner, body.op])
        if db.changesCount > 0, let feeling = body.feeling {
          try answerMealQuestion(
            db, item: body.itemId, answeredAt: recordMilliseconds(feeling.answeredAt),
            local: local)
        }
      }
      return
    }
    for field in fields {
      try insertItemEditField(
        db, op: body.op, item: body.itemId, field: field.field, value: field.value,
        changedAt: changedAt, answeredAt: field.answeredAt, pairOp: body.pairOp)
    }
    if let feeling = body.feeling, feeling.value != nil || feeling.declined == true {
      try answerMealQuestion(
        db, item: body.itemId, answeredAt: recordMilliseconds(feeling.answeredAt),
        local: local)
    }
  }

  func insertItemEditField(
    _ db: Database, op: String, item: String, field: String, value: String?, changedAt: Int64,
    answeredAt: Int64? = nil, pairOp: String? = nil
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO item_edits
          (account_id, op, field, item_id, value, changed_at, answered_at, pair_op)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [owner, op, field, item, value, changedAt, answeredAt, pairOp])
  }

  /// Looks up the stable membership needed by the save, locate and replay paths.
  func liveItemSavedMeal(_ db: Database, item: String) throws -> String? {
    try String.fetchOne(
      db,
      sql: """
        SELECT m.meal_id FROM memberships m JOIN items i USING (account_id, item_id)
        WHERE i.account_id = ? AND i.item_id = ? AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        """, arguments: [owner, item])
  }

  /// Follows the representative of a live item to its displayed meal.
  func displayedItemMeal(_ db: Database, item: String) throws -> String? {
    try displayedItem(db, item: item)?.meal
  }

  func displayedItem(_ db: Database, item: String) throws -> (lead: String, meal: String)? {
    try Row.fetchOne(
      db,
      sql: """
        SELECT lead.item_id, lead.meal_id FROM record_memberships m
        JOIN record_meal_items lead ON lead.account_id = m.account_id AND lead.item_id = m.lead_id
        WHERE m.account_id = ? AND m.item_id = ? AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = m.account_id
            AND r.item_id IN (m.item_id, lead.item_id))
        """, arguments: [owner, item]
    ).map { ($0["item_id"], $0["meal_id"]) }
  }

  private func editableDish(_ db: Database, itemID: UUID) throws -> (RecordItemView, UUID)? {
    guard
      let identity = try displayedItem(db, item: itemID.recordKey),
      let meal = UUID(uuidString: identity.meal),
      let dish = try recordItems(db, meal: identity.meal, lead: identity.lead).first
    else { return nil }
    return (dish, meal)
  }

  func itemEditContext(_ db: Database, itemID: UUID) throws -> RecordItemEditContext? {
    guard let (dish, meal) = try editableDish(db, itemID: itemID) else { return nil }
    return .init(
      itemID: dish.id, mealID: meal, fields: dish.editFields, pairOp: dish.pairOp,
      editItemID: dish.editItemID,
      originalEditTimes: try itemEditTimes(db, item: dish.editItemID.recordKey))
  }

  func itemEditDestination(
    _ db: Database, itemID: UUID, editItemID: UUID?, pairOp: UUID?
  ) throws -> RecordItemEditDestination? {
    guard let (dish, meal) = try editableDish(db, itemID: itemID) else { return nil }
    // A legacy photo card keeps its original destination after separation.
    let legacyTarget =
      pairOp == nil || (dish.pairOp != pairOp && !dish.isWrittenWithoutPhoto) ? itemID : nil
    var target = dish.editItemID
    var targetMeal = meal
    var targetPair = dish.pairOp
    if let openedItem = editItemID ?? legacyTarget,
      let openedMeal = try openedItem == target
        ? meal.recordKey : displayedItemMeal(db, item: openedItem.recordKey),
      let openedMealID = UUID(uuidString: openedMeal)
    {
      target = openedItem
      targetMeal = openedMealID
      targetPair = pairOp
    }
    return .init(
      itemID: target, mealID: targetMeal, pairOp: targetPair,
      requiresName: target == dish.editItemID && dish.isWrittenWithoutPhoto,
      displayedFields: dish.editFields,
      editTimes: try itemEditTimes(db, item: target.recordKey))
  }

  private func itemEditTimes(_ db: Database, item: String) throws
    -> RecordItemEditContext.OriginalEditTimes
  {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT field, max(changed_at) AS changed_at FROM item_edits
        WHERE account_id = ? AND item_id = ? GROUP BY field
        """, arguments: [owner, item])
    let times = Dictionary(
      uniqueKeysWithValues: rows.map { ($0["field"] as String, $0["changed_at"] as Int64) })
    return .init(name: times["name"], memo: times["memo"], feeling: times["feeling"])
  }

  static let itemEditColumns = """
    edit_name.value AS edit_name, edit_name.op AS name_op, edit_name.changed_at AS name_changed_at,
    edit_memo.value AS edit_memo, edit_memo.changed_at AS memo_changed_at,
    edit_feeling.value AS edit_feeling, edit_feeling.changed_at AS feeling_changed_at,
    edit_feeling.answered_at AS feeling_answered_at
    """

  /// Looks up each winner by index, without reading the item's edit history.
  static let itemEditJoins = ["name", "memo", "feeling"].map { itemEditJoin($0) }
    .joined(separator: "\n")

  /// Joins the winning edit for a single field of an item.
  static func itemEditJoin(_ field: String) -> String {
    func newest(_ condition: String = "") -> String {
      """
      (SELECT e.op FROM item_edits e
        WHERE e.account_id = i.account_id AND e.item_id = i.item_id AND e.field = '\(field)'
          \(condition)
        ORDER BY e.changed_at DESC, e.op DESC LIMIT 1)
      """
    }
    let winner =
      if field == "name" {
        """
        CASE WHEN i.method = 'written' AND NOT EXISTS (
          SELECT 1 FROM item_photos p WHERE p.account_id = i.account_id AND p.item_id = i.item_id
        ) THEN coalesce(
          \(newest("AND e.pair_op IS NULL AND e.value <> '' AND e.op <> i.save_id")),
          (SELECT e.op FROM item_edits e WHERE e.account_id = i.account_id AND e.item_id = i.item_id
            AND e.op = i.save_id AND e.field = 'name' AND e.value <> '')
        ) ELSE \(newest()) END
        """
      } else {
        newest()
      }
    return """
      LEFT JOIN item_edits edit_\(field) ON edit_\(field).account_id = i.account_id
        AND edit_\(field).field = '\(field)' AND edit_\(field).op = \(winner)
      """
  }

  static func itemEditFields(_ row: Row) -> CurrentItemFields {
    .init(
      name: .init(value: row["edit_name"], changedAt: row["name_changed_at"]),
      memo: .init(value: row["edit_memo"], changedAt: row["memo_changed_at"]),
      feeling: .init(
        answer: (row["edit_feeling"] as String?).flatMap(FeelingAnswer.init(rawValue:)),
        changedAt: row["feeling_changed_at"], answeredAt: row["feeling_answered_at"]))
  }
}

/// Swift's string equality folds canonical equivalents. The stored text preserves code points.
func sameItemText(_ lhs: String?, _ rhs: String?) -> Bool {
  guard let lhs, let rhs else { return lhs == nil && rhs == nil }
  return lhs.utf8.elementsEqual(rhs.utf8)
}
