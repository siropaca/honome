import SwiftUI

/// The list and review consume display values independently of the record database.
nonisolated struct DaysPhoto: Decodable, Equatable {
  enum State: String, Decodable { case ready, waiting }
  let id: String
  let state: State
  let aspectRatio: CGFloat
}

nonisolated struct DaysDish: Decodable, Identifiable, Equatable {
  let id: String
  let time: String
  var name: String?
  var memo: String?
  var feeling: DishFeeling?
  let photo: DaysPhoto
}

nonisolated struct DaysMeal: Decodable, Identifiable, Equatable {
  enum PlaceKind: String, Decodable { case home, area, shop, none }
  let id: String
  var place: String
  var placeKind: PlaceKind
  let current: Bool
  let time: String
  var dishes: [DaysDish]
}

nonisolated struct DaysDate: Decodable, Identifiable, Equatable {
  let id: String
  let title: String
  var meals: [DaysMeal]

  var month: String { String(id.prefix(7)) }
}

nonisolated struct DaysContent: Decodable, Equatable {
  enum State: String, Decodable { case unavailable, empty, loading, records }

  var state: State
  var days: [DaysDate]
  var start = Start()
  var example: [DaysDate]?

  struct Start: Decodable, Equatable {
    var dayID: String?
    var thumb: Thumb?
    var thumbOverPhoto: Bool?
    var trayEnd: Bool?
    var mealID: String?
    var dishID: String?
    var pinned: Bool?
    var sheet: Bool?
    var viewer: String?
    var editing: String?
    var field: String?
    var menu: String?
    var feeling: String?

    enum Thumb: String, Decodable { case shown, held }
  }

  static let unavailable = Self(state: .unavailable, days: [])
  var firstMealID: String? { days.first?.meals.first?.id }
  var currentMeal: DaysMeal? { days.lazy.flatMap(\.meals).first(where: \.current) }
  var hasWaitingPhoto: Bool {
    days.contains { $0.meals.contains { $0.dishes.contains { $0.photo.state == .waiting } } }
  }

  func meal(id: String) -> (DaysDate, DaysMeal)? {
    for day in days {
      if let meal = day.meals.first(where: { $0.id == id }) { return (day, meal) }
    }
    return nil
  }
}

typealias DaysImage = (DaysPhoto, _ print: Bool) -> UIImage?
