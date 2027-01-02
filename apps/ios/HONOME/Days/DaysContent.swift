import HONOMEShell
import HONOMEStore
import SwiftUI

/// The list and review consume display values independently of the record database.
nonisolated struct DaysPhoto: Decodable, Equatable, Sendable {
  enum State: String, Decodable, Sendable {
    case ready, waiting, none, elsewhere, lost, offline, down

    var unavailable: Bool { self == .elsewhere || self == .lost }
    var explainsDelay: Bool { self == .offline || self == .down }
  }
  private let key: String?
  let state: State
  private let ratio: CGFloat?
  var id: String { key ?? "" }
  var aspectRatio: CGFloat { ratio ?? 1 }
  var originalRevision: Int64?
  var originalAvailable: Bool?
  var previewVersion: Int?
  var caption: String?
  var fixtureAsset: String?
  var leadID: UUID?
  var sourceItemID: UUID?
  var usesItemID: Bool?

  private enum CodingKeys: String, CodingKey {
    case key = "id"
    case ratio = "aspectRatio"
    case state, originalRevision, originalAvailable, previewVersion, caption
    case fixtureAsset, leadID, sourceItemID, usesItemID
  }

  init(
    id: String, state: State, aspectRatio: CGFloat, originalRevision: Int64? = nil,
    originalAvailable: Bool? = nil, previewVersion: Int? = nil, caption: String? = nil,
    fixtureAsset: String? = nil, leadID: UUID? = nil, sourceItemID: UUID? = nil,
    usesItemID: Bool? = nil
  ) {
    key = id
    self.state = state
    ratio = aspectRatio
    self.originalRevision = originalRevision
    self.originalAvailable = originalAvailable
    self.previewVersion = previewVersion
    self.caption = caption
    self.fixtureAsset = fixtureAsset
    self.leadID = leadID
    self.sourceItemID = sourceItemID
    self.usesItemID = usesItemID
  }

  var photoID: UUID? {
    guard state != .none, usesItemID != true else { return nil }
    return UUID(uuidString: id)
  }

  func isStillInGroup(_ storage: RecordStorage) async -> Bool {
    guard let leadID, let sourceItemID, let photoID else { return true }
    return
      (try? await storage.hasLiveRecordPhoto(
        itemID: leadID, photoID: photoID, sourceItemID: sourceItemID)) == true
  }

  func requiresNewPreview(comparedTo previous: Self) -> Bool {
    id != previous.id || revision != previous.revision || leadID != previous.leadID
  }

  private var revision: RecordPhotoRevision {
    .init(original: originalRevision, preview: previewVersion)
  }
}

nonisolated struct DaysDish: Decodable, Identifiable, Equatable, Sendable {
  let id: String
  var name: String?
  var memo: String?
  var feeling: DishFeeling?
  var photo: DaysPhoto
  var unsent: Bool?
  var inRoll: Bool?
  var photoCount: Int?
  var grouped: Bool?
  var memberCount: Int?
  var hasWrittenWithoutPhoto: Bool?
  var additionalPhotos: [DaysPhoto]?
  var photoSelection: String?

  var isGrouped: Bool { grouped ?? ((memberCount ?? photoCount ?? 0) > 1) }
  var photos: [DaysPhoto] {
    (photo.state == .none || photo.usesItemID == true ? [] : [photo]) + (additionalPhotos ?? [])
  }
  var selectedPhoto: DaysPhoto {
    photos.first { $0.id == photoSelection } ?? photo
  }
}

nonisolated struct DaysMeal: Decodable, Identifiable, Equatable, Sendable {
  typealias PlaceKind = RecordWords.PlaceKind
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
}

nonisolated struct DaysDate: Decodable, Identifiable, Equatable, Sendable {
  let id: String
  var title: String
  var meals: [DaysMeal]

  var month: String { String(id.prefix(7)) }
}

