import Foundation
import GRDB
import HONOMEAPI

extension RecordStorage {
  /// Keeps originals displayed by the session's UI, including any expanded photo.
  /// Pass an empty set when dismissing the last view. Use the storage paired with RecordSync.
  public func setVisibleOriginals(_ photos: Set<UUID>) throws {
    let next = Set(photos.map(\.recordKey))
    let keys = next.subtracting(visibleOriginals)
    visibleOriginals = next
    guard !keys.isEmpty else { return }
    let at = recordMilliseconds(.now)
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
    try await trimConfirmedOriginals(budget: localOriginalBudget, reserve: 512 << 20)
  }

  /// Plans outside the destructive transaction, then reacquires authorization for each original.
  package func trimConfirmedOriginals(
    budget: Int64, reserve: Int64, beforeRecheck: () async throws -> Void = {}
  ) async throws -> Int64 {
    let (candidates, target) = try retentionPlan(budget: budget, reserve: reserve)
    guard !candidates.isEmpty else { return 0 }
    try await beforeRecheck()
    var released: Int64 = 0
    for candidate in candidates where released < target {
      try Task.checkCancellation()
      // Keep the order until an older original has had its first verification attempt.
      guard candidate.confirmed else {
        if candidate.failed { continue }
        break
      }
      if !visibleOriginals.contains(candidate.id), let photoID = UUID(uuidString: candidate.id) {
        _ = try? await recordPreviewURL(photoID: photoID)
        guard !visibleOriginals.contains(candidate.id) else { continue }
        released += try access { try $0.releaseConfirmedOriginal(candidate.id) }
      }
      await Task.yield()
    }
    return released
  }

  /// Selects only older originals that would have to be released to reach the space target.
  package func retentionChecks(
    budget: Int64, reserve: Int64, limit: Int, waiting: Set<String>
  ) throws -> [RecordSyncPhoto] {
    guard limit > 0 else { return [] }
    let (candidates, target) = try retentionPlan(budget: budget, reserve: reserve)
    return try access { store in
      guard try store.recoveryBatches().isEmpty else { return [] }
      return try store.read { db, _ in
        var covered: Int64 = 0
        var checks: [RecordSyncPhoto] = []
        for candidate in candidates where candidate.confirmed || !candidate.failed {
          guard covered < target, checks.count < limit else { break }
          covered += candidate.bytes
          if !candidate.confirmed, !waiting.contains(candidate.id),
            let photo = try store.syncPhoto(db, id: candidate.id)
          {
            checks.append(photo)
          }
        }
        // Give new candidates a turn even when several earlier failures are due again.
        if covered < target {
          for candidate in candidates where candidate.failed && !candidate.confirmed {
            guard checks.count < limit else { break }
            if !waiting.contains(candidate.id),
              let photo = try store.syncPhoto(db, id: candidate.id)
            {
              checks.append(photo)
            }
          }
        }
        return checks
      }
    }
  }

  private struct RetentionCandidate {
    let id: String
    let bytes: Int64
    let confirmed: Bool
    let failed: Bool
  }

  /// Estimates how much to free and orders eligible files with the newest meal last.
  private func retentionPlan(budget: Int64, reserve: Int64) throws -> ([RetentionCandidate], Int64)
  {
    try access { store in
      let capacity = reserve > 0 ? try store.availableCaptureCapacity() : nil
      return try store.read { db, owner in
        guard try store.retentionIsSafe(db) else { return ([], 0) }
        let bytes =
          try Int64.fetchOne(
            db,
            sql: """
              SELECT coalesce(sum(p.byte_count), 0) FROM photos p JOIN local_photos l USING (account_id, photo_id)
              WHERE p.account_id = ? AND l.state = 'available' AND l.needs_upload = 0
              """, arguments: [owner]) ?? 0
        let target = max(bytes - budget, capacity.map { reserve - $0 } ?? 0)
        guard target > 0 else { return ([], 0) }
        let latest = try store.latestMealKey(db, through: .max)
        let candidates = try Row.fetchAll(
          db,
          sql: """
            SELECT l.photo_id, p.byte_count, coalesce(l.confirmed_epoch = s.epoch, 0) AS confirmed,
              coalesce(l.retention_failed_epoch = s.epoch, 0) AS failed
            FROM local_photos l JOIN photos p USING (account_id, photo_id)
            JOIN sync_state s USING (account_id)
            WHERE l.account_id = ? AND \(RecordStore.retentionEligible)
            AND EXISTS (SELECT 1 FROM item_photos live WHERE live.account_id = l.account_id
              AND live.photo_id = l.photo_id AND NOT EXISTS (SELECT 1 FROM removed_items r
                WHERE r.account_id = live.account_id AND r.item_id = live.item_id))
            ORDER BY EXISTS (
              SELECT 1 FROM item_photos link JOIN record_memberships m USING (account_id, item_id)
              JOIN record_memberships lead ON lead.account_id = m.account_id AND lead.item_id = m.lead_id
              WHERE link.account_id = l.account_id AND link.photo_id = l.photo_id AND lead.meal_id = ?),
              l.last_use, l.photo_id
            """, arguments: [owner, latest]
        ).compactMap { row -> RetentionCandidate? in
          let id: String = row["photo_id"]
          guard !visibleOriginals.contains(id) else { return nil }
          return .init(
            id: id, bytes: row["byte_count"], confirmed: row["confirmed"], failed: row["failed"])
        }
        return (candidates, target)
      }
    }
  }

