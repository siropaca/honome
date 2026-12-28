import Foundation
import GRDB

/// The work that will remain locally with the current account after signing out.
public struct RecordSignOutSummary: Equatable, Sendable {
  public let unsentCount: Int
  public let hasDraft: Bool
}

extension RecordStorage {
  /// Counts pending operations and usable drafts in one authenticated local read.
  public func recordSignOutSummary() throws -> RecordSignOutSummary {
    try readRecordRows { db, owner in
      let hasDraft =
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM drafts
              WHERE account_id = ? AND status IN ('editing', 'recovered'))
              OR EXISTS (SELECT 1 FROM edit_drafts WHERE account_id = ? AND payload IS NOT NULL)
              OR EXISTS (SELECT 1 FROM meal_memo_drafts d
                WHERE d.account_id = ? AND d.payload IS NOT NULL
                AND EXISTS (\(RecordStore.liveMemoMealSQL(account: "d.account_id", meal: "d.meal_id"))))
              OR EXISTS (SELECT 1 FROM outbox o
                WHERE o.account_id = ? AND o.kind = 'mealMemo' AND o.last_code = 'emptyMeal'
                AND \(RecordStore.mealMemoValueTypeSQL(body: "o.body")) = 'text'
                AND EXISTS (\(RecordStore.liveMemoMealSQL(account: "o.account_id", meal: "o.meal_id"))))
            """, arguments: [owner, owner, owner, owner]) ?? false
      let unlinked =
        try Int.fetchOne(
          db,
          sql: """
            SELECT count(DISTINCT o.meal_id) FROM outbox o
            WHERE o.account_id = ? AND o.kind = 'mealMemo' AND o.accepted_seq IS NULL
              AND \(RecordStore.mealMemoValueTypeSQL(body: "o.body")) = 'null'
              AND NOT EXISTS (\(RecordStore.liveMemoMealSQL(account: "o.account_id", meal: "o.meal_id")))
              AND NOT EXISTS (
                SELECT 1 FROM outbox r WHERE r.account_id = o.account_id AND r.meal_id = o.meal_id
                AND r.kind = 'remove' AND r.accepted_seq IS NULL)
            """, arguments: [owner]) ?? 0
      return .init(
        unsentCount: try RecordStore.pendingTimes(db, owner: owner).count + unlinked,
        hasDraft: hasDraft)
    }
  }

  /// Follows the live membership of the card's item, including a removal or a move to another meal.
  public func observeEditedItem(
    _ itemID: UUID, online: Bool, nowMs: @escaping @Sendable () -> Int64
  ) throws -> AsyncValueObservation<RecordSnapshot?> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.editingSnapshot(db, itemID: itemID, online: online, nowMs: nowMs())
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  public func editedItemSnapshot(_ itemID: UUID, online: Bool, nowMs: Int64) throws
    -> RecordSnapshot?
  {
    try access { store in
      try store.read { db, _ in
        try store.editingSnapshot(db, itemID: itemID, online: online, nowMs: nowMs)
      }
    }
  }

  /// Reads tombstone identities for invalidating regenerable photos, including remote removals.
  public func observeRemovedRecordPhotos() throws -> AsyncValueObservation<Set<UUID>> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return Set(
          try String.fetchAll(
            db,
            sql:
              "SELECT DISTINCT photo_id FROM removed_items WHERE account_id = ? AND photo_id IS NOT NULL",
            arguments: [store.owner]
          ).compactMap(UUID.init(uuidString:)))
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  #if targetEnvironment(simulator)
    /// Applies the fixture budget to the same local sweeps that run on launch and after saving.
    public func useEmptySimulatorOriginalBudget() {
      localOriginalBudget = 0
    }

    /// Reads the eviction result, optionally forcing a sweep for the displayed account.
    public func simulatorOriginalWasEvicted(photoID: UUID, sweep: Bool) async throws -> Bool {
      if sweep { _ = try await trimConfirmedOriginals() }
      return try read { db, owner in
        try String.fetchOne(
          db, sql: "SELECT state FROM local_photos WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, photoID.recordKey]) == "evicted"
      }
    }
  #endif

  /// Watches new local operations. The app reports a camera save and its paired place together.
  public func observeQueuedRecordOperations(excludingCameraSaves: Bool = false) throws
    -> AsyncValueObservation<Set<String>>
  {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return Set(
          try String.fetchAll(
            db,
            sql: """
              SELECT operation.op FROM outbox AS operation WHERE operation.account_id = ?
              AND (NOT ? OR (operation.kind <> 'save' AND NOT (
                operation.kind = 'place' AND EXISTS (
                  SELECT 1 FROM place_decisions AS place
                  WHERE place.account_id = operation.account_id
                    AND place.decision_id = operation.op
                    AND place.save_id IS NOT NULL AND place.surface IN ('camera', 'preview')
                )
              )))
              """, arguments: [store.owner, excludingCameraSaves]))
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }
}

extension RecordStore {
  fileprivate func editingSnapshot(_ db: Database, itemID: UUID, online: Bool, nowMs: Int64)
    throws -> RecordSnapshot?
  {
    guard let key = try liveItemMeal(db, item: itemID.recordKey),
      let meal = UUID(uuidString: key)
    else { return nil }
    return try snapshot(
      db,
      request: .init(
        nowMs: nowMs, offsetMinutes: TimeZone.current.secondsFromGMT() / 60, online: online,
        mealID: meal))
  }
}
