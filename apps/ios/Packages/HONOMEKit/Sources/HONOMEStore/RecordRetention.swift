import Foundation
import GRDB

extension RecordStorage {
  /// Keeps originals displayed by the session's UI, including any expanded photo.
  /// Pass an empty set when dismissing the last view. Use the storage paired with RecordSync.
  public func setVisibleOriginals(_ photos: Set<UUID>) throws {
    visibleOriginals = Set(photos.map(\.recordKey))
    let at = recordMilliseconds(.now)
    let keys = visibleOriginals
    try write { db, owner in
      for key in keys {
        try db.execute(
          sql: "UPDATE local_photos SET last_use = ? WHERE account_id = ? AND photo_id = ?",
          arguments: [at, owner, key])
      }
    }
  }

  /// Releases only current, server-confirmed originals. Interrupted work is safe to repeat.
  @discardableResult
  public func trimConfirmedOriginals() async throws -> Int64 {
    try await trimConfirmedOriginals(budget: 1 << 30, reserve: 512 << 20)
  }

  /// Plans outside the destructive transaction, then reacquires authorization for each original.
  func trimConfirmedOriginals(
    budget: Int64, reserve: Int64, beforeRecheck: () async throws -> Void = {}
  ) async throws -> Int64 {
    let (candidates, bytes, available) = try access { store in
      let capacity = reserve > 0 ? try store.availableCaptureCapacity() : nil
      return try store.read { db, owner in
        let total =
          try Int64.fetchOne(
            db,
            sql: """
              SELECT coalesce(sum(p.byte_count), 0) FROM photos p JOIN local_photos l USING (account_id, photo_id)
              WHERE p.account_id = ? AND l.state = 'available' AND l.confirmed_epoch IS NOT NULL
              """, arguments: [owner]) ?? 0
        guard total > budget || capacity.map({ $0 < reserve }) == true,
          try store.retentionIsSafe(db)
        else { return ([String](), total, capacity) }
        let latest = try store.latestMealKey(db, through: .max)
        let keys = try String.fetchAll(
          db,
          sql: """
            SELECT l.photo_id FROM local_photos l
            WHERE l.account_id = ? AND l.state = 'available' AND l.confirmed_epoch IS NOT NULL
            ORDER BY EXISTS (SELECT 1 FROM item_photos p JOIN memberships m USING (account_id, item_id)
              WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id AND m.meal_id = ?),
              l.last_use, l.photo_id
            """, arguments: [owner, latest])
        return (keys, total, capacity)
      }
    }
    let target = max(bytes - budget, available.map { reserve - $0 } ?? 0)
    guard target > 0, !candidates.isEmpty else { return 0 }
    try await beforeRecheck()
    var released: Int64 = 0
    for id in candidates where released < target {
      try Task.checkCancellation()
      if !visibleOriginals.contains(id) {
        released += try access { try $0.releaseConfirmedOriginal(id) }
      }
      await Task.yield()
    }
    return released
  }
}

extension RecordStore {
  /// Blocks eviction during restore and while an unprojected body could still refer to any photo.
  func retentionIsSafe(_ db: Database) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM sync_state WHERE account_id = ?
          AND mode = 'normal' AND initial_done = 1 AND missing_checked_epoch = epoch)
        AND NOT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND applied = 0)
        AND NOT EXISTS (SELECT 1 FROM retained_changes WHERE account_id = ?)
        """, arguments: [owner, owner, owner]) == true
  }

  /// Rechecks current confirmation and all leases while holding the original-file lock.
  func releaseConfirmedOriginal(_ id: String) throws -> Int64 {
    guard try recoveryBatches().isEmpty,
      let photo = try read({ db, _ in try syncPhoto(db, id: id) })
    else { return 0 }
    let files = try syncOriginalPaths(photo)
    return try authenticatedWrite { db, _ in
      guard try retentionIsSafe(db) else { return 0 }
      try db.execute(
        sql: """
          UPDATE local_photos AS l SET state = 'evicted', path = NULL, hash_checked_at = NULL,
            backup_excluded = 0, publication_version = publication_version + 1
          WHERE l.account_id = ? AND l.photo_id = ? AND l.state = 'available' AND l.needs_upload = 0
            AND l.confirmed_epoch = (SELECT epoch FROM sync_state WHERE account_id = l.account_id)
            AND NOT EXISTS (SELECT 1 FROM drafts d
              WHERE d.account_id = l.account_id AND d.photo_id = l.photo_id)
            AND NOT EXISTS (SELECT 1 FROM transfers t
              WHERE t.account_id = l.account_id AND t.photo_id = l.photo_id)
            AND NOT EXISTS (SELECT 1 FROM roll_jobs r
              WHERE r.account_id = l.account_id AND r.photo_id = l.photo_id AND r.state = 'pending')
            AND NOT EXISTS (SELECT 1 FROM item_photos p JOIN outbox_items x USING (account_id, item_id)
              WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id)
            AND NOT EXISTS (SELECT 1 FROM outbox WHERE account_id = l.account_id AND save_id = ?)
          """, arguments: [owner, id, photo.saveID])
      guard db.changesCount == 1 else { return 0 }
      var released: Int64 = 0
      for file in files {
        guard let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
          continue
        }
        try DurableRecordFiles.remove(file)
        try DurableRecordFiles.syncDirectory(file.deletingLastPathComponent())
        released += Int64(bytes)
      }
      return released
    }
  }
}