  /// Reuses the durable transfer lease so a removal, save change or reset invalidates a probe.
  package func beginRetentionCheck(_ photo: RecordSyncPhoto, epoch: String, atMs: Int64) throws
    -> RecordSyncPhotoWork?
  {
    guard !visibleOriginals.contains(photo.id) else { return nil }
    return try access { store in
      guard try store.recoveryBatches().isEmpty else { return nil }
      return try store.write { db, owner in
        guard try store.retentionIsSafe(db), try store.syncPosition(db).epoch == epoch,
          try store.syncPhoto(db, id: photo.id) == photo,
          try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (SELECT 1 FROM local_photos l WHERE l.account_id = ? AND l.photo_id = ?
                AND l.confirmed_epoch IS NOT ? AND \(RecordStore.retentionEligible))
              """, arguments: [owner, photo.id, epoch]) == true
        else { return nil }
        return try store.startSyncPhotoWork(
          db, photo: photo, epoch: epoch, atMs: atMs, upload: true)
      }
    }
  }

  /// Remembers a failed verification without granting this original permission to be released.
  package func noteRetentionFailure(_ work: RecordSyncPhotoWork) throws {
    try access { store in
      try store.write { db, owner in
        try store.checkSyncPhotoWork(db, work: work)
        guard try store.syncPhoto(db, id: work.photo.id) == work.photo else { return }
        try db.execute(
          sql:
            "UPDATE local_photos SET retention_failed_epoch = ? WHERE account_id = ? AND photo_id = ?",
          arguments: [work.epoch, owner, work.photo.id])
      }
    }
  }

  /// Records a fresh proof only for the same association and generation.
  package func acceptRetentionProof(_ work: RecordSyncPhotoWork) throws {
    try access { store in
      try store.write { db, owner in
        try store.checkSyncPhotoWork(db, work: work)
        guard try store.retentionIsSafe(db),
          try store.syncPhoto(db, id: work.photo.id) == work.photo
        else { return }
        try db.execute(
          sql: """
            UPDATE local_photos SET confirmed_epoch = ?, retention_failed_epoch = NULL
            WHERE account_id = ? AND photo_id = ? AND state = 'available' AND needs_upload = 0
            """, arguments: [work.epoch, owner, work.photo.id])
      }
    }
  }
}

extension RecordStore {
  /// Shared editable-state checks for selection, probe registration and final release.
  static let retentionEligible = """
    l.state = 'available' AND l.needs_upload = 0
    AND NOT EXISTS (SELECT 1 FROM drafts d
      WHERE d.account_id = l.account_id AND d.photo_id = l.photo_id)
    AND NOT EXISTS (SELECT 1 FROM transfers t
      WHERE t.account_id = l.account_id AND t.photo_id = l.photo_id)
    AND NOT EXISTS (SELECT 1 FROM roll_jobs r
      WHERE r.account_id = l.account_id AND r.photo_id = l.photo_id AND r.state = 'pending')
    AND NOT EXISTS (SELECT 1 FROM item_photos p JOIN outbox_items x USING (account_id, item_id)
      WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id)
    AND NOT EXISTS (SELECT 1 FROM item_photos p JOIN outbox o
      ON o.account_id = p.account_id AND o.save_id = p.save_id
      WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id)
    """

  /// Blocks eviction during restore and while an unprojected body could still refer to any photo.
  func retentionIsSafe(_ db: Database) throws -> Bool {
    guard !database.headRequests.owners.withLock({ $0.values.contains(owner) }) else {
      return false
    }
    return try Bool.fetchOne(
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
      let photo = try read({ db, _ in try syncPhoto(db, id: id) }),
      let photoID = UUID(uuidString: id),
      RecordImageFile(previewURL(photoID))?.isPreview(.local) == true
    else { return 0 }
    let files = try syncOriginalPaths(photo)
    return try authenticatedWrite { db, _ in
      guard try retentionIsSafe(db) else { return 0 }
      try db.execute(
        sql: """
          UPDATE local_photos AS l SET state = 'evicted', path = NULL, hash_checked_at = NULL,
            backup_excluded = 0, publication_version = publication_version + 1
          WHERE l.account_id = ? AND l.photo_id = ?
            AND l.confirmed_epoch = (SELECT epoch FROM sync_state WHERE account_id = l.account_id)
            AND \(Self.retentionEligible)
          """, arguments: [owner, id])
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
