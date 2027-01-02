import Foundation
import GRDB

public struct RecordPickDraft: Equatable, Sendable {
  public let payload: RecordPickDraftPayload
  public let revision: Int64
  public let updatedAt: Int64
}

public struct RecordPickDraftOpening: Equatable, Sendable {
  public let draft: RecordPickDraft?
  public let revision: Int64
}

typealias StoredPickDraft = StoredRecordDraft<RecordPickDraftPayload>

extension StoredRecordDraft where Payload == RecordPickDraftPayload {
  static func read(_ row: Row) throws -> RecordPickDraft {
    let payload = try readPayload(row)
    guard !payload.photos.isEmpty, payload.isValid, let updatedAt: Int64 = row["updated_at"] else {
      throw RecordEditError.unreadableDraft
    }
    return .init(payload: payload, revision: row["revision"], updatedAt: updatedAt)
  }
}

extension RecordStorage {
  /// Opens the owner's draft, including an add-to-meal draft entered from the plus menu.
  public func openPickDraft(addingTo mealID: UUID? = nil, expectedRevision: Int64? = nil) throws
    -> RecordPickDraftOpening
  {
    try access { store in
      try store.write { db, _ in
        let row = try store.pickDraftRow(db)
        let revision: Int64 = row?["revision"] ?? 0
        if let expectedRevision { _ = try checkedDraftRevision(row, expected: expectedRevision) }
        guard let row, (row["payload"] as Data?) != nil else {
          return .init(draft: nil, revision: revision)
        }
        guard let draft = try? StoredPickDraft.read(row) else {
          let next = try store.retirePickDraft(db, row: row, atMs: recordMilliseconds(.now))
          return .init(draft: nil, revision: next)
        }
        if let mealID, draft.payload.entry.meal?.mealID != mealID {
          throw RecordStoreError.draftBusy
        }
        let resumed = RecordPickDraft(
          payload: draft.payload.resuming(), revision: draft.revision, updatedAt: draft.updatedAt)
        return .init(draft: resumed, revision: revision)
      }
    }
  }

  /// Checkpoints a selection even if the user has entered no names or other changes.
  public func updatePickDraft(
    _ payload: RecordPickDraftPayload, expectedRevision: Int64, updatedAt: Int64
  ) throws -> Int64 {
    guard !payload.photos.isEmpty, payload.isValid else { throw RecordEditError.invalidEdit }
    let bytes = try JSONEncoder().encode(StoredPickDraft(payload: payload))
    let (revision, removedCopies) = try access { store in
      try store.write { db, _ in
        let row = try store.pickDraftRow(db)
        let current = try checkedDraftRevision(row, expected: expectedRevision)
        let next = try nextDraftCounter(current)
        var removedCopies = false
        if let row, (row["payload"] as Data?) != nil {
          if let existing = try? StoredPickDraft.read(row) {
            guard existing.payload.entry == payload.entry else { throw RecordStoreError.draftBusy }
            let remaining = Set(payload.photos.map(\.copyID))
            removedCopies = existing.payload.photos.contains { !remaining.contains($0.copyID) }
          } else {
            try store.archiveUnreadablePickDraft(db, row: row)
          }
        }
        let order = try store.nextDraftUpdate(db, atMs: updatedAt)
        try store.setPickDraft(db, bytes: bytes, revision: next, updatedAt: order)
        return (next, removedCopies)
      }
    }
    if removedCopies { try? pruneUnreferencedPickedPhotos() }
    return revision
  }

  /// Retires the expected revision so a late checkpoint cannot bring the draft back.
  @discardableResult
  public func discardPickDraft(expectedRevision: Int64) throws -> Int64 {
    let revision = try access { store in
      try store.write { db, _ in
        let row = try store.pickDraftRow(db)
        _ = try checkedDraftRevision(row, expected: expectedRevision)
        return try store.retirePickDraft(db, row: row, atMs: recordMilliseconds(.now))
      }
    }
    try? pruneUnreferencedPickedPhotos()
    return revision
  }
}

extension RecordStore {
  func pickDraftRow(_ db: Database) throws -> Row? {
    try Row.fetchOne(
      db, sql: "SELECT revision, updated_at, payload FROM pick_drafts WHERE account_id = ?",
      arguments: [owner])
  }

  fileprivate func retirePickDraft(_ db: Database, row: Row?, atMs: Int64) throws -> Int64 {
    if let row, (row["payload"] as Data?) != nil, (try? StoredPickDraft.read(row)) == nil {
      try archiveUnreadablePickDraft(db, row: row)
    }
    let current: Int64 = row?["revision"] ?? 0
    let next = try nextDraftCounter(current)
    let order = try nextDraftUpdate(db, atMs: atMs)
    try setPickDraft(db, bytes: nil, revision: next, updatedAt: order)
    return next
  }

  fileprivate func archiveUnreadablePickDraft(_ db: Database, row: Row) throws {
    let revision: Int64 = row["revision"]
    let updatedAt: Int64 = row["updated_at"]
    let payload: Data = row["payload"]
    try db.execute(
      sql:
        "INSERT INTO unreadable_drafts (account_id, revision, updated_at, payload) VALUES (?, ?, ?, ?)",
      arguments: [owner, revision, updatedAt, payload])
  }

  /// Tries newest archived input first, without replacing an active draft.
  func restoreUnreadablePickDraft(_ db: Database) throws {
    let current = try pickDraftRow(db)
    guard (current?["payload"] as Data?) == nil else { return }
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT revision, updated_at, payload FROM unreadable_drafts
        WHERE account_id = ? ORDER BY updated_at DESC, revision DESC
        """, arguments: [owner])
    while let row = try rows.next() {
      guard let draft = try? StoredPickDraft.read(row) else { continue }
      let currentRevision: Int64 = current?["revision"] ?? 0
      let next = try nextDraftCounter(max(currentRevision, draft.revision))
      try setPickDraft(db, bytes: row["payload"], revision: next, updatedAt: draft.updatedAt)
      try db.execute(
        sql: "DELETE FROM unreadable_drafts WHERE account_id = ? AND revision = ?",
        arguments: [owner, draft.revision])
      return
    }
  }

  fileprivate func setPickDraft(_ db: Database, bytes: Data?, revision: Int64, updatedAt: Int64)
    throws
  {
    try db.execute(
      sql: """
        INSERT INTO pick_drafts (account_id, revision, updated_at, payload) VALUES (?, ?, ?, ?)
        ON CONFLICT (account_id) DO UPDATE SET revision = excluded.revision,
          updated_at = excluded.updated_at, payload = excluded.payload
        """, arguments: [owner, revision, updatedAt, bytes])
  }
}
