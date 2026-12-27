import Foundation
import HONOMEDomain
import HONOMEStore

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
    latest = draft
    let next = payload(draft)
    do {
      return try await storage.completeItemEdit(
        next, expectedRevision: revision, unnamedLabel: String(localized: .dishUnnamed),
        atMs: now, offsetMinutes: offset, usage: usage)
    } catch RecordEditError.staleDraftRevision {
      try await reloadRevision()
      return try await storage.completeItemEdit(
        next, expectedRevision: revision, unnamedLabel: String(localized: .dishUnnamed),
        atMs: now, offsetMinutes: offset, usage: usage)
    }
  }

  func discard() async throws {
    do {
      try await storage.discardItemEditDraft(item, expectedRevision: revision)
    } catch RecordEditError.staleDraftRevision {
      try await reloadRevision()
      // Another card's draft belongs to that card. Closing this one leaves it available.
    }
  }

  private func reloadRevision() async throws {
    revision = try await storage.itemEditDraftRevision(item)
  }

  static func placeName(_ place: RecordPlace) -> String {
    switch place {
    case .home: String(localized: .placeHome)
    case .region(let region): region.label
    case .newShop(_, let name): name
    case .shop, .noPlace: String(localized: .placeNone)
    }
  }
}
