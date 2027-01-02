import Foundation

public enum Feeling: String, Codable, Sendable {
  case love, like, okay, notForMe
}

/// A saved answer can be a rating or a decision to leave the item unrated.
public enum FeelingAnswer: String, Codable, Sendable {
  case love, like, okay, notForMe, declined

  public init(_ feeling: Feeling) {
    self =
      switch feeling {
      case .love: .love
      case .like: .like
      case .okay: .okay
      case .notForMe: .notForMe
      }
  }

  public var feeling: Feeling? { Feeling(rawValue: rawValue) }
}

/// The presence of a field records an edit, including an explicit clear.
public struct ItemEditValue<Value: Codable & Sendable>: Codable, Sendable {
  public let value: Value?

  public init(value: Value?) { self.value = value }

  private enum CodingKeys: String, CodingKey { case value }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    value = try container.decode(Value?.self, forKey: .value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(value, forKey: .value)
  }
}

public struct ItemFeelingEdit<Instant: Codable & Sendable>: Codable, Sendable {
  public let answer: FeelingAnswer?
  public var value: Feeling? { answer?.feeling }
  public let answeredAt: Instant
  public let surface: String

  public init(value: Feeling?, answeredAt: Instant, surface: String) {
    self.init(answer: value.map(FeelingAnswer.init), answeredAt: answeredAt, surface: surface)
  }

  public init(answer: FeelingAnswer?, answeredAt: Instant, surface: String) {
    self.answer = answer
    self.answeredAt = answeredAt
    self.surface = surface
  }

  private enum CodingKeys: String, CodingKey { case value, answeredAt, surface }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    answer = try container.decode(FeelingAnswer?.self, forKey: .value)
    answeredAt = try container.decode(Instant.self, forKey: .answeredAt)
    surface = try container.decode(String.self, forKey: .surface)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(answer, forKey: .value)
    try container.encode(answeredAt, forKey: .answeredAt)
    try container.encode(surface, forKey: .surface)
  }
}

/// A single item's edit, represented on the integer clock used by the shared rules.
public struct ItemEdit: Decodable, Sendable {
  public let op: String
  public let changedAt: Int64
  public let name: ItemEditValue<String>?
  public let memo: ItemEditValue<String>?
  public let feeling: ItemFeelingEdit<Int64>?

  public init(
    op: String, changedAt: Int64, name: ItemEditValue<String>? = nil,
    memo: ItemEditValue<String>? = nil, feeling: ItemFeelingEdit<Int64>? = nil
  ) {
    self.op = op
    self.changedAt = changedAt
    self.name = name
    self.memo = memo
    self.feeling = feeling
  }

  fileprivate func follows(_ previous: Self?) -> Bool {
    guard let previous else { return true }
    return changedAt > previous.changedAt || (changedAt == previous.changedAt && op > previous.op)
  }
}

public struct CurrentItemField<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable
{
  public let value: Value?
  public let changedAt: Int64?

  public init(value: Value? = nil, changedAt: Int64? = nil) {
    self.value = value
    self.changedAt = changedAt
  }
}

public struct CurrentItemFeeling: Codable, Equatable, Sendable {
  public let answer: FeelingAnswer?
  public var value: Feeling? { answer?.feeling }
  public let changedAt: Int64?
  public let answeredAt: Int64?

  public init(value: Feeling? = nil, changedAt: Int64? = nil, answeredAt: Int64? = nil) {
    self.init(answer: value.map(FeelingAnswer.init), changedAt: changedAt, answeredAt: answeredAt)
  }

  public init(answer: FeelingAnswer?, changedAt: Int64? = nil, answeredAt: Int64? = nil) {
    self.answer = answer
    self.changedAt = changedAt
    self.answeredAt = answeredAt
  }

  private enum CodingKeys: String, CodingKey {
    case answer = "value"
    case changedAt, answeredAt
  }
}

public struct CurrentItemFields: Codable, Equatable, Sendable {
  public let name: CurrentItemField<String>
  public let memo: CurrentItemField<String>
  public let feeling: CurrentItemFeeling

  public init(
    name: CurrentItemField<String> = .init(), memo: CurrentItemField<String> = .init(),
    feeling: CurrentItemFeeling = .init()
  ) {
    self.name = name
    self.memo = memo
    self.feeling = feeling
  }
}

