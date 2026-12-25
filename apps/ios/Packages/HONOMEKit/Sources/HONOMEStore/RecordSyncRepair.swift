import Foundation
import GRDB
import HONOMEAPI

extension RecordStorage {
  /// Checks the original locally and starts an upload lease before offering its file.
  public func beginSyncUpload(
    _ input: PhotosPrepareRequest, atMs: Int64
  ) async throws -> (RecordSyncPhotoWork, URL?)? {
    let candidate = try access { store in
      try store.read { db, _ in try store.syncPhoto(db, id: input.photoId) }
    }
    guard let photo = candidate, photo.original.sha256 == input.sha256,
      photo.original.byteCount == input.byteCount,
      photo.original.mediaType == input.mediaType.rawValue
    else { return nil }
    let file = try await verifiedSyncOriginal(photo)
    try Task.checkCancellation()
    return try access { store in
      let lease = try store.write { db, owner -> RecordSyncPhotoWork? in
        guard input.owner == owner, try store.syncPosition(db).epoch == input.epoch,
          try store.syncPhoto(db, id: input.photoId) == photo,
          try !store.isSyncRemoved(db, item: input.itemId)
        else { return nil }
        return try store.startSyncPhotoWork(
          db, photo: photo, epoch: input.epoch, atMs: atMs, upload: true)
      }
      return lease.map { ($0, file) }
    }
  }

  /// Verifies that a photo attempt remains current before starting its binary transfer.
  public func checkSyncPhotoWork(_ work: RecordSyncPhotoWork) throws {
    try access { store in try store.read { db, _ in try store.checkSyncPhotoWork(db, work: work) } }
  }

  /// Starts a refresh without invalidating any completed check for this epoch.
  package func beginSyncMissingPhotoCheck() throws -> UUID {
    try Task.checkCancellation()
    let check = UUID()
    try write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO sync_state (account_id, decoder_version, missing_check_id) VALUES (?, ?, ?)
          ON CONFLICT (account_id) DO UPDATE SET
            missing_check_id = excluded.missing_check_id
          """, arguments: [owner, syncDecoderVersion, check.recordKey])
    }
    return check
  }

  /// Opens retention only after the last page has been applied by the same live check.
  package func finishSyncMissingPhotoCheck(_ check: UUID, epoch: String) throws {
    try Task.checkCancellation()
    try write { db, owner in
      try db.execute(
        sql: """
          UPDATE sync_state SET missing_checked_epoch = epoch, missing_check_id = NULL
          WHERE account_id = ? AND epoch = ? AND missing_check_id = ?
          """, arguments: [owner, epoch, check.recordKey])
      guard db.changesCount == 1 else { throw RecordSyncError.sessionChanged }
    }
  }

  /// Queues a confirmed original for repair without minting another save or modifying its bytes.
  @discardableResult
  public func markSyncOriginalsMissing(_ ids: [String], atMs: Int64) async throws -> Set<String> {
    var queued: Set<String> = []
    let epoch = try syncPosition().epoch
    guard ids.allSatisfy({ syncID($0) }) else { throw RecordSyncError.invalidReply }
    for id in ids {
      try write { db, owner in
        try db.execute(
          sql:
            "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, id])
      }
      let candidate = try access { store in
        try store.read { db, _ in try store.syncPhoto(db, id: id) }
      }
      guard let photo = candidate, let file = try await verifiedSyncOriginal(photo) else {
        continue
      }
      try Task.checkCancellation()
      let prepared = try access { store in
        try store.write { db, owner in
          guard try store.syncPosition(db).epoch == epoch,
            try store.syncPhoto(db, id: id) == photo
          else { return false }
          guard
            let row = try Row.fetchOne(
              db,
              sql: """
                SELECT i.op, i.raw, p.item_id, m.meal_id FROM inbox i
                JOIN item_photos p ON p.account_id = i.account_id AND p.save_id = i.op
                JOIN memberships m ON m.account_id = p.account_id AND m.item_id = p.item_id
                WHERE i.account_id = ? AND i.kind = 'save' AND i.applied = 1 AND i.raw IS NOT NULL
                  AND p.photo_id = ? ORDER BY i.seq LIMIT 1
                """, arguments: [owner, id])
          else { return false }
          // Restore backup eligibility before publishing the repair state.
          try? setSyncBackupExclusion(file, false)
          let op: String = row["op"]
          let raw: Data = row["raw"]
          let present =
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND op = ?)
                """, arguments: [owner, op]) == true
          if !present {
            try store.enqueue(
              db, bytes: raw, op: op, kind: "save", save: op, meal: row["meal_id"], atMs: atMs,
              items: [row["item_id"]])
            try db.execute(
              sql: "UPDATE outbox SET repair = 1 WHERE account_id = ? AND op = ?",
              arguments: [owner, op])
          }
          try db.execute(
            sql: """
              UPDATE local_photos SET needs_upload = 1, backup_excluded = 0,
                last_use = CASE WHEN needs_upload = 0 THEN ? ELSE last_use END
              WHERE account_id = ? AND photo_id = ?
              """, arguments: [atMs, owner, id])
          return true
        }
      }
      if prepared { queued.insert(id) }
    }
    return queued
  }

  /// Stages recoverable deletion records before asking the server for an isolated account's history.
  public func stageSyncRecoveryRemovals(_ batch: RecordRecoveryBatch, atMs: Int64) throws {
    try access { store in
      let recovered = try store.recoveryRemovals(in: batch)
      for removal in recovered {
        var removed = SyncRemovals()
        try store.write { db, owner in
          let exists = try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (SELECT 1 FROM removed_items WHERE account_id = ? AND item_id = ?)
                OR EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND kind = 'voidRemove'
                    AND applied = 1 AND item_id = ?)
              """, arguments: [owner, removal.itemID, owner, removal.operationID, removal.itemID])
          guard exists == false, syncID(removal.itemID), syncID(removal.operationID) else { return }
          let value = RemoveRecordBody(
            owner: owner, op: removal.operationID, changedAt: recordDate(removal.removedAtMs),
            itemId: removal.itemID, removedAt: recordDate(removal.removedAtMs),
            photoId: removal.photoID)
          let bytes = try removal.raw ?? APICodec.encoder().encode(value)
          guard
            let read = try? SyncRecordBody(
              kind: "remove", op: removal.operationID, body: bytes, owner: owner),
            case .remove(let tombstone) = read, tombstone.itemId == removal.itemID
          else { return }
          try store.receiveSyncRemoval(db, tombstone, confirmed: false, removals: &removed)
          let alreadyQueued =
            try Bool.fetchOne(
              db,
              sql: "SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND op = ?)",
              arguments: [owner, removal.operationID]) == true
          if alreadyQueued {
            try db.execute(
              sql: "INSERT INTO outbox_items VALUES (?, ?, ?) ON CONFLICT DO NOTHING",
              arguments: [owner, removal.operationID, removal.itemID])
          } else {
            try store.enqueue(
              db, bytes: bytes, op: removal.operationID, kind: "remove",
              save: nil, meal: nil, atMs: atMs, items: [removal.itemID])
          }
        }
        for pair in removed.files {
          try? store.finishRemovedPhoto(item: pair.itemID, photo: pair.photoID)
        }
        for item in removed.items { notifyLocation(.cancelled(item)) }
      }
    }
  }
}
