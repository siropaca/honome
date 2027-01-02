public struct RecordMealStart: Decodable, Sendable {
  public let mealId: String
  public let atMs: Int64?
  public let offsetMinutes: Int?
  public let wallTime: String?

  public init(mealId: String, atMs: Int64?, offsetMinutes: Int?, wallTime: String? = nil) {
    self.mealId = mealId
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.wallTime = wallTime
  }

  fileprivate var day: DayKey? {
    recordDayClock(atMs: atMs, offsetMinutes: offsetMinutes, wallTime: wallTime)?.day
  }
}

/// Finds the nearest earlier and later starts in the selected meal's capture day.
public func adjacentRecordMeals(mealId: String, complete: Bool, meals: [RecordMealStart])
  -> (previous: String?, next: String?)
{
  guard complete,
    let selected = meals.first(where: { $0.mealId == mealId }),
    let at = selected.atMs, let day = selected.day
  else { return (nil, nil) }
  let starts = meals.compactMap { meal -> (Int64, String)? in
    guard let at = meal.atMs, meal.day == day else { return nil }
    return (at, meal.mealId)
  }
  let key = (at, mealId)
  return (
    starts.filter { $0 < key }.max { $0 < $1 }?.1,
    starts.filter { $0 > key }.min { $0 < $1 }?.1
  )
}
