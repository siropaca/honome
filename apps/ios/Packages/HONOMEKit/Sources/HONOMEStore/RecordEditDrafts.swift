import Foundation
import GRDB
import HONOMEDomain

/// The fields and membership to freeze when opening a card.
public struct RecordItemEditContext: Codable, Equatable, Sendable {
  public let itemID: UUID
  public let mealID: UUID
  public let fields: CurrentItemFields
  public let pairOp: UUID?
  public let editItemID: UUID?

  // The group's selected values can hide newer edits on the original that receives the write.
  struct OriginalEditTimes: Codable, Equatable, Sendable {
    let name: Int64?
    let memo: Int64?
    let feeling: Int64?

  }

  let originalEditTimes: OriginalEditTimes?

  init(
    itemID: UUID, mealID: UUID, fields: CurrentItemFields, pairOp: UUID? = nil,
    editItemID: UUID? = nil, originalEditTimes: OriginalEditTimes? = nil
  ) {
    self.itemID = itemID
    self.mealID = mealID
    self.fields = fields
    self.pairOp = pairOp
    self.editItemID = editItemID
    self.originalEditTimes = originalEditTimes
  }
}

/// The card's starting snapshot and its latest committed input, before normalization.
public struct RecordEditDraftPayload: Codable, Equatable, Sendable {
  public enum Focus: String, Codable, Sendable { case name, memo }

  public let start: RecordItemEditContext
  public var name: String
  public var memo: String
  public private(set) var feelingAnswer: FeelingAnswer?
  public var feeling: Feeling? { feelingAnswer?.feeling }
  public private(set) var feelingAnsweredAt: Int64?
  public var focus: Focus?
  public var photo: RecordPickedPhoto?

  public var hasEdits: Bool {
    photo != nil
      || !name.utf8.elementsEqual((start.fields.name.value ?? "").utf8)
      || !memo.utf8.elementsEqual((start.fields.memo.value ?? "").utf8)
      || feelingAnswer != start.fields.feeling.answer
  }

  public func requiresName(whenUnattached: Bool) -> Bool {
    whenUnattached && photo?.isReady != true
  }

  /// The memo of the card. Blank space at the end of a stored memo is not shown, and is not an
  /// edit while the rest stays as it was.
  public var shownMemo: String {
    get {
      memo.utf8.elementsEqual((start.fields.memo.value ?? "").utf8)
        ? displayedMemo(memo) ?? "" : memo
    }
    set { memo = storedMemo(shown: newValue, start: start.fields.memo.value) }
  }

  public init(start: RecordItemEditContext) {
    self.start = start
    name = start.fields.name.value ?? ""
    memo = start.fields.memo.value ?? ""
    feelingAnswer = start.fields.feeling.answer
    feelingAnsweredAt = start.fields.feeling.answeredAt
  }

  /// Changes the answer and its timestamp together, including when clearing it.
  public mutating func setFeelingAnswer(_ answer: FeelingAnswer?, answeredAt: Int64) {
    feelingAnswer = answer
    feelingAnsweredAt = answeredAt
  }

  private enum CodingKeys: String, CodingKey {
    case start, name, memo
    case feelingAnswer = "feeling"
    case feelingAnsweredAt, focus, photo
  }
}

public struct RecordItemEditDraft: Equatable, Sendable {
  public let payload: RecordEditDraftPayload
  public let updatedAt: Int64
  public let revision: Int64

  fileprivate func resuming() -> Self {
    var input = payload
    input.photo = input.photo?.resuming()
    return .init(payload: input, updatedAt: updatedAt, revision: revision)
  }
}

public enum RecordItemEditDraftRead: Equatable, Sendable {
  case read(RecordItemEditDraft)
  case unreadable(itemID: String, revision: Int64)
}

typealias StoredItemEditDraft = StoredRecordDraft<RecordEditDraftPayload>

extension RecordStorage {
  /// Reads a fresh baseline, or throws when the item has been removed.
  public func itemEditContext(_ itemID: UUID) throws -> RecordItemEditContext {
    try access { store in
      try store.read { db, _ in
        guard let start = try store.itemEditContext(db, itemID: itemID) else {
          throw RecordEditError.itemGone
        }
        guard !store.hasUnderPhotoFeeling(itemID: start.itemID, editItemID: start.editItemID) else {
          throw RecordEditError.feelingInProgress
        }
        return start
      }
    }
  }

