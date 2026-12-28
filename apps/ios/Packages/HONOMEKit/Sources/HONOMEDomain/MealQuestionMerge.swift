public enum MealQuestionReason: String, Codable, Sendable {
  case opened, answered, dayChanged

  fileprivate var priority: Int {
    switch self {
    case .opened: 0
    case .answered: 1
    case .dayChanged: 2
    }
  }
}

public struct MealQuestionEnd: Codable, Equatable, Sendable {
  public let endedAtMs: Int64
  public let reason: MealQuestionReason

  public init(endedAtMs: Int64, reason: MealQuestionReason) {
    self.endedAtMs = endedAtMs
    self.reason = reason
  }
}

public struct MealQuestionState: Codable, Equatable, Sendable {
  public let askedAtMs: Int64
  public let offsetMin: Int
  public let end: MealQuestionEnd?

  public init(askedAtMs: Int64, offsetMin: Int, end: MealQuestionEnd? = nil) {
    self.askedAtMs = askedAtMs
    self.offsetMin = offsetMin
    self.end = end
  }
}

private func firstEnd(_ left: MealQuestionEnd?, _ right: MealQuestionEnd?) -> MealQuestionEnd? {
  guard let left else { return right }
  guard let right else { return left }
  return (left.endedAtMs, left.reason.priority) <= (right.endedAtMs, right.reason.priority)
    ? left : right
}

/// Takes the earliest start and end independently, keeping each time with its associated value.
public func mergeMealQuestion(
  _ left: MealQuestionState?, _ right: MealQuestionState?
) -> MealQuestionState? {
  guard let left else { return right }
  guard let right else { return left }
  let start =
    (left.askedAtMs, left.offsetMin) <= (right.askedAtMs, right.offsetMin) ? left : right
  return MealQuestionState(
    askedAtMs: start.askedAtMs, offsetMin: start.offsetMin,
    end: firstEnd(left.end, right.end))
}
