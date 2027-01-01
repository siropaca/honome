import Foundation
import HONOMEAccount
import HONOMEDomain
import HONOMEStore

struct DishCardDraft: Equatable {
  var name = ""
  var memo = ""
  var feeling: FeelingAnswer?
  var feelingAnsweredAt: Int64?
  var focus: RecordEditDraftPayload.Focus?
  var selection: Range<Int>?

  var words: String { [name, memo].filter { !$0.isEmpty }.joined(separator: "\n") }

  func hasEdits(comparedTo original: Self) -> Bool {
    !sameWords(as: original) || feeling != original.feeling
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sameWords(as: rhs) && lhs.feeling == rhs.feeling
      && lhs.feelingAnsweredAt == rhs.feelingAnsweredAt
      && lhs.focus == rhs.focus && lhs.selection == rhs.selection
  }

  private func sameWords(as other: Self) -> Bool {
    name.utf8.elementsEqual(other.name.utf8) && memo.utf8.elementsEqual(other.memo.utf8)
  }
}

extension DishCardDraft {
  init(payload: RecordEditDraftPayload) {
    self.init(
      name: payload.name, memo: payload.shownMemo,
      feeling: payload.feelingAnswer,
      feelingAnsweredAt: payload.feelingAnsweredAt,
      focus: payload.focus)
  }
}

/// Owns the revision and the immutable baseline for one opened card.
@MainActor
final class RecordDishSession {
  let storage: RecordStorage
  let base: RecordItemEditContext
  let question: RecordFeelingQuestionOpening?
  private(set) var revision: Int64
  private(set) var latest: DishCardDraft
  private var finished = false

  init(
    storage: RecordStorage, payload: RecordEditDraftPayload, revision: Int64,
    question: RecordFeelingQuestionOpening? = nil
  ) {
    self.question = question
    self.storage = storage
    base = payload.start
    self.revision = revision
    latest = DishCardDraft(payload: payload)
  }

  var item: UUID { base.itemID }
  var original: DishCardDraft { DishCardDraft(payload: .init(start: base)) }

  func payload(_ draft: DishCardDraft) -> RecordEditDraftPayload {
    var payload = RecordEditDraftPayload(start: base)
    payload.name = draft.name
    payload.shownMemo = draft.memo
    payload.focus = draft.focus
    if draft.feeling != base.fields.feeling.answer, let answeredAt = draft.feelingAnsweredAt {
      payload.setFeelingAnswer(draft.feeling, answeredAt: answeredAt)
    }
    return payload
  }

  /// Reconciles the slot version without taking another window's text into the open fields.
  func persist(_ draft: DishCardDraft) async -> Bool {
    guard !finished else { return true }
    latest = draft
    let next = payload(draft)
    do {
      do {
        revision = try await storage.updateItemEditDraft(
          next, expectedRevision: revision, updatedAt: RecordClock.milliseconds())
      } catch RecordEditError.staleDraftRevision {
        try await reloadRevision()
        if next.hasEdits {
          revision = try await storage.updateItemEditDraft(
            next, expectedRevision: revision, updatedAt: RecordClock.milliseconds())
        }
      }
      return true
    } catch {
      return false
    }
  }

  func complete(
    _ draft: DishCardDraft, at now: Int64, offset: Int, usage: RecordEditUsageConsent?,
    worker: RecordSync? = nil
  ) async throws -> RecordEditCompletion {
    guard !finished else { return .unchanged }
    latest = draft
    let next = payload(draft)
    func commit() async throws -> RecordEditCompletion {
      let label = String(localized: .dishUnnamed)
      if let worker {
        return try await worker.completeItemEdit(
          next, expectedRevision: revision, unnamedLabel: label, atMs: now,
          offsetMinutes: offset, question: question)
      }
      return try await storage.completeItemEdit(
        next, expectedRevision: revision, unnamedLabel: label, atMs: now,
        offsetMinutes: offset, usage: usage, question: question)
    }
    let result: RecordEditCompletion
    do {
      result = try await commit()
    } catch RecordEditError.staleDraftRevision {
      try await reloadRevision()
      result = try await commit()
    }
    if result != .itemGone { finished = true }
    return result
  }

  func discard() async throws {
    guard !finished else { return }
    do {
      try await storage.discardItemEditDraft(item, expectedRevision: revision)
    } catch RecordEditError.staleDraftRevision {
      try await reloadRevision()
      // Another card's draft belongs to that card. Closing this one leaves it available.
    }
    finished = true
  }

  private func reloadRevision() async throws {
    revision = try await storage.itemEditDraftRevision(item)
  }

}