  /// Returns the edit slot revision, including after completion or discard.
  public func itemEditDraftRevision(_ itemID: UUID) throws -> Int64 {
    try readRecordRows { db, owner in
      try RecordStore.itemEditDraftRow(db, owner: owner, item: itemID.recordKey)?["revision"] ?? 0
    }
  }

  /// Reads a saved draft, including for an item that has been removed.
  public func itemEditDraft(_ itemID: UUID) throws -> RecordItemEditDraft? {
    try readRecordRows { db, owner in
      guard let row = try RecordStore.itemEditDraftRow(db, owner: owner, item: itemID.recordKey),
        (row["payload"] as Data?) != nil
      else { return nil }
      return try StoredItemEditDraft.read(row).resuming()
    }
  }

  /// Returns each saved draft or its identity and revision if it cannot be restored.
  public func itemEditDrafts() throws -> [RecordItemEditDraftRead] {
    try readRecordRows { db, owner in
      try Row.fetchAll(
        db,
        sql: """
          SELECT item_id, meal_id, payload, updated_at, revision FROM edit_drafts
          WHERE account_id = ? AND payload IS NOT NULL ORDER BY updated_at DESC, item_id
          """, arguments: [owner]
      ).map { row in
        if let draft = try? StoredItemEditDraft.read(row) { return .read(draft.resuming()) }
        return .unreadable(itemID: row["item_id"], revision: row["revision"])
      }
    }
  }

  /// Replaces the full input only if the caller still owns the expected revision.
  public func writeItemEditDraft(
    _ payload: RecordEditDraftPayload, expectedRevision: Int64, updatedAt: Int64
  ) throws -> Int64 {
    try writeItemEditDraft(
      payload, expectedRevision: expectedRevision, updatedAt: updatedAt, keep: true)
  }

  /// The editor keeps input changes, and clears its own existing slot when the changes are undone.
  public func updateItemEditDraft(
    _ payload: RecordEditDraftPayload, expectedRevision: Int64, updatedAt: Int64
  ) throws -> Int64 {
    try writeItemEditDraft(
      payload, expectedRevision: expectedRevision, updatedAt: updatedAt, keep: payload.hasEdits)
  }

