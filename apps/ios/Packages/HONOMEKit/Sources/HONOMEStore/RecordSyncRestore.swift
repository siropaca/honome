import Foundation
import GRDB
import HONOMEAPI

extension RecordStorage {
  /// Addresses the specific suppressed entry by its original cursor and anchor.
  public func nextSyncCorrectionRead() throws -> RecordsChangesRequest? {
    try access { store in
      try store.read { db, owner in
        guard let epoch = try store.syncPosition(db).epoch,
          let seq = try Int.fetchOne(
            db,
            sql: """
              SELECT min(i.seq) FROM inbox i WHERE i.account_id = ? AND i.restore_requested = 1
                AND (i.redacted_shop_id IS NULL OR EXISTS (
                  SELECT 1 FROM shops s WHERE s.account_id = i.account_id
                    AND s.shop_id = i.redacted_shop_id AND s.lat IS NULL))
              """,
            arguments: [owner])
        else { return nil }
        let anchor = try String.fetchOne(
          db, sql: "SELECT op FROM inbox WHERE account_id = ? AND seq = ?",
          arguments: [owner, seq - 1])
        guard seq == 1 || anchor != nil else { throw RecordSyncError.invalidPage }
        return .init(owner: owner, epoch: epoch, after: seq - 1, anchor: anchor, through: seq)
      }
    }
  }

  /// Reapplies a previously suppressed entry without moving the stream cursor.
  public func applySyncCorrectionRead(
    _ page: RecordsChangesResponse, request: RecordsChangesRequest
  )
    throws
  {
    try access { store in
      let removed = try store.writeWithSaveFiles { db, _, groups in
        let removed = try store.applySyncCorrectionRead(db, page: page, request: request)
        groups = removed.saveGroups
        return removed
      }
      for pair in removed.files {
        try? store.finishRemovedPhoto(item: pair.itemID, photo: pair.photoID)
      }
      for item in removed.items { notifyLocation(.cancelled(item)) }
    }
  }

  package func syncNeedsEditRecomparison() throws -> Bool {
    try access { store in
      try store.read { db, _ in try store.syncNeedsEditRecomparison(db) }
    }
  }

  /// Combines missing-item rechecks after a drain, without stopping unrelated operations.
  package func recompareMissingEditSaves() throws -> Bool {
    try access { store in
      try store.write { db, _ in
        let position = try store.syncPosition(db)
        guard position.mode != .compare, let epoch = position.epoch,
          try store.syncNeedsEditRecomparison(db)
        else { return false }
        try store.resetSync(db, epoch: epoch)
        return true
      }
    }
  }

  /// Marks a fully read head and exposes only the missing operations when comparison ends.
  public func finishSyncRead(through: Int, atMs: Int64) async throws {
    try access { store in
      try store.write { db, _ in
        let position = try store.syncPosition(db)
        guard position.cursor == through else { throw RecordSyncError.invalidPage }
        if position.mode == .compare {
          guard try !store.hasDueSyncRemovals(db, atMs: atMs) else {
            throw RecordSyncError.missingDependency
          }
        }
        try store.restoreRetainedSyncRecords(db, atMs: atMs)
        if position.mode == .compare {
          try store.activateSyncReplay(db, atMs: atMs)
        }
        if position.mode == .replay {
          try db.execute(
            sql: """
              UPDATE sync_state SET mode = 'normal' WHERE account_id = ?
              AND NOT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND replay_order IS NOT NULL)
              """, arguments: [store.owner, store.owner])
        }
        try db.execute(
          sql: "UPDATE sync_state SET initial_done = 1 WHERE account_id = ?",
          arguments: [store.owner])
      }
    }
    try await retrySyncBackupExclusions()
  }
}