nonisolated struct DaysContent: Decodable, Equatable, Sendable {
  enum State: String, Decodable, Sendable { case unavailable, empty, loading, records }

  var state: State
  var days: [DaysDate]
  var start = Start()
  var example: [DaysDate]?
  var undated: [DaysMeal]?
  var photoLoading: Bool?
  var photoDelay: DaysPhoto.State?
  var sync: RecordSyncPresentation?
  var syncNotice: RecordSyncPresentation.Notice? = nil
  var listDelay: RecordSyncPresentation.Cause? = nil
  var mealTargets: [String: String] = [:]
  var dishLeads: [String: String] = [:]

  private enum CodingKeys: String, CodingKey {
    case state, days, start, example, undated, photoLoading, photoDelay, sync
  }

  /// The settings presentation is decoded in fixtures but does not participate in list equality.
  func forList() -> Self {
    var result = self
    result.mealTargets = [:]
    result.dishLeads = [:]
    if sync != nil || photoDelay != nil { result.applySync(sync, photoDelay: photoDelay) }
    return result
  }

  mutating func applySync(
    _ presentation: RecordSyncPresentation?, photoDelay: DaysPhoto.State?
  ) {
    if let presentation {
      syncNotice = presentation.notice(
        pending: presentation.unsyncedCount ?? pendingDishes.count, photoDelay: photoDelay)
    } else {
      syncNotice = RecordSyncPresentation.photoNotice(photoDelay)
    }
    listDelay = presentation?.listDelay
    sync = nil
    self.photoDelay = nil
  }

  var pendingDishes: [DaysDish] {
    (days.flatMap(\.meals) + (undated ?? [])).flatMap { $0.dishes.reversed() }.filter {
      $0.unsent == true
    }
  }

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
    var removalEnabled: Bool?
    var mealRemoval: MealRemoval?
    var removing: String?
    var removedMeal: Bool?

    enum Thumb: String, Decodable, Sendable { case shown, held }

    struct MealRemoval: Decodable, Equatable, Sendable {
      enum Layer: String, Decodable, Sendable { case menu, confirm }
      let mealId: String
      let layer: Layer
    }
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

  /// Finds the visible destination for a bookmark, including a photo that became part of a group.
  func reviewDestination(_ bookmark: DaysReviewBookmark) -> DaysReviewBookmark? {
    let dishID = bookmark.dishID.map { dishLeads[$0] ?? $0 }
    if let (_, meal) = meal(id: mealTargets[bookmark.mealID] ?? bookmark.mealID) {
      return .init(mealID: meal.id, dishID: meal.dishes.first { $0.id == dishID }?.id)
    }
    guard let dishID else { return nil }
    let meals = days.lazy.flatMap(\.meals)
    let meal =
      meals.first { $0.dishes.contains { $0.id == dishID } }
      ?? undated?.first { $0.dishes.contains { $0.id == dishID } }
    return meal.map { .init(mealID: $0.id, dishID: dishID) }
  }
}

nonisolated struct DaysReviewBookmark: Codable, Equatable, Sendable {
  let mealID: String
  var dishID: String?
}

typealias DaysImage = (DaysPhoto, _ print: Bool) -> UIImage?
nonisolated enum DaysPhotoQuality: Sendable { case tray, detail, focused }

typealias DaysPhotoLoader = @Sendable (DaysPhoto, DaysPhotoQuality) async -> DaysLoadedPhoto?

nonisolated struct DaysLoadedPhoto: Sendable {
  let image: CGImage
  /// How light it is from its top to its bottom, where the clock may lie on it.
  var light: [Double]?

  /// Measures the outer thirds of the photo, in strips. The middle lies under the camera.
  static func light(of image: CGImage) -> [Double]? {
    let strips = 24
    let columns = [0, 1, 4, 5]
    guard let linear = CGColorSpace(name: CGColorSpace.linearSRGB),
      let context = CGContext(
        data: nil, width: 6, height: strips, bitsPerComponent: 8, bytesPerRow: 24, space: linear,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let data = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: 6, height: strips))
    return (0..<strips).map { strip in
      columns.reduce(0.0) { sum, column in
        let pixel = strip * 24 + column * 4
        return sum + 0.2126 * Double(data[pixel]) + 0.7152 * Double(data[pixel + 1])
          + 0.0722 * Double(data[pixel + 2])
      } / (Double(columns.count) * 255)
    }
  }
}

struct DaysViewport: Equatable {
  var visible: [DaysDish] = []
  var observed: [DaysDish] = []
  var nearby: [DaysDish] = []
  var fast = false
}
