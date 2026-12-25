import GRDB

/// The work that will remain locally with the current account after signing out.
public struct RecordSignOutSummary: Equatable, Sendable {
  public let unsentCount: Int
  public let hasDraft: Bool
}

extension RecordStorage {
  /// Counts pending operations and usable drafts in one authenticated local read.
  public func recordSignOutSummary() throws -> RecordSignOutSummary {
    try access { store in
      try store.read { db, owner in
        let hasDraft =
          try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (SELECT 1 FROM drafts
                WHERE account_id = ? AND status IN ('editing', 'recovered'))
              """, arguments: [owner]) ?? false
        return .init(unsentCount: try store.pendingTimes(db).count, hasDraft: hasDraft)
      }
    }
  }

  /// Watches operation identity so new local commits wake sync without reacting to its receipts.
  public func observeQueuedRecordOperations() throws -> AsyncValueObservation<Set<String>> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return Set(
          try String.fetchAll(
            db, sql: "SELECT op FROM outbox WHERE account_id = ?", arguments: [store.owner]))
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }
}
