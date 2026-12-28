import SwiftUI

/// The list and review consume display values independently of the record database.
nonisolated struct DaysPhoto: Decodable, Equatable, Sendable {
  enum State: String, Decodable, Sendable { case ready, waiting, none }
  let id: String
  let state: State
  let aspectRatio: CGFloat
  var originalRevision: Int64?
  var originalAvailable: Bool?
  var previewVersion: Int?
  var caption: String?

  func requiresNewPreview(comparedTo previous: Self) -> Bool {
    id != previous.id || previewVersion != previous.previewVersion
  }
}

nonisolated struct DaysDish: Decodable, Identifiable, Equatable, Sendable {
  let id: String
  let time: String
  var name: String?
  var memo: String?
  var feeling: DishFeeling?
  var photo: DaysPhoto
  var unsent: Bool?
}

nonisolated struct DaysMeal: Decodable, Identifiable, Equatable, Sendable {
  enum PlaceKind: String, Decodable, Sendable { case home, area, shop, none }
  let id: String
  var place: String
  var placeKind: PlaceKind
  let current: Bool
  let time: String
  var dishes: [DaysDish]
  var memo: String?
  var memoExcerpt: String?
  var memoPending: Bool?
  var area: String?
  var asks: Bool?

  var visibleMemoExcerpt: String? {
    guard let memoExcerpt, !memoExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return memoExcerpt
  }
}

nonisolated struct DaysDate: Decodable, Identifiable, Equatable, Sendable {
  let id: String
  let title: String
  var meals: [DaysMeal]

  var month: String { String(id.prefix(7)) }
}

nonisolated struct DaysContent: Decodable, Equatable, Sendable {
  enum State: String, Decodable, Sendable { case unavailable, empty, loading, removed, records }

  var state: State
  var days: [DaysDate]
  var start = Start()
  var example: [DaysDate]?
  var undated: [DaysMeal]?
  var photoLoading: Bool?

  struct Start: Decodable, Equatable, Sendable {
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
    var cardScrollEnd: Bool?
    var menu: String?
    var feeling: String?
    var memo: String?

    enum Thumb: String, Decodable, Sendable { case shown, held }
  }

  static let unavailable = Self(state: .unavailable, days: [])
  var firstMealID: String? { days.first?.meals.first?.id ?? undated?.first?.id }
  var currentMeal: DaysMeal? { days.lazy.flatMap(\.meals).first(where: \.current) }
  var hasWaitingPhoto: Bool {
    days.contains { $0.meals.contains { $0.dishes.contains { $0.photo.state == .waiting } } }
  }

  func meal(id: String) -> (DaysDate, DaysMeal)? {
    for day in days {
      if let meal = day.meals.first(where: { $0.id == id }) { return (day, meal) }
    }
    guard let meal = undated?.first(where: { $0.id == id }) else { return nil }
    return (.init(id: "", title: "", meals: []), meal)
  }
}

typealias DaysImage = (DaysPhoto, _ print: Bool) -> UIImage?
nonisolated enum DaysPhotoQuality: Sendable { case tray, detail, focused }

typealias DaysPhotoLoader = @Sendable (DaysPhoto, DaysPhotoQuality) async -> DaysLoadedPhoto?

nonisolated struct DaysLoadedPhoto: Sendable {
  let image: CGImage
  var bright: Bool?
}

struct DaysViewport: Equatable {
  var visible: [DaysDish] = []
  var observed: [DaysDish] = []
  var nearby: [DaysDish] = []
  var fast = false
}