  private func writeItemEditDraft(
    _ payload: RecordEditDraftPayload, expectedRevision: Int64, updatedAt: Int64, keep: Bool
  ) throws -> Int64 {
    let bytes = keep ? try JSONEncoder().encode(StoredItemEditDraft(payload: payload)) : nil
    let (revision, removedCopy) = try access { store in
      try store.write { db, owner in
        let item = payload.start.itemID.recordKey
        let row = try RecordStore.itemEditDraftRow(db, owner: owner, item: item)
        let current = try checkedDraftRevision(row, expected: expectedRevision)
        let active = row.flatMap { ($0["payload"] as Data?) == nil ? nil : $0 }
        guard let bytes else {
          guard let active else { return (current, false) }
          let next = try nextDraftCounter(current)
          let previous = try? StoredItemEditDraft.read(active)
          try store.invalidateItemEditDraft(db, item: item, revision: next, atMs: updatedAt)
          return (next, previous?.payload.photo != nil)
        }
        let previous = try active.map(StoredItemEditDraft.read)
        let next = try nextDraftCounter(current)
        guard
          try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ?)
                OR EXISTS (SELECT 1 FROM removed_items WHERE account_id = ? AND item_id = ?)
              """, arguments: [owner, item, owner, item]) == true
        else { throw RecordEditError.itemGone }
        try store.storeItemEditDraft(
          db, payload: payload, bytes: bytes, revision: next, atMs: updatedAt)
        let removed = previous?.payload.photo.map { $0.copyID != payload.photo?.copyID } ?? false
        return (next, removed)
      }
    }
    if removedCopy { try? pruneUnreferencedPickedPhotos() }
    return revision
  }

  /// Invalidates the current edit slot, even when there is no payload or it cannot be decoded.
  public func discardItemEditDraft(_ itemID: UUID, expectedRevision: Int64) throws {
    try discardItemEditDraft(itemKey: itemID.recordKey, expectedRevision: expectedRevision)
  }

  /// Discards a draft by the stored key returned for an unreadable row.
  public func discardItemEditDraft(itemKey: String, expectedRevision: Int64) throws {
    try access { store in
      try store.write { db, _ in
        let revision = try store.nextItemEditDraftRevision(
          db, item: itemKey, expected: expectedRevision, allowUnreadable: true)
        try store.invalidateItemEditDraft(
          db, item: itemKey, revision: revision, atMs: recordMilliseconds(.now))
      }
    }
    try? pruneUnreferencedPickedPhotos()
  }
}

extension StoredRecordDraft where Payload == RecordEditDraftPayload {
  static func read(_ row: Row) throws -> RecordItemEditDraft {
    let payload = try readPayload(row)
    guard payload.start.itemID.recordKey == (row["item_id"] as String),
      payload.start.mealID.recordKey == (row["meal_id"] as String?)
    else { throw RecordEditError.unreadableDraft }
    return .init(payload: payload, updatedAt: row["updated_at"], revision: row["revision"])
  }
}

extension RecordStore {
  fileprivate static func itemEditDraftRow(_ db: Database, owner: String, item: String) throws
    -> Row?
  {
    try Row.fetchOne(
      db,
      sql: """
        SELECT item_id, meal_id, payload, updated_at, revision FROM edit_drafts
        WHERE account_id = ? AND item_id = ?
        """, arguments: [owner, item])
  }

  func nextItemEditDraftRevision(
    _ db: Database, item: String, expected: Int64, allowUnreadable: Bool = false
  ) throws -> Int64 {
    let row = try Self.itemEditDraftRow(db, owner: owner, item: item)
    let current = try checkedDraftRevision(row, expected: expected)
    if !allowUnreadable, let row, (row["payload"] as Data?) != nil {
      _ = try StoredItemEditDraft.read(row)
    }
    return try nextDraftCounter(current)
  }

  func storeItemEditDraft(
    _ db: Database, payload: RecordEditDraftPayload, bytes: Data, revision: Int64, atMs: Int64
  ) throws {
    let order = try nextDraftUpdate(db, atMs: atMs)
    try db.execute(
      sql: """
        INSERT INTO edit_drafts (account_id, item_id, meal_id, updated_at, payload, revision)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, item_id) DO UPDATE SET
          meal_id = excluded.meal_id, updated_at = excluded.updated_at,
          payload = excluded.payload, revision = excluded.revision
        """,
      arguments: [
        owner, payload.start.itemID.recordKey, payload.start.mealID.recordKey,
        order, bytes, revision,
      ])
  }

  /// Imports opaque draft bytes only if the archived edit slot is newer than the active slot.
  func restoreItemEditDraft(_ db: Database, row: Row) throws {
    let item: String = try row.decode(forColumn: "item_id")
    let archivedTime: Int64? = try row.decode(forColumn: "updated_at")
    let archivedRevision: Int64 = try row.decode(forColumn: "revision")
    let meal: String? = try row.decode(forColumn: "meal_id")
    let payload: Data? = try row.decode(forColumn: "payload")
    guard (1..<Int64.max).contains(archivedRevision),
      (payload == nil && meal == nil) || (payload != nil && meal != nil && archivedTime != nil)
    else { return }
    let current = try Self.itemEditDraftRow(db, owner: owner, item: item)
    let currentTime: Int64? = current?["updated_at"]
    let currentRevision: Int64 = current?["revision"] ?? 0
    guard
      current == nil
        || (archivedTime ?? .min, archivedRevision) > (currentTime ?? .min, currentRevision)
    else { return }
    let revision = try nextDraftCounter(max(archivedRevision, currentRevision))
    try db.execute(
      sql: """
        INSERT INTO edit_drafts (account_id, item_id, meal_id, updated_at, payload, revision)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, item_id) DO UPDATE SET
          meal_id = excluded.meal_id, updated_at = excluded.updated_at,
          payload = excluded.payload, revision = excluded.revision
        """,
      arguments: [
        owner, item, meal, archivedTime, payload, revision,
      ])
  }

  /// Keeps the revision after closing so late writes cannot recreate the payload.
  func invalidateItemEditDraft(_ db: Database, item: String, revision: Int64, atMs: Int64) throws {
    let order = try nextDraftUpdate(db, atMs: atMs)
    try db.execute(
      sql: """
        INSERT INTO edit_drafts (account_id, item_id, revision, updated_at) VALUES (?, ?, ?, ?)
        ON CONFLICT (account_id, item_id) DO UPDATE SET
          meal_id = NULL, payload = NULL, revision = excluded.revision, updated_at = excluded.updated_at
        """, arguments: [owner, item, revision, order])
  }

}