extension RecordStore {
  /// Verifies the original stream identity and applies the body only to a live item or used shop.
  func applySyncCorrectionRead(
    _ db: Database, page: RecordsChangesResponse, request: RecordsChangesRequest
  ) throws -> SyncRemovals {
    let position = try syncPosition(db)
    guard position.epoch == request.epoch else { throw RecordSyncError.sessionChanged }
    guard page.epoch == request.epoch else { throw RecordSyncError.reset(page.epoch) }
    guard page.owner == owner, request.owner == owner, page.entries.count == 1, !page.more,
      let entry = page.entries.first, entry.seq == request.through,
      page.high >= entry.seq, page.high <= syncMaxNumber, Self.validSyncEnvelope(entry)
    else { throw RecordSyncError.invalidPage }
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT op, kind, digest, suppressed_item_id, redacted_shop_id FROM inbox
          WHERE account_id = ? AND seq = ? AND restore_requested = 1
          """, arguments: [owner, entry.seq])
    else { return .init() }
    let kind: String = row["kind"]
    let digest: String? = row["digest"]
    let erasedRoll = kind == "roll" && digest == nil
    guard entry.op == row["op"] as String,
      entry.kind == "purged" || (entry.kind == kind && (erasedRoll || entry.digest == digest))
    else { throw RecordSyncError.invalidPage }
    let item: String? = row["suppressed_item_id"]
    let shop: String? = row["redacted_shop_id"]
    let stillNeeded: Bool
    if let item {
      stillNeeded = try !isSyncRemoved(db, item: item)
    } else if let shop {
      stillNeeded = try hasLiveSyncShopReference(db, shop: shop)
    } else {
      throw RecordSyncError.invalidPage
    }
    guard stillNeeded else {
      try db.execute(
        sql: "UPDATE inbox SET restore_requested = 0 WHERE account_id = ? AND seq = ?",
        arguments: [owner, entry.seq])
      return .init()
    }
    if erasedRoll, entry.kind == "roll", let item {
      try validateCorrectedRoll(db, entry: entry, item: item)
    }
    try db.execute(
      sql: """
        UPDATE inbox SET kind = ?, raw = ?, digest = ?, applied = 0, reason = NULL,
          suppressed_item_id = NULL, redacted_shop_id = NULL, restore_requested = 0
        WHERE account_id = ? AND seq = ?
        """,
      arguments: [entry.kind, entry.body.map { Data($0.utf8) }, entry.digest, owner, entry.seq])
    return try applySyncInbox(db, retryUnreadable: false)
  }

  /// Checks the refetched checksum and binds a redacted receipt to the restored item's exact save.
  private func validateCorrectedRoll(_ db: Database, entry: ReceivedRecord, item: String) throws {
    guard let raw = entry.body.map({ Data($0.utf8) }), OriginalPhoto.digest(raw) == entry.digest,
      let decoded = try? SyncRecordBody(kind: entry.kind, op: entry.op, body: raw, owner: owner),
      case .roll(let value) = decoded,
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM item_photos
            WHERE account_id = ? AND item_id = ? AND photo_id = ? AND save_id = ?)
          """, arguments: [owner, item, value.photoId, value.saveId]) == true
    else { throw RecordSyncError.invalidPage }
  }

  func syncNeedsEditRecomparison(_ db: Database) throws -> Bool {
    try Bool.fetchOne(
      db, sql: "SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND edit_recheck = 1)",
      arguments: [owner]) == true
  }

  /// Freezes former confirmations ahead of older replay work and leaves unsent operations intact.
  func resetSync(_ db: Database, epoch: String) throws {
    guard syncID(epoch, version: 4) else { throw RecordSyncError.invalidReply }
    let previous = try syncPosition(db)
    try ensureSyncState(db, epoch: epoch)
    if previous.epoch != epoch {
      try db.execute(
        sql: "UPDATE meal_questions SET dirty = 1 WHERE account_id = ? AND dirty = 0",
        arguments: [owner])
    }
    try freezeRedactedSyncPlaces(db)
    // Confirmations from the current server rank before any remaining previous-generation work.
    let ranked = try String.fetchAll(
      db,
      sql: """
        SELECT op FROM outbox WHERE account_id = ? AND replay_order IS NOT NULL
        AND (receipt_epoch IS NULL OR receipt_epoch <> ?) ORDER BY replay_order
        """, arguments: [owner, previous.epoch])
    let receipts = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, raw, digest, reason, applied, seq, removal_meal_id FROM inbox WHERE account_id = ?
        UNION ALL
        SELECT o.op, o.kind, o.body, NULL, NULL, 1, o.accepted_seq, o.meal_id FROM outbox o
        WHERE o.account_id = ? AND o.receipt_epoch = ? AND o.accepted_seq IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM inbox i WHERE i.account_id = o.account_id AND i.op = o.op)
        ORDER BY seq
        """, arguments: [owner, owner, previous.epoch])
    var order = 0
    var confirmed: Set<String> = []
    for row in receipts {
      let op: String = row["op"]
      let kind: String = row["kind"]
      if kind == "purged" || kind == "voidRemove" {
        if kind == "purged",
          try hasLiveWrittenSave(db, op: op) || hasUnconfirmedWrittenPair(db, place: op)
        {
          continue
        }
        try db.execute(
          sql: "DELETE FROM outbox WHERE account_id = ? AND op = ?", arguments: [owner, op])
        continue
      }
      guard let raw: Data = row["raw"] else { continue }
      let seq: Int = row["seq"]
      let body = try? SyncRecordBody(kind: kind, op: op, body: raw, owner: owner)
      let applied: Bool = row["applied"]
      let digest: String? = row["digest"]
      let matchesProjectionDigest =
        !["edit", "mealMemo", "arrange", "write", "locate", "pick", "attach"].contains(kind)
        || digest == nil
        || OriginalPhoto.digest(raw) == digest
      guard applied, matchesProjectionDigest, let body else {
        try db.execute(
          sql: """
            INSERT INTO retained_changes VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT (account_id, op) DO NOTHING
            """,
          arguments: [
            owner, op, kind, raw, digest, (row["reason"] as String?) ?? "dependency",
          ])
        continue
      }
      if case .remove(let removal) = body {
        let active = try String.fetchOne(
          db, sql: "SELECT op FROM removed_items WHERE account_id = ? AND item_id = ?",
          arguments: [owner, removal.itemId])
        guard active == op else { continue }
      } else if let item = body.directItem, try isSyncRemoved(db, item: item) {
        continue
      }
      let meal =
        try syncReplayMeal(db, body: body) ?? (kind == "remove" ? row["removal_meal_id"] : nil)
      let time = recordMilliseconds(.now)
      order += 1
      confirmed.insert(op)
      try db.execute(
        sql: """
          INSERT INTO outbox (account_id, op, kind, save_id, meal_id, body, enqueued_at,
            attempts, next_at, build, accepted_seq, replay_order)
          VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?)
          ON CONFLICT (account_id, op) DO UPDATE SET
            accepted_seq = excluded.accepted_seq, replay_order = excluded.replay_order
          WHERE outbox.body = excluded.body
          """,
        arguments: [
          owner, op, kind, body.saveID, meal, raw, time, time,
          build?.number ?? 1, seq, order,
        ])
      if let item = body.directItem {
        try db.execute(
          sql: "INSERT INTO outbox_items VALUES (?, ?, ?) ON CONFLICT DO NOTHING",
          arguments: [owner, op, item])
      }
    }
    for op in ranked where !confirmed.contains(op) {
      order += 1
      try db.execute(
        sql: "UPDATE outbox SET replay_order = ? WHERE account_id = ? AND op = ?",
        arguments: [order, owner, op])
    }
    for table in ["inbox", "transfers"] {
      try db.execute(sql: "DELETE FROM \(table) WHERE account_id = ?", arguments: [owner])
    }
    try db.execute(
      sql: "UPDATE place_decisions SET seq = NULL WHERE account_id = ?", arguments: [owner])
    try db.execute(
      sql: """
        UPDATE outbox SET receipt_epoch = NULL,
          edit_recheck = CASE WHEN edit_recheck = 1 THEN 2 ELSE edit_recheck END,
          next_at = CASE WHEN kind NOT IN ('edit', 'mealMemo') AND replay_order IS NOT NULL
            AND repair = 0
            AND coalesce(last_code, '') <> 'retryAfter'
            THEN 0 ELSE next_at END
        WHERE account_id = ?
        """, arguments: [owner])
    try db.execute(
      sql: """
        UPDATE sync_state SET epoch = ?, cursor = 0, anchor = NULL, mode = 'compare',
          missing_check_id = NULL, missing_checked_epoch = NULL
        WHERE account_id = ?
        """, arguments: [epoch, owner])
    try rebuildArrangedItems(db)
  }

  /// Gets the stable meal identity from the original body or the live record it names.
  private func syncReplayMeal(_ db: Database, body: SyncRecordBody) throws -> String? {
    if let meal = body.creationMealID { return meal }
    switch body {
    case .place(let place): return place.decision.mealId
    case .mealMemo(let memo): return memo.mealId
    case .arrange(let operation, _): return operation.replayMeal
    case .edit, .attach:
      guard let item = body.directItem else { return nil }
      return try liveItemSavedMeal(db, item: item)
    case .locate(let locate):
      return try String.fetchOne(
        db,
        sql: "SELECT meal_id FROM memberships WHERE account_id = ? AND item_id = ? AND save_id = ?",
        arguments: [owner, locate.itemId, locate.saveId])
    default: return nil
    }
  }

  /// Build 1015 saved the edit fields but ignored pairOp in its retained wire body.
  func restoreLegacyPairEdits(_ db: Database) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT e.op, coalesce(i.raw, o.body) AS raw, i.digest
        FROM (SELECT DISTINCT op FROM item_edits WHERE account_id = ? AND pair_op IS NULL) e
        LEFT JOIN inbox i ON i.account_id = ? AND i.op = e.op AND i.kind = 'edit' AND i.applied = 1
        LEFT JOIN outbox o ON o.account_id = ? AND o.op = e.op AND o.kind = 'edit'
        WHERE i.raw IS NOT NULL OR o.body IS NOT NULL
        """, arguments: [owner, owner, owner])
    for row in rows {
      let op: String = row["op"]
      let raw: Data = row["raw"]
      let digest: String? = row["digest"]
      guard digest == nil || OriginalPhoto.digest(raw) == digest,
        let body = try? SyncRecordBody(kind: "edit", op: op, body: raw, owner: owner),
        case .edit(let edit) = body, edit.pairOp != nil
      else { continue }
      do {
        try projectItemEdit(db, edit)
      } catch RecordSyncError.invalidBody {
        // Leave a conflicting projection and its original bytes available for recovery.
        continue
      }
    }
  }

  /// Replays older decoder holds only after comparing the current generation.
  func restoreRetainedSyncRecords(_ db: Database, atMs: Int64) throws {
    try restoreRetainedItemRecords(db, atMs: atMs)
    try restoreRetainedArrangements(db, atMs: atMs)
    try restoreRetainedMealMemos(db, atMs: atMs)
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT op, raw, digest FROM retained_changes WHERE account_id = ?
          AND kind = 'edit' AND reason IN ('dependency', 'unknown_kind') ORDER BY op
        """, arguments: [owner])
    for row in rows {
      let op: String = row["op"]
      let raw: Data = row["raw"]
      guard let digest: String = row["digest"], OriginalPhoto.digest(raw) == digest,
        let body = try? SyncRecordBody(kind: "edit", op: op, body: raw, owner: owner),
        case .edit(let edit) = body
      else { continue }
      if try isSyncRemoved(db, item: edit.itemId) {
        try purgeRemovedInbox(db, item: edit.itemId, photos: [])
        continue
      }
      guard let meal = try syncReplayMeal(db, body: body) else { continue }
      let received = try Row.fetchOne(
        db, sql: "SELECT raw, kind, applied FROM inbox WHERE account_id = ? AND op = ?",
        arguments: [owner, op])
      if let received {
        guard (received["kind"] as String) == "edit",
          (received["raw"] as Data?) == raw, received["applied"] as Bool
        else { continue }
      } else {
        if let queued = try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [owner, op])
        {
          guard queued == raw else { continue }
        } else {
          try enqueue(
            db, bytes: raw, op: op, kind: "edit", save: nil, meal: meal,
            atMs: atMs, items: [edit.itemId])
        }
        try projectItemEdit(db, edit)
      }
      try db.execute(
        sql: "DELETE FROM retained_changes WHERE account_id = ? AND op = ?",
        arguments: [owner, op])
    }
  }

  /// Restores the original creation before operations that could not apply without its item.
  private func restoreRetainedItemRecords(_ db: Database, atMs: Int64) throws {
    let version = try Int.fetchOne(
      db, sql: "SELECT decoder_version FROM sync_state WHERE account_id = ?", arguments: [owner])
    guard let version, version >= writtenRecordDecoderVersion else { return }
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, raw, digest FROM retained_changes WHERE account_id = ?
          AND ((kind IN ('write', 'pick', 'attach') AND reason IN ('unknown_kind', 'dependency'))
            OR (kind = 'locate' AND reason = 'dependency'))
        ORDER BY CASE WHEN kind IN (\(Self.itemCreationKindsSQL)) THEN 0 ELSE 1 END, op
        """, arguments: [owner])
    for row in rows {
      let op: String = row["op"]
      let kind: String = row["kind"]
      let raw: Data = row["raw"]
      if (kind == "pick" || kind == "attach") && version < selectedPhotoDecoderVersion {
        continue
      }
      guard OriginalPhoto.digest(raw) == (row["digest"] as String?),
        let body = try? SyncRecordBody(kind: kind, op: op, body: raw, owner: owner),
        let item = body.directItem, let save = body.saveID
      else { continue }
      if try isSyncRemoved(db, item: item) {
        try purgeRemovedInbox(db, item: item, photos: [])
        try dropRetainedRemovedDependencies(db, item: item)
        try deleteRetainedSyncRecord(db, op: op)
        continue
      }
      if case .locate = body, try !hasLiveWrittenSave(db, op: save) { continue }
      let current =
        try Bool.fetchOne(
          db, sql: "SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ?)",
          arguments: [owner, op]) == true
      if !current {
        guard let meal = try syncReplayMeal(db, body: body) else { continue }
        if case .locate = body,
          try hasTerminalSyncLocation(db, item: item, save: save, otherThan: op)
        {
          try deleteRetainedSyncRecord(db, op: op)
          continue
        }
        do {
          try db.inSavepoint {
            let queued = try Data.fetchOne(
              db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
              arguments: [owner, op])
            guard queued == nil || queued == raw,
              try restorePairedSyncPlace(
                db, pair: body.pairedPlaceID, save: save, meal: meal, item: item, atMs: atMs)
            else { return .rollback }
            switch body {
            case .write(let write, let name):
              try receiveSyncWrite(db, write, name: name, atMs: atMs)
            case .pick(let pick):
              try receiveSyncPick(db, pick, atMs: atMs)
            case .attach(let attach):
              try receiveSyncAttach(db, attach, seq: nil)
            case .locate(let locate):
              try receiveSyncLocation(db, locate)
              try reconcileSplitLocations(db, save: save, atMs: atMs)
            default:
              return .rollback
            }
            if queued == nil {
              try enqueue(
                db, bytes: raw, op: op, kind: kind, save: save, meal: meal, atMs: atMs,
                items: [item])
            }
            try deleteRetainedSyncRecord(db, op: op)
            return .commit
          }
        } catch RecordSyncError.invalidBody {
          // A conflicting projection cannot replace the retained original.
          continue
        }
      } else {
        try deleteRetainedSyncRecord(db, op: op)
      }
    }
  }

  /// A location already accepted in this generation supersedes an older measurement.
  private func hasTerminalSyncLocation(
    _ db: Database, item: String, save: String, otherThan op: String
  ) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM item_locations l JOIN inbox i USING (account_id, op)
          WHERE l.account_id = ? AND l.item_id = ? AND l.save_id = ? AND l.op <> ?
            AND l.state <> 'pending' AND i.applied = 1 AND i.raw IS NOT NULL)
        """, arguments: [owner, item, save, op]) == true
  }

  private func deleteRetainedSyncRecord(_ db: Database, op: String) throws {
    try db.execute(
      sql: "DELETE FROM retained_changes WHERE account_id = ? AND op = ?", arguments: [owner, op])
  }

  /// Replays a validated 1015 hold when the replacement stream no longer contains it.
  private func restoreRetainedArrangements(_ db: Database, atMs: Int64) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT r.op, r.raw, r.digest, o.body AS queued
        FROM retained_changes r LEFT JOIN outbox o USING (account_id, op)
        WHERE r.account_id = ? AND r.kind = 'arrange' AND r.reason = 'unknown_kind'
          AND NOT EXISTS (SELECT 1 FROM inbox i WHERE i.account_id = r.account_id AND i.op = r.op)
        ORDER BY r.op
        """, arguments: [owner])
    for row in rows {
      let op: String = row["op"]
      let raw: Data = row["raw"]
      let queued: Data? = row["queued"]
      guard queued == nil || queued == raw,
        OriginalPhoto.digest(raw) == (row["digest"] as String?),
        let body = try? SyncRecordBody(kind: "arrange", op: op, body: raw, owner: owner),
        case .arrange(let operation, _) = body
      else { continue }
      do {
        try projectArrangement(db, operation: operation, raw: raw, madeHere: false)
      } catch RecordSyncError.invalidBody {
        continue
      }
      if queued == nil {
        try enqueue(
          db, bytes: raw, op: op, kind: "arrange", save: nil, meal: operation.replayMeal,
          atMs: atMs, items: arrangementReplayItems(db, operation: operation))
      }
      try db.execute(
        sql: "DELETE FROM retained_changes WHERE account_id = ? AND op = ?", arguments: [owner, op])
    }
    if !rows.isEmpty { try requestRedactedSyncShops(db) }
  }

  /// Restores affected item sets and restarts their visible pending time at comparison completion.
  func activateSyncReplay(_ db: Database, atMs: Int64) throws {
    try restoreQueuedSyncPairs(db, atMs: atMs)
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT op, kind, meal_id, save_id,
          CASE WHEN kind IN ('mealMemo', 'arrange') THEN body END AS body
        FROM outbox
        WHERE account_id = ? AND replay_order IS NOT NULL AND receipt_epoch IS NULL
        """, arguments: [owner])
    for row in rows {
      let op: String = row["op"]
      switch row["kind"] as String {
      case "mealMemo":
        let raw: Data = row["body"]
        guard let meal: String = row["meal_id"],
          (try? SyncRecordBody(kind: "mealMemo", op: op, body: raw, owner: owner)) != nil
        else {
          // Keep malformed bytes available for recovery without making them a replay dependency.
          try db.execute(
            sql:
              "UPDATE outbox SET replay_order = NULL, accepted_seq = NULL WHERE account_id = ? AND op = ?",
            arguments: [owner, op])
          continue
        }
        try relinkMealMemoOutbox(db, meal: meal)
      case "arrange":
        let raw: Data = row["body"]
        guard let decoded = try? SyncRecordBody(kind: "arrange", op: op, body: raw, owner: owner),
          case .arrange(let operation, _) = decoded
        else { continue }
        let items = try arrangementReplayItems(db, operation: operation)
        try db.execute(
          sql: "DELETE FROM outbox_items WHERE account_id = ? AND op = ?", arguments: [owner, op])
        for item in items {
          try db.execute(
            sql: "INSERT INTO outbox_items VALUES (?, ?, ?)", arguments: [owner, op, item])
        }
      case "place":
        if let meal: String = row["meal_id"] {
          let items: [String]
          if (row["save_id"] as String?) != nil {
            items = try liveItemKeys(db, meal: meal)
          } else {
            var links = try arrangementMealLinks(db)
            items = try arrangementLiveItemKeys(db, meal: links.target(meal))
            try db.execute(
              sql: "DELETE FROM outbox_items WHERE account_id = ? AND op = ?",
              arguments: [owner, op])
          }
          for item in items {
            try db.execute(
              sql: "INSERT INTO outbox_items VALUES (?, ?, ?) ON CONFLICT DO NOTHING",
              arguments: [owner, op, item])
          }
        }
      case "roll":
        if let save: String = row["save_id"] {
          try db.execute(
            sql: """
              INSERT INTO outbox_items SELECT account_id, ?, item_id FROM item_photos
              WHERE account_id = ? AND save_id = ? ON CONFLICT DO NOTHING
              """, arguments: [op, owner, save])
        }
      default: break
      }
    }
    try db.execute(
      sql: """
        UPDATE outbox AS o SET accepted_seq = NULL,
          repair = CASE WHEN repair = 1 AND NOT EXISTS (
            SELECT 1 FROM inbox i WHERE i.account_id = o.account_id AND i.op = o.op
              AND i.kind IN (\(PhotoRecord.kindsSQL)) AND i.applied = 1
          ) THEN 0 ELSE repair END,
          enqueued_at = CASE WHEN kind NOT IN (\(Self.itemCreationKindsSQL))
            AND accepted_seq IS NOT NULL THEN ? ELSE enqueued_at END,
          next_at = CASE WHEN kind IN ('remove', 'edit', 'mealMemo') OR last_code = 'retryAfter'
            THEN max(next_at, ?) ELSE ? END,
          last_code = CASE WHEN kind IN ('remove', 'edit', 'mealMemo') OR last_code = 'retryAfter'
            THEN last_code ELSE NULL END
        WHERE account_id = ? AND replay_order IS NOT NULL AND receipt_epoch IS NULL
        """, arguments: [atMs, atMs, atMs, owner])
    try db.execute(
      sql: """
        UPDATE sync_state SET mode = CASE WHEN EXISTS (
          SELECT 1 FROM outbox WHERE account_id = ? AND replay_order IS NOT NULL)
          THEN 'replay' ELSE 'normal' END WHERE account_id = ?
        """, arguments: [owner, owner])
  }
}
