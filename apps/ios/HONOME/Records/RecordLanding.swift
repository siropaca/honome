import HONOMEDesign
import HONOMEStore
import SwiftUI

/// The saved dishes in display order, with the surface the save should return to.
struct RecordLanding: Equatable {
  struct Print: Equatable {
    let itemID: UUID
    let origin: CGRect
  }

  enum Destination: Equatable {
    case source
    case band(mealID: UUID, placeChanged: Bool)
    case meal(mealID: UUID, firstItemID: UUID)
  }

  let prints: [Print]
  let mealCount: Int
  let destination: Destination

  var notice: AppNotice {
    if case .meal = destination { return RecordWords.writeAddedNotice(count: prints.count) }
    return AppNotice(
      message: mealCount > 1 ? .stripKeptMeals : .stripKept,
      text: mealCount > 1 ? RecordWords.kept(meals: mealCount) : nil,
      timed: true)
  }

  func bandPrints(mealID: UUID?, itemIDs: Set<UUID>) -> [Print] {
    guard case .band(let target, _) = destination, mealID == target else { return [] }
    return prints.filter { itemIDs.contains($0.itemID) }
  }

  /// Hides newly displayed squares under the fading cover until the flight can start.
  @MainActor
  func prepareBand(in flow: RecordFlow) {
    guard case .band = destination, !flow.reduceMotion else { return }
    flow.band.inFlight.formUnion(prints.map(\.itemID))
  }

  @MainActor
  func landOnBand(
    in flow: RecordFlow, isCurrent: () -> Bool,
    content: (UUID) -> RecordFlow.FlightContent?, onArrival: @escaping () -> Void
  ) async {
    guard case .band(_, let placeChanged) = destination else { return }
    let now = Date.now
    let snapshot = try? await flow.band.storage.recordSnapshot(
      .init(
        nowMs: RecordClock.milliseconds(now),
        offsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60, online: flow.online))
    let bandMeal = snapshot?.meal
    let flying = bandPrints(mealID: bandMeal?.id, itemIDs: Set(bandMeal?.items.map(\.id) ?? []))
    let savedIDs = Set(prints.map(\.itemID))
    guard isCurrent(), !flying.isEmpty else {
      flow.band.inFlight.subtract(savedIDs)
      if isCurrent() { flow.band.toast = notice }
      return
    }

    flow.band.inFlight.subtract(savedIDs.subtracting(flying.map(\.itemID)))
    flow.band.keptPlaceChanged = placeChanged
    var remaining = flying.count
    for print in flying {
      flow.flyPrint(content(print.itemID), id: print.itemID, from: print.origin) {
        flow.band.inFlight.remove(print.itemID)
        remaining -= 1
        if remaining == 0 {
          onArrival()
          flow.band.say(.kept, savedMeals: mealCount, savedDishes: flying.count)
        }
      }
    }
  }
}
