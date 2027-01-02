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
  fileprivate let editItemID: UUID?
  fileprivate let pairOp: UUID?
  fileprivate let originalChangedAt: Int64?
  fileprivate let question: RecordFeelingQuestionOpening?
}

/// Shared across the windows and sync worker using the same database.
final class RecordFeelingRounds: Sendable {
  fileprivate struct Active: Sendable {
    let round: RecordUnderPhotoFeelingRound
    let ticket: SessionTicket
    var op: String?
    var writtenItemID: UUID?
    var stagedOp: String?
    var fromQuestion = false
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
    try beginUnderPhotoFeeling(itemID: itemID, surface: surface, question: nil)
  }

  public func beginUnderPhotoFeeling(
    itemID: UUID, surface: RecordFeelingSurface = .underPhoto,
    question: RecordFeelingQuestionOpening?
  ) throws -> RecordUnderPhotoFeelingRound {
    try access { store in
      try store.read { db, _ in
        guard let context = try store.itemEditContext(db, itemID: itemID) else {
          throw RecordEditError.itemGone
        }
        guard !store.hasUnderPhotoFeeling(itemID: context.itemID, editItemID: context.editItemID)
        else {
          throw RecordEditError.feelingInProgress
        }
        let round = RecordUnderPhotoFeelingRound(
          id: UUID(), itemID: context.itemID, start: context.fields.feeling, surface: surface,
          editItemID: context.editItemID, pairOp: context.pairOp,
          originalChangedAt: context.originalEditTimes?.feeling,
          question: question)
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
  public func saveUnderPhotoFeelingAnswer(
    _ answer: FeelingAnswer?, in round: RecordUnderPhotoFeelingRound, atMs: Int64,
    offsetMinutes: Int,
    usage: RecordEditUsageConsent? = nil
  ) throws {
    try access { store in
      let current = try store.activeFeelingRound(round)
      let rounds = store.database.feelingRounds
      let replacement =
        answer == round.start.answer ? nil : try UUID.recordID(atMs: atMs).recordKey
      rounds.active.withLock { $0[round.id]?.stagedOp = replacement }
      defer { rounds.active.withLock { $0[round.id]?.stagedOp = nil } }

      let (fromQuestion, itemID) = try store.writeWithEditUsage(usage) { db, usage in
        guard
          let target = try store.itemEditDestination(
            db, itemID: round.itemID, editItemID: round.editItemID, pairOp: round.pairOp)
        else { throw RecordEditError.itemGone }
        let meal = target.mealID.recordKey
        let fromQuestion = round.question?.matches(meal: meal, ticket: store.ticket) == true
        if let previous = current.op, let written = current.writtenItemID?.recordKey,
          try !store.isSyncRemoved(db, item: written)
        {
          try store.removeUnsentFeeling(db, op: previous, item: written)
        }
        if let replacement {
          let edit = try ItemEdit(
            op: replacement,
            changedAt: nextItemEditChangedAt(
              nowMs: atMs,
              observedChangedAt: [
                round.start.changedAt, round.originalChangedAt, target.editTimes.feeling,
              ]),
            feeling: .init(
              answer: answer, answeredAt: atMs,
              surface: fromQuestion ? "askedPhoto" : round.surface.rawValue))
          if answer != nil,
            try store.claimMealQuestionAnswer(
              db, meal: meal, atMs: atMs, fromOpenedQuestion: fromQuestion)
          {
            try store.recordEditUsage(db, events: [.askAnswered], atMs: atMs, consent: usage)
          }
          try store.writeItemEdit(
            db, item: target.itemID.recordKey, edit: edit, atMs: atMs, offsetMinutes: offsetMinutes,
            pairOp: target.pairOp?.recordKey)
        }
        return (fromQuestion, target.itemID)
      }
      rounds.active.withLock {
        $0[round.id]?.op = replacement
        $0[round.id]?.writtenItemID = replacement == nil ? nil : itemID
        $0[round.id]?.fromQuestion = fromQuestion
      }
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
        let surface: RecordFeelingUsageSurface =
          closed.fromQuestion ? .askedPhoto : .photo(closed.round.surface)
        let event: RecordEditUsageEvent =
          (row["value"] as String?) == nil
          ? .feelingCleared(surface)
          : .feelingSet(surface)
        try store.recordEditUsage(db, events: [event], atMs: row["answered_at"], consent: usage)
      }
    }
  }

  func excludedItemEditOps() -> Set<String> {
    withFeelingRounds { $0.excludedOps(ticket: $1) }
  }

}

extension RecordStore {
  func hasUnderPhotoFeeling(itemID: UUID, editItemID: UUID?) -> Bool {
    let items = Set([itemID, editItemID].compactMap { $0 })
    return database.feelingRounds.active.withLock { active in
      active.values.contains {
        $0.ticket == ticket
          && !items.isDisjoint(
            with: [$0.round.itemID, $0.round.editItemID, $0.writtenItemID].compactMap { $0 })
      }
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
