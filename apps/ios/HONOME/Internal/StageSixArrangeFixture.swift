#if INTERNAL
  import HONOMEShell
  import SwiftUI

  struct StageSixArrangeFixture: Decodable {
    struct Neighbor: Decodable {
      let id: String
      let asksForPlace: Bool
    }

    struct Name: Decodable {
      let name: String
      let dishes: [String]
    }

    struct Part: Decodable {
      let id: String
      let name: String?
      let photo: DaysPhoto
    }

    let mealId: String
    let chosen: [String]?
    let merging: String?
    let naming: Bool?
    let confirming: Bool?
    let scrollTo: String?
    let before: Neighbor?
    let after: Neighbor?
    let names: [Name]
    let parts: [String: [Part]]

    func snapshot(content: DaysContent, key: (String) -> UUID, image: DaysImage)
      -> ArrangeMealSnapshot?
    {
      guard let opened = content.meal(id: mealId)?.1 else { return nil }
      let meal = makeMeal(opened, key: key, image: image)
      let neighbors = [(before, ArrangeMealSnapshot.Neighbor.Side.before), (after, .after)]
        .compactMap { neighbor, side -> ArrangeMealSnapshot.Neighbor? in
          guard let neighbor, let other = content.meal(id: neighbor.id)?.1 else { return nil }
          return .init(
            side: side, meal: makeMeal(other, key: key, image: image),
            asksForPlace: neighbor.asksForPlace)
        }
      let fixtureNames = names.map { (name: $0.name, dishes: Set($0.dishes.map(key))) }
      return .init(meal: meal, neighbors: neighbors) { selected in
        // The generator supplies the variants of each name. The fixture supports changing the
        // selection by showing the first remaining variant in the snapshot's order.
        let selectedNames = selected.compactMap { id -> ArrangeMealSnapshot.NameChoice? in
          guard let group = fixtureNames.first(where: { $0.dishes.contains(id) }),
            selected.first(where: group.dishes.contains) == id
          else { return nil }
          return .init(id: id, name: group.name)
        }
        return .init(
          choices: selectedNames,
          defaultDish: selectedNames.count > 1 ? nil : selectedNames.first?.id ?? selected.first)
      }
    }

    func start(key: (String) -> UUID) -> ArrangeMealStart {
      let question: ArrangeSelection.Question? =
        if let merging { .place(other: key(merging)) } else if naming == true { .name } else { nil }
      return .init(
        selected: (chosen ?? []).map(key), question: question, confirmsPair: confirming == true,
        scrollTo: scrollTo.map(key))
    }

    private func makeMeal(_ meal: DaysMeal, key: (String) -> UUID, image: DaysImage)
      -> ArrangeMealSnapshot.Meal
    {
      .init(
        id: key(meal.id), place: meal.place, placeKind: meal.placeKind,
        dishes: meal.dishes.map { dish in
          let cover = RecordMealPrint(
            id: key(dish.id), photoAbsent: dish.photo.state == .none,
            photoWait: dish.photo.state == .ready ? nil : dish.photo.state,
            name: dish.name ?? "", image: image(dish.photo, true)?.cgImage)
          let prints = (parts[dish.id] ?? []).map { part in
            RecordMealPrint(
              id: key(part.id), photoAbsent: part.photo.state == .none,
              name: part.name ?? "",
              image: image(part.photo, true)?.cgImage)
          }
          return .init(cover: cover, parts: prints)
        })
    }
  }
#endif
