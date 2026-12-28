import Foundation
import GRDB
import HONOMEDomain
import Synchronization

public enum RecordFeelingSurface: String, Sendable {
  case underPhoto, reviewPhoto
}

public struct RecordUnderPhotoFeelingRound: Equatable, Sendable {
  fileprivate let id: UUID
  public let itemID: UUID
  public let start: CurrentItemFeeling
  public let surface: RecordFeelingSurface
}

/// Shared across the windows and sync worker using the same database.
final class RecordFeelingRounds: Sendable {
  fileprivate struct Active: Sendable {
    let round: RecordUnderPhotoFeelingRound
    let ticket: SessionTicket
    var op: String?
    var stagedOp: String?
  }

  fileprivate let active = Mutex<[UUID: Active]>([:])

  func excludedOps(ticket: SessionTicket) -> Set<String> {
    active.withLock { active in
      Set(
        active.values.filter { $0.ticket == ticket }.flatMap {
          [$0.op, $0.stagedOp].compactMap { $0 }
        })
    }
  }
}

extension RecordStorage {
  /// Freezes the current feeling and prevents opening another round for this item.
  public func beginUnderPhotoFeeling(
    itemID: UUID, surface: RecordFeelingSurface = .underPhoto
  ) throws -> RecordUnderPhotoFeelingRound {
    try access { store in
      try store.read { db, _ in
        guard let context = try store.itemEditContext(db, itemID: itemID) else {
          throw RecordEditError.itemGone
        }
        guard !store.hasUnderPhotoFeeling(itemID: itemID) else {
          throw RecordEditError.feelingInProgress
        }
        let round = RecordUnderPhotoFeelingRound(
          id: UUID(), itemID: itemID, start: context.fields.feeling, surface: surface)
        store.database.feelingRounds.active.withLock { active in
          active = active.filter {
            $0.value.ticket.accountId != store.owner || $0.value.ticket == store.ticket
          }
          active[round.id] = .init(round: round, ticket: store.ticket)
        }
        return round
      }
    }
  }

  /// Applies one press. The caller awaits presses in order and owns the monotonic closing timer.
  public func saveUnderPhotoFeeling(
    _ feeling: Feeling?, in round: RecordUnderPhotoFeelingRound, atMs: Int64, offsetMinutes: Int
  ) throws {
    try access { store in
      let current = try store.activeFeelingRound(round)
      let rounds = store.database.feelingRounds
      let replacement =
        feeling == round.start.value ? nil : try UUID.recordID(atMs: atMs).recordKey
      rounds.active.withLock { $0[round.id]?.stagedOp = replacement }
      defer { rounds.active.withLock { $0[round.id]?.stagedOp = nil } }

      try store.write { db, _ in
        let item = round.itemID.recordKey
        guard try store.liveItemMeal(db, item: item) != nil else { throw RecordEditError.itemGone }
        if let previous = current.op {
          try store.removeUnsentFeeling(db, op: previous, item: item)
        }
        if let replacement {
          let edit = try ItemEdit(
            op: replacement,
            changedAt: nextItemEditChangedAt(
              nowMs: atMs, observedChangedAt: [round.start.changedAt]),
            feeling: .init(value: feeling, answeredAt: atMs, surface: round.surface.rawValue))
          try store.writeItemEdit(
            db, item: item, edit: edit, atMs: atMs, offsetMinutes: offsetMinutes)
        }
      }
      rounds.active.withLock { $0[round.id]?.op = replacement }
    }
  }

  /// Releases this round even when usage recording or database access fails.
  public func finishUnderPhotoFeeling(
    _ round: RecordUnderPhotoFeelingRound, usage: RecordEditUsageConsent? = nil
  ) {
    finishUnderPhotoFeeling(itemID: round.itemID, roundID: round.id, usage: usage)
  }

  /// Releases the current round for an item whose round handle is no longer available.
  public func finishUnderPhotoFeeling(itemID: UUID, usage: RecordEditUsageConsent? = nil) {
    finishUnderPhotoFeeling(itemID: itemID, roundID: nil, usage: usage)
  }

  private func finishUnderPhotoFeeling(
    itemID: UUID, roundID: UUID?, usage: RecordEditUsageConsent?
  ) {
    let closed = withFeelingRounds { rounds, ticket in
      rounds.active.withLock { active -> RecordFeelingRounds.Active? in
        guard
          let entry = active.first(where: {
            $0.value.ticket == ticket && $0.value.round.itemID == itemID
              && (roundID == nil || $0.key == roundID)
          })
        else { return nil }
        return active.removeValue(forKey: entry.key)
      }
    }
    guard let usage, let closed, let op = closed.op else { return }
    try? accessUsage { store in
      try store.authenticatedWrite { db, _ in
        guard
          let row = try Row.fetchOne(
            db,
            sql: """
              SELECT value, answered_at FROM item_edits
              WHERE account_id = ? AND op = ? AND field = 'feeling'
              """, arguments: [store.owner, op])
        else { return }
        let event: RecordEditUsageEvent =
          (row["value"] as String?) == nil
          ? .feelingCleared(closed.round.surface.rawValue)
          : .feelingSet(closed.round.surface.rawValue)
        try store.recordEditUsage(db, events: [event], atMs: row["answered_at"], consent: usage)
      }
    }
  }

  func excludedItemEditOps() -> Set<String> {
    withFeelingRounds { $0.excludedOps(ticket: $1) }
  }

}

extension RecordStore {
  func hasUnderPhotoFeeling(itemID: UUID) -> Bool {
    database.feelingRounds.active.withLock { active in
      active.values.contains { $0.ticket == ticket && $0.round.itemID == itemID }
    }
  }

  fileprivate func activeFeelingRound(_ round: RecordUnderPhotoFeelingRound) throws
    -> RecordFeelingRounds.Active
  {
    guard let active = database.feelingRounds.active.withLock({ $0[round.id] }),
      active.ticket == ticket
    else { throw RecordEditError.staleFeelingRound }
    return active
  }

  fileprivate func removeUnsentFeeling(_ db: Database, op: String, item: String) throws {
    try db.execute(
      sql: """
        DELETE FROM outbox WHERE account_id = ? AND op = ? AND kind = 'edit'
        AND attempts = 0 AND accepted_seq IS NULL AND receipt_epoch IS NULL
        """, arguments: [owner, op])
    guard db.changesCount == 1 else { throw RecordEditError.feelingAlreadySent }
    try db.execute(
      sql:
        "DELETE FROM item_edits WHERE account_id = ? AND op = ? AND item_id = ? AND field = 'feeling'",
      arguments: [owner, op, item])
    guard db.changesCount == 1 else { throw RecordEditError.staleFeelingRound }
  }
}