/// Picks the winning edit independently for each field, as in packages/domain/src/itemEdits.ts.
public func resolveItemEdits(_ edits: [ItemEdit]) -> CurrentItemFields {
  var name: ItemEdit?
  var memo: ItemEdit?
  var feeling: ItemEdit?
  for edit in edits {
    if edit.name != nil, edit.follows(name) { name = edit }
    if edit.memo != nil, edit.follows(memo) { memo = edit }
    if edit.feeling != nil, edit.follows(feeling) { feeling = edit }
  }
  return .init(
    name: .init(value: name?.name?.value, changedAt: name?.changedAt),
    memo: .init(value: memo?.memo?.value, changedAt: memo?.changedAt),
    feeling: .init(
      answer: feeling?.feeling?.answer, changedAt: feeling?.changedAt,
      answeredAt: feeling?.feeling?.answeredAt))
}

public enum ItemEditValueError: Error, Equatable {
  case invalidText, clockOverflow
}

/// Advances past the last timestamps observed when opening the fields being written.
public func nextItemEditChangedAt(nowMs: Int64, observedChangedAt: [Int64?]) throws -> Int64 {
  guard let latest = observedChangedAt.compactMap({ $0 }).max() else { return nowMs }
  let (next, overflow) = latest.addingReportingOverflow(1)
  guard !overflow else { throw ItemEditValueError.clockOverflow }
  return max(nowMs, next)
}

/// Preserves the exact code points of the name after applying ECMAScript's trim.
public func normalizeItemName(_ input: String, unnamedLabel: String) throws -> String? {
  try requireItemText(input)
  let name = recordTrim(singleLineItemName(input))
  return name.isEmpty || name.utf8.elementsEqual(unnamedLabel.utf8) ? nil : name
}

/// Folds line breaks to spaces without trimming an in-progress edit.
public func singleLineItemName(_ input: String) -> String {
  input.replacingOccurrences(
    of: "[\\r\\n\\u2028\\u2029]+", with: " ", options: .regularExpression)
}

/// The original text stays in the editor when it is too large to save.
public let itemEditTextByteLimit = 65_536

/// Folds line endings while preserving whitespace, including whitespace-only memos.
public func normalizeItemMemo(_ input: String) throws -> String? {
  try requireItemText(input)
  guard !input.isEmpty else { return nil }
  return input.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
    .replacingOccurrences(of: "\r", with: "\n", options: .literal)
    .replacingOccurrences(of: "\u{2028}", with: "\n", options: .literal)
    .replacingOccurrences(of: "\u{2029}", with: "\n", options: .literal)
}

/// The memo as a screen shows it: blank space and lines at its end stay in the record only.
public func displayedMemo(_ value: String?) -> String? {
  guard let scalars = value?.unicodeScalars,
    let end = scalars.lastIndex(where: { !recordTrimSpace.contains($0) })
  else { return nil }
  return String(scalars[...end])
}

/// The memo to keep for a card's text: the stored one as it is while its shown text is untouched,
/// so that opening and saving a card never counts as writing the memo.
public func storedMemo(shown: String, start: String?) -> String {
  shown.utf8.elementsEqual((displayedMemo(start) ?? "").utf8) ? start ?? "" : shown
}

public enum MemoCompletion: Equatable, Sendable {
  case unchanged, tooLong, invalidText
  case changed(String?)
}

/// Finalizes either kind of memo when the user presses Done.
public func finalizeMemo(_ input: String, previous: String?) -> MemoCompletion {
  let original = previous ?? ""
  if input.utf8.elementsEqual(original.utf8) { return .unchanged }
  let normalized: String
  do {
    normalized = try normalizeItemMemo(input) ?? ""
  } catch {
    return .invalidText
  }
  let trimmed = displayedMemo(normalized) ?? ""
  if trimmed.utf8.elementsEqual(original.utf8) { return .unchanged }
  if trimmed.utf8.count > itemEditTextByteLimit { return .tooLong }
  return .changed(trimmed.isEmpty ? nil : trimmed)
}

/// Swift strings contain Unicode scalars, so only NUL needs an additional check.
private func requireItemText(_ text: String) throws {
  guard !text.utf8.contains(0) else { throw ItemEditValueError.invalidText }
}
