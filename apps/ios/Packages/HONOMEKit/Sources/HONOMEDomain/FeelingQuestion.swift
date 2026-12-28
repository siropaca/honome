import Foundation

private let dayMs: Int64 = 24 * 60 * 60 * 1000

public struct FeelingQuestionItem: Codable, Sendable {
  public let id: String
  public let atMs: Int64
  public let name: String?
  public let answer: FeelingAnswer?

  public init(id: String, atMs: Int64, name: String? = nil, answer: FeelingAnswer? = nil) {
    self.id = id
    self.atMs = atMs
    self.name = name
    self.answer = answer
  }
}

public struct FeelingQuestionState: Codable, Sendable {
  public let mealId: String
  public let askedAtMs: Int64
  public let offsetMin: Int
  public let endedAtMs: Int64?

  public init(mealId: String, askedAtMs: Int64, offsetMin: Int, endedAtMs: Int64? = nil) {
    self.mealId = mealId
    self.askedAtMs = askedAtMs
    self.offsetMin = offsetMin
    self.endedAtMs = endedAtMs
  }
}

public struct FeelingQuestionInput: Codable, Sendable {
  public enum Band: String, Codable, Sendable { case empty, current, previous }

  public let nowMs: Int64
  public let candidateMealId: String?
  public let band: Band
  public let mealId: String?
  public let canShow: Bool
  public let items: [FeelingQuestionItem]
  public let ratedNames: [String]
  public let question: FeelingQuestionState?
  public let startedHere: Bool
  public let answeredAtMs: Int64?
  public let nextDayAtMs: Int64
  public let refreshAtMs: Int64?

  public init(
    nowMs: Int64, candidateMealId: String? = nil, band: Band, mealId: String? = nil,
    canShow: Bool, items: [FeelingQuestionItem], ratedNames: [String],
    question: FeelingQuestionState? = nil, startedHere: Bool, answeredAtMs: Int64? = nil,
    nextDayAtMs: Int64, refreshAtMs: Int64? = nil
  ) {
    self.nowMs = nowMs
    self.candidateMealId = candidateMealId
    self.band = band
    self.mealId = mealId
    self.canShow = canShow
    self.items = items
    self.ratedNames = ratedNames
    self.question = question
    self.startedHere = startedHere
    self.answeredAtMs = answeredAtMs
    self.nextDayAtMs = nextDayAtMs
    self.refreshAtMs = refreshAtMs
  }
}

public struct FeelingQuestionResult: Codable, Equatable, Sendable {
  public enum Display: String, Codable, Sendable { case none, start, `continue` }

  public struct End: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case answered, dayChanged }
    public let mealId: String
    public let endedAtMs: Int64
    public let reason: Reason
  }

  public let display: Display
  public let mealId: String?
  public let itemId: String?
  public let end: End?
  public let refreshAtMs: Int64?

  private enum CodingKeys: String, CodingKey { case display, mealId, itemId, end, refreshAtMs }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(display, forKey: .display)
    try container.encode(mealId, forKey: .mealId)
    try container.encode(itemId, forKey: .itemId)
    try container.encode(end, forKey: .end)
    try container.encode(refreshAtMs, forKey: .refreshAtMs)
  }
}

package func feelingQuestionDayEnd(_ question: FeelingQuestionState) -> Int64? {
  let offsetFromDayStart = (Int64(question.offsetMin) - Int64(dayStartHour) * 60) * 60_000
  let shifted = (question.askedAtMs % dayMs) + offsetFromDayStart
  let elapsed = ((shifted % dayMs) + dayMs) % dayMs
  let (at, overflow) = question.askedAtMs.addingReportingOverflow(dayMs - elapsed)
  return overflow ? nil : at
}

private func questionEnd(_ input: FeelingQuestionInput, dayEndAtMs: Int64?) -> FeelingQuestionResult
  .End?
{
  guard let question = input.question, question.endedAtMs == nil else { return nil }
  let answer = input.answeredAtMs.map { max($0, question.askedAtMs) }
  if let dayEndAtMs, dayEndAtMs <= input.nowMs, answer.map({ dayEndAtMs < $0 }) != false {
    return .init(mealId: question.mealId, endedAtMs: dayEndAtMs, reason: .dayChanged)
  }
  return answer.map { .init(mealId: question.mealId, endedAtMs: $0, reason: .answered) }
}

/// Decides the question for the previous meal captured at foreground entry. Names are pretrimmed.
public func feelingQuestion(_ input: FeelingQuestionInput) -> FeelingQuestionResult {
  let dayEndAtMs = input.question.flatMap(feelingQuestionDayEnd)
  let end = questionEnd(input, dayEndAtMs: dayEndAtMs)
  let firstAtMs = input.items.lazy.map(\.atMs).min()
  let waitingForEnd = input.question != nil && input.question?.endedAtMs == nil && end == nil
  let isCandidate =
    input.band == .previous && input.mealId != nil && input.mealId == input.candidateMealId
  let expiresAt = firstAtMs.flatMap { first -> Int64? in
    let (at, overflow) = first.addingReportingOverflow(7 * dayMs + 1)
    return overflow ? nil : at
  }
  let recent =
    firstAtMs.map { $0 <= input.nowMs } == true && expiresAt.map { input.nowMs < $0 } != false
  let allowed =
    if let question = input.question {
      waitingForEnd && input.startedHere && question.mealId == input.mealId
    } else {
      input.nextDayAtMs > input.nowMs
    }
  var display: FeelingQuestionResult.Display = .none
  if input.canShow, isCandidate, recent, allowed,
    !input.items.contains(where: { $0.answer?.feeling != nil })
  {
    let known = Set(input.ratedNames.map { Data($0.utf8) })
    if input.items.contains(where: { item in
      guard item.answer == nil else { return false }
      guard let name = item.name, !name.isEmpty else { return true }
      return !known.contains(Data(name.utf8))
    }) {
      display = input.question == nil ? .start : .continue
    }
  }
  let upcoming = [
    input.refreshAtMs, isCandidate && recent ? expiresAt : nil,
    waitingForEnd ? dayEndAtMs : nil,
    display == .start ? input.nextDayAtMs : nil,
  ].compactMap { $0 }.filter { $0 > input.nowMs }.min()
  return .init(
    display: display, mealId: display == .none ? nil : input.mealId,
    itemId: display != .none && input.items.count == 1 ? input.items.first?.id : nil,
    end: end, refreshAtMs: upcoming)
}
