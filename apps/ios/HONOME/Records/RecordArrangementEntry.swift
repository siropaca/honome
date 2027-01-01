import HONOMEDomain
import HONOMEStore
import SwiftUI

/// The read models shown by this window, retained for revalidation at commit.
struct RecordArrangementEntry {
  let source: RecordArrangementMeal
  let neighbors: [RecordArrangementMeal]
  let snapshot: ArrangeMealSnapshot
  let start: ArrangeMealStart

  @MainActor init?(
    source: RecordArrangementMeal,
    adjacent: [(ArrangeMealSnapshot.Neighbor.Side, RecordArrangementMeal)],
    dish: UUID?, band: RecordBandModel
  ) {
    guard let first = source.items.first else { return nil }
    let day = dayOf(atMs: first.atMs, offsetMinutes: first.offsetMinutes)
    let adjacent = adjacent.filter { _, meal in
      guard let day, let first = meal.items.first else { return false }
      return dayOf(atMs: first.atMs, offsetMinutes: first.offsetMinutes) == day
    }
    guard source.items.count > 1 || first.photos.count > 1 || !adjacent.isEmpty,
      dish == nil || source.items.contains(where: { $0.id == dish })
    else { return nil }
    self.source = source
    neighbors = adjacent.map(\.1)
    start = .init(selected: dish.map { [$0] } ?? [], scrollTo: dish)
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
  }

  @MainActor private static func meal(_ meal: RecordArrangementMeal, band: RecordBandModel)
    -> ArrangeMealSnapshot.Meal
  {
    let place = DaysRecordProjection.place(meal.place)
    return .init(
      id: meal.id, place: place.0, placeKind: place.1,
      dishes: meal.items.map { item in
        let cover = RecordMealPrint(item: item, band: band)
        let parts: [RecordMealPrint] =
          item.photos.count > 1
          ? item.photos.map { photo in
            .init(
              itemID: photo.itemID, photoID: photo.photoID, band: band,
              name: photo.itemID == item.id ? cover.name : "",
              originalRevision: photo.originalRevision, printID: photo.photoID,
              hasReadablePhoto: photo.hasReadablePhoto)
          } : []
        return .init(cover: cover, parts: parts)
      })
  }
}
