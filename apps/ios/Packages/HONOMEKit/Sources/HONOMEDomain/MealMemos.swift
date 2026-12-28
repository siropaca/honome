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

public func mealMemoExcerpt(_ value: String?) -> String? {
  guard let value, !value.isEmpty else { return nil }
  let scalars = value.unicodeScalars
  guard let end = scalars.firstIndex(where: { [10, 0x3002, 0xFF01, 0xFF1F].contains($0.value) })
  else { return value }
  let boundary = scalars[end].value == 10 ? end : scalars.index(after: end)
  return boundary == scalars.startIndex ? nil : String(scalars[..<boundary])
}
