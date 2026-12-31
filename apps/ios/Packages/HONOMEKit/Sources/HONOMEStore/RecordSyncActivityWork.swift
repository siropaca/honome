import Foundation
import GRDB

package struct RecordSyncDeferredOperation: Equatable, Sendable {
  package let op: String
  package let code: String
  package let repair: Bool
}

package struct RecordSyncActivityWork: Sendable {
  package let epoch: String?
  package let deferred: [RecordSyncDeferredOperation]
  package let missingOriginals: Set<UUID>
  package let missingPreviews: Set<UUID>
  package let notDisplayable: Set<UUID>
  package let serverRetryDeadline: Int64?
}

extension RecordStorage {
  /// Invalidates the activity projection when an operation or photo disappears or becomes ready.
  package func syncActivityChanges() throws -> AsyncStream<Void> {
    let writer = try access { $0.database.queue }
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let token = DatabaseRegionObservation(
      tracking:
        SQLRequest<Row>(
          sql: "SELECT op, last_code, accepted_seq, receipt_epoch, repair FROM outbox"),
      SQLRequest<Row>(sql: "SELECT epoch FROM sync_state"),
      SQLRequest<Row>(sql: "SELECT photo_id, state, first_upload FROM local_photos"),
      Table("item_photos"), Table("removed_items"), Table("signed_in_account"), Table("auth_state")
    ).start(in: writer) { _ in
      continuation.finish()
    } onChange: { _ in
      continuation.yield(())
    }
    continuation.onTermination = { _ in token.cancel() }
    continuation.yield(())
    return stream
  }

  /// Returns the live portion of the worker's transport evidence.
  package func syncActivityWork(
    originals: Set<UUID>, previews: Set<UUID>, deadlineAtMs: Int64?
  ) throws -> RecordSyncActivityWork {
    try access { store in
      try store.read { db, owner in
        let deferred = try Row.fetchAll(
          db,
          sql: """
            SELECT op, last_code, repair FROM outbox
            WHERE account_id = ? AND receipt_epoch IS NULL AND accepted_seq IS NULL
              AND last_code IS NOT NULL AND last_code <> 'emptyMeal'
            """, arguments: [owner]
        ).map {
          RecordSyncDeferredOperation(op: $0["op"], code: $0["last_code"], repair: $0["repair"])
        }
        var missingOriginals: Set<UUID> = []
        var missingPreviews: Set<UUID> = []
        var notDisplayable: Set<UUID> = []
        for id in originals.union(previews) {
          guard
            let state = try String.fetchOne(
              db,
              sql: """
                SELECT l.state FROM local_photos l WHERE l.account_id = ? AND l.photo_id = ?
                AND l.first_upload IS NULL AND EXISTS (
                  SELECT 1 FROM item_photos p JOIN memberships m USING (account_id, item_id)
                  WHERE p.account_id = l.account_id AND p.photo_id = l.photo_id
                  AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = p.account_id
                    AND r.item_id = p.item_id)
                )
                """, arguments: [owner, id.recordKey])
          else { continue }
          if originals.contains(id), ["awaiting", "corrupt", "evicted"].contains(state) {
            missingOriginals.insert(id)
          }
          if !store.hasReadableSyncPreview(id) {
            if previews.contains(id) { missingPreviews.insert(id) }
            if ["awaiting", "corrupt", "evicted"].contains(state) { notDisplayable.insert(id) }
          }
        }
        return RecordSyncActivityWork(
          epoch: try store.syncPosition(db).epoch, deferred: deferred,
          missingOriginals: missingOriginals, missingPreviews: missingPreviews,
          notDisplayable: notDisplayable,
          serverRetryDeadline: try deadlineAtMs.flatMap {
            try store.syncOutboundRetryAfter(db, atMs: $0)
          })
      }
    }
  }
}
