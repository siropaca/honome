import Foundation
import HONOMEDomain
import HONOMEStore

struct DishCardPlace: Equatable {
  var label: String
  var muted = false
  var selection: RecordEditPlaceSelection?
}

struct DishCardDraft: Equatable {
  var name = ""
  var memo = ""
  var feeling: DishFeeling?
  var feelingAnsweredAt: Int64?
  var place: DishCardPlace?
  var focus: RecordEditDraftPayload.Focus?

  var words: String { [name, memo].filter { !$0.isEmpty }.joined(separator: "\n") }

  func hasEdits(comparedTo original: Self) -> Bool {
    !sameWords(as: original) || feeling != original.feeling
      || place?.selection != original.place?.selection
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sameWords(as: rhs) && lhs.feeling == rhs.feeling
      && lhs.feelingAnsweredAt == rhs.feelingAnsweredAt
      && lhs.place == rhs.place && lhs.focus == rhs.focus
  }

  private func sameWords(as other: Self) -> Bool {
    name.utf8.elementsEqual(other.name.utf8) && memo.utf8.elementsEqual(other.memo.utf8)
  }
}

extension DishCardDraft {
  init(payload: RecordEditDraftPayload) {
    self.init(
      name: payload.name, memo: payload.memo,
      feeling: payload.feeling.flatMap { DishFeeling(rawValue: $0.rawValue) },
      feelingAnsweredAt: payload.feelingAnsweredAt,
      place: payload.placeSelection.map {
        DishCardPlace(label: RecordDishSession.placeName($0.place), selection: $0)
      },
      focus: payload.focus)
  }
}

/// Owns the revision and the immutable baseline for one opened card.
@MainActor
final class RecordDishSession {
  let storage: RecordStorage
  let base: RecordItemEditContext
  private(set) var revision: Int64
  private(set) var latest: DishCardDraft
  private var finished = false

  init(storage: RecordStorage, payload: RecordEditDraftPayload, revision: Int64, shop: String?) {
    self.storage = storage
    base = payload.start
    self.revision = revision
    latest = DishCardDraft(payload: payload)
    if let shop { latest.place?.label = shop }
  }

  var item: UUID { base.itemID }
  var original: DishCardDraft { DishCardDraft(payload: .init(start: base)) }

  func payload(_ draft: DishCardDraft) -> RecordEditDraftPayload {
    var payload = RecordEditDraftPayload(start: base)
    payload.name = draft.name
    payload.memo = draft.memo
    payload.focus = draft.focus
    payload.placeSelection = draft.place?.selection
    if let answeredAt = draft.feelingAnsweredAt {
      payload.setFeeling(
        draft.feeling.flatMap { Feeling(rawValue: $0.rawValue) }, answeredAt: answeredAt)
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
    _ draft: DishCardDraft, at now: Int64, offset: Int, usage: RecordEditUsageConsent?
  ) async throws -> RecordEditCompletion {
    guard !finished else { return .unchanged }
    latest = draft
    let next = payload(draft)
    let result: RecordEditCompletion
    do {
      result = try await storage.completeItemEdit(
        next, expectedRevision: revision, unnamedLabel: String(localized: .dishUnnamed),
        atMs: now, offsetMinutes: offset, usage: usage)
    } catch RecordEditError.staleDraftRevision {
      try await reloadRevision()
      result = try await storage.completeItemEdit(
        next, expectedRevision: revision, unnamedLabel: String(localized: .dishUnnamed),
        atMs: now, offsetMinutes: offset, usage: usage)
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

  nonisolated static func placeName(_ place: RecordPlace) -> String {
    switch place {
    case .home: String(localized: .placeHome)
    case .region(let region): region.label
    case .newShop(_, let name): name
    case .shop, .noPlace: String(localized: .placeNone)
    }
  }
}
