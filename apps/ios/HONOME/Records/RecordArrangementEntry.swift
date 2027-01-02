import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import SwiftUI

/// The read models shown by this window, retained for revalidation at commit.
struct RecordArrangementEntry {
  let revision = UUID()
  let source: RecordArrangementMeal
  let neighbors: [RecordArrangementMeal]
  let snapshot: ArrangeMealSnapshot
  let start: ArrangeMealStart

  /// Captures eligible neighbors and restores the starting selection for a retry.
  @MainActor init?(
    source: RecordArrangementMeal,
    adjacent: [(ArrangeMealSnapshot.Neighbor.Side, RecordArrangementMeal)],
    dish: UUID?, band: RecordBandModel,
    retry: (RecordArrangementSelectionChange, ArrangeMealOperation)? = nil
  ) {
    let day = source.items.first.flatMap {
      dayOf(atMs: $0.atMs, offsetMinutes: $0.offsetMinutes)
    }
    let adjacent = adjacent.filter { _, meal in
      guard let day, let first = meal.items.first else { return false }
      return dayOf(atMs: first.atMs, offsetMinutes: first.offsetMinutes) == day
    }
    if retry == nil {
      guard
        source.items.count > 1 || source.items.contains(where: \.isGrouped)
          || !adjacent.isEmpty,
        dish == nil || source.items.contains(where: { $0.id == dish })
      else { return nil }
    }
    self.source = source
    neighbors = adjacent.map(\.1)
    snapshot = .init(
      meal: Self.meal(source, band: band),
      neighbors: adjacent.map { side, other in
        .init(
          side: side, meal: Self.meal(other, band: band),
          asksForPlace: !source.placeCandidates(with: other).isEmpty)
      }
    ) { selected in
      let choices = source.nameChoices(selected: Set(selected))
      let named = source.items.first { selected.contains($0.id) && $0.name?.isEmpty == false }
      return .init(
        choices: choices.map { .init(id: $0.itemID, name: $0.name) },
        defaultDish: choices.isEmpty ? named?.id ?? selected.first : nil)
    }
    switch retry {
    case (.namesChanged, .pair(let dishes, _))?:
      let retained = dishes.filter { id in source.items.contains { $0.id == id } }
      let asks = source.nameChoices(selected: Set(retained)).count > 1
      start = .init(selected: retained, question: asks ? .name : nil)
    case (.placesChanged, .merge(let other, _))?:
      let asks = snapshot.neighbors.contains { $0.id == other && $0.asksForPlace }
      start = .init(question: asks ? .place(other: other) : nil)
    default:
      start = .init(selected: dish.map { [$0] } ?? [], scrollTo: dish)
    }
  }

  /// Translates the selected operation using the neighbor originally shown.
  func action(for operation: ArrangeMealOperation) -> RecordArrangementAction? {
    switch operation {
    case .split(let dishes): .split(selected: Set(dishes))
    case .move(let id, let dishes):
      neighbors.first { $0.id == id }.map { .move(selected: Set(dishes), to: $0) }
    case .merge(let id, let place):
      neighbors.first { $0.id == id }.map { .merge(with: $0, selectedPlace: place) }
    case .pair(let dishes, let name): .pair(selected: Set(dishes), selectedName: name)
    case .apart(let id): .apart(itemID: id)
    }
  }

  /// Projects the arrangement meal with the same name for its place as the review.
  @MainActor private static func meal(_ meal: RecordArrangementMeal, band: RecordBandModel)
    -> ArrangeMealSnapshot.Meal
  {
    let place = RecordWords.place(meal.place)
    return .init(
      id: meal.id, place: place.name, placeKind: place.kind,
      dishes: meal.items.map { item in
        let cover = RecordMealPrint(item: item, band: band)
        let parts: [RecordMealPrint] =
          item.isGrouped
          ? item.members.map { member in
            let photo = item.photos.first { $0.itemID == member.id }
            return .init(
              itemID: item.id, photoID: photo?.photoID, band: band,
              name: member.name ?? "", originalRevision: photo?.originalRevision,
              printID: member.id, hasReadablePhoto: photo?.hasReadablePhoto ?? false,
              sourceItemID: member.id, photoAbsent: member.method == .written && photo == nil)
          } : []
        return .init(cover: cover, parts: parts)
      })
  }
}

extension ArrangeMealOperation {
  var opensHeading: Bool {
    if case .merge = self { return true }
    return false
  }

  /// Describes a completed arrangement, including the number of affected dishes when relevant.
  func notice(count: Int) -> AppNotice {
    let message: LocalizedStringResource
    let text: String?
    switch self {
    case .split:
      (message, text) = (.arrangeDidSplit, RecordWords.count(count, .arrangeDidSplit))
    case .move: (message, text) = (.arrangeDidMove, RecordWords.count(count, .arrangeDidMove))
    case .merge: (message, text) = (.arrangeDidMerge, nil)
    case .pair: (message, text) = (.arrangeDidPair, nil)
    case .apart: (message, text) = (.arrangeDidApart, nil)
    }
    return AppNotice(message: message, text: text, timed: true)
  }
}
