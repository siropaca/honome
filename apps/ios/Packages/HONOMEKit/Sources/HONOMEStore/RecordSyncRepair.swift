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
    guard let photo = candidate, photo.itemID == input.itemId, photo.saveID == input.saveId,
      photo.original.sha256 == input.sha256,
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
    return try access { store in
      try store.write { db, owner in
        try db.execute(
          sql: """
            INSERT INTO sync_state (account_id, decoder_version, missing_check_id) VALUES (?, ?, ?)
            ON CONFLICT (account_id) DO UPDATE SET missing_check_id = excluded.missing_check_id
            """, arguments: [owner, syncDecoderVersion, check.recordKey])
      }
      store.database.headRequests.missing.withLock { $0[store.owner] = .init(id: check) }
      return check
    }
  }

  /// Opens retention and replaces the first-upload set only after a complete, current check.
  @discardableResult
  package func finishSyncMissingPhotoCheck(
    _ check: UUID, epoch: String, pending: Set<String>? = nil
  ) throws -> Set<String> {
    try Task.checkCancellation()
    return try access { store in
      let arrived = try store.write { db, owner -> Set<String> in
        try store.requireMissingPhotoCheck(db, epoch: epoch, check: check)
        var arrived: Set<String> = []
        if let pending {
          guard pending.allSatisfy({ syncID($0) }) else { throw RecordSyncError.invalidReply }
          let proved = store.database.headRequests.missing.withLock { $0[owner]?.proved ?? [] }
          let keys = String(
            decoding: try JSONEncoder().encode(pending.subtracting(proved)), as: UTF8.self)
          arrived = try Set(
            String.fetchAll(
              db,
              sql: """
                SELECT photo_id FROM local_photos WHERE account_id = ? AND first_upload IS NOT NULL
                  AND photo_id NOT IN (SELECT value FROM json_each(?))
                """, arguments: [owner, keys]))
          try db.execute(
            sql: """
              WITH pending AS (SELECT value FROM json_each(?)),
              live AS (
                SELECT p.photo_id FROM item_photos p JOIN memberships m USING (account_id, item_id)
                WHERE p.account_id = ? AND p.photo_id IN pending
                  AND NOT EXISTS (SELECT 1 FROM removed_items r
                    WHERE r.account_id = p.account_id AND r.item_id = p.item_id)
              )
              UPDATE local_photos SET first_upload = CASE WHEN photo_id IN live
                THEN 'pending' ELSE NULL END
              WHERE account_id = ? AND ((first_upload IS NULL AND photo_id IN live)
                OR (first_upload IS NOT NULL AND photo_id NOT IN live))
              """, arguments: [keys, owner, owner])
        }
        try db.execute(
          sql: """
            UPDATE sync_state SET missing_checked_epoch = epoch, missing_check_id = NULL
            WHERE account_id = ?
            """, arguments: [owner])
        return arrived
      }
      store.database.headRequests.missing.withLock { $0[store.owner] = nil }
      try? store.pruneCaptureUploadProofs()
      return arrived
    }
  }

  /// Queues a missing original using the operation that first carried the photo.
  @discardableResult
  public func markSyncOriginalsMissing(_ ids: [String], atMs: Int64) async throws -> Set<String> {
    guard let epoch = try syncPosition().epoch else { return [] }
    return try await markSyncOriginalsMissing(ids, atMs: atMs, epoch: epoch, check: nil)
  }

  @discardableResult
  package func markSyncOriginalsMissing(
    _ ids: [String], atMs: Int64, epoch: String, check: UUID?
  ) async throws -> Set<String> {
    guard ids.allSatisfy({ syncID($0) }) else { throw RecordSyncError.invalidReply }
    var queued: Set<String> = []
    for id in ids {
      try Task.checkCancellation()
      let candidate = try access { store in
        try store.write { db, owner -> (photo: RecordSyncPhoto, version: Int64?, repair: Bool)? in
          try store.requireMissingPhotoCheck(db, epoch: epoch, check: check)
          guard !store.originalProvedDuringMissingCheck(id, check: check),
            let photo = try store.syncPhoto(db, id: id)
          else { return nil }
          try db.execute(
            sql: """
              UPDATE local_photos SET confirmed_epoch = NULL
              WHERE account_id = ? AND photo_id = ? AND confirmed_epoch IS NOT NULL
              """,
            arguments: [owner, id])
          let repair =
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (SELECT 1 FROM outbox
                  WHERE account_id = ? AND op = ? AND kind IN (\(PhotoRecord.kindsSQL)) AND repair = 1
                    AND receipt_epoch IS NULL)
                """, arguments: [owner, photo.saveID]) == true
          return (photo, try store.syncOriginalVersion(db, photo: id), repair)
        }
      }
      guard let candidate else { continue }
      if candidate.repair {
        queued.insert(id)
        continue
      }
      let photo = candidate.photo
      guard let file = try await verifiedSyncOriginal(photo) else { continue }
      try Task.checkCancellation()
      let prepared = try access { store in
        try store.write { db, owner in
          try store.requireMissingPhotoCheck(db, epoch: epoch, check: check)
          guard !store.originalProvedDuringMissingCheck(id, check: check),
            try store.syncPhoto(db, id: id) == photo,
            try store.syncOriginalVersion(db, photo: id) == candidate.version,
            let entry = try Row.fetchOne(
              db,
              sql: """
                SELECT kind, raw FROM inbox WHERE account_id = ? AND op = ?
                  AND kind IN (\(PhotoRecord.kindsSQL)) AND applied = 1
                """, arguments: [owner, photo.saveID]),
            let raw: Data = entry["raw"],
            let body = try? SyncRecordBody(
              kind: entry["kind"], op: photo.saveID, body: raw, owner: owner),
            body.photoRecord?.photo.photoId == id
          else { return false }
          // Restore backup eligibility before publishing the repair state.
          try? setSyncBackupExclusion(file, false)
          try db.execute(
            sql: """
              UPDATE local_photos SET needs_upload = 1, backup_excluded = 0,
                last_use = CASE WHEN needs_upload = 0 THEN ? ELSE last_use END
              WHERE account_id = ? AND photo_id = ?
              """, arguments: [atMs, owner, id])
          return try store.queueSyncOriginalRepair(db, body: body, raw: raw, atMs: atMs)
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
        try store.writeWithSaveFiles { db, owner, groups in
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
          let originalGroup = try store.receiveSyncRemoval(
            db, tombstone, confirmed: false, removals: &removed)
          groups = removed.saveGroups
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
              save: nil, meal: nil, atMs: atMs, items: [removal.itemID],
              saveGroup: originalGroup)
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

extension RecordStore {
  fileprivate func requireMissingPhotoCheck(_ db: Database, epoch: String, check: UUID?) throws {
    guard try syncPosition(db).epoch == epoch else { throw RecordSyncError.sessionChanged }
    if let check,
      try String.fetchOne(
        db, sql: "SELECT missing_check_id FROM sync_state WHERE account_id = ?",
        arguments: [owner]) != check.recordKey
    {
      throw RecordSyncError.sessionChanged
    }
  }

  fileprivate func originalProvedDuringMissingCheck(_ photo: String, check: UUID?) -> Bool {
    guard let check else { return false }
    return database.headRequests.missing.withLock {
      $0[owner]?.id == check && $0[owner]?.proved.contains(photo) == true
    }
  }
}
