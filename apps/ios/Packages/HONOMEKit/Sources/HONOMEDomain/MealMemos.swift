public struct MealMemoEdit: Codable, Equatable, Sendable {
  public let op: String
  public let changedAt: Int64
  public let value: String?

  public init(op: String, changedAt: Int64, value: String?) {
    self.op = op
    self.changedAt = changedAt
    self.value = value
  }
}

public func resolveMealMemo(_ edits: [MealMemoEdit]) -> MealMemoEdit? {
  edits.max { ($0.changedAt, $0.op) < ($1.changedAt, $1.op) }
}

public func normalizeMealMemo(_ input: String) throws -> String? {
  try normalizeItemMemo(input)
}

/// Puts the whole memo on one line: lines are joined by a space, and blank ones are left out.
public func mealMemoExcerpt(_ value: String?) -> String? {
  let lines = (value ?? "").unicodeScalars.split(separator: "\n").map { recordTrim(String($0)) }
  let line = lines.filter { !$0.isEmpty }.joined(separator: " ")
  return line.isEmpty ? nil : line
}
