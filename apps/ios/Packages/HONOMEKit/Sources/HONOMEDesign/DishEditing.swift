import Foundation

/// The same touch-down guard is used by the card and by one panel opening.
public struct FeelingRepeatGuard {
  private var lastChoice: Duration?

  public init() {}

  public mutating func accept(repeating: Bool, beganAt: Duration, endedAt: Duration) -> Bool {
    if repeating, let lastChoice,
      beganAt - lastChoice <= .milliseconds(Tokens.Motion.DishFeelingMotion.repeatGuardMs)
    {
      return false
    }
    lastChoice = endedAt
    return true
  }
}

/// One panel opening. All times are offsets from the caller's monotonic clock.
public struct FeelingRound<Value: Equatable> {
  public struct Write: Equatable {
    public let id: Int
    public let value: Value?
    public let answeredAt: Int64
  }

  public static var pressGuard: Duration {
    .milliseconds(Tokens.Motion.DishFeelingMotion.pressGuardMs)
  }
  public static var chosenTime: Duration { .milliseconds(Tokens.Motion.DishFeelingMotion.chosenMs) }
  public let initial: Value?
  public private(set) var saved: Value?
  public private(set) var visible: Value?
  public private(set) var failed = false
  public private(set) var leaving = false
  public private(set) var deadline: Duration?
  private let openedAt: Duration
  private var pending: [Write] = []
  private var writing: Write?
  private var nextID = 0
  private var repeatGuard = FeelingRepeatGuard()

  public init(initial: Value?, openedAt: Duration) {
    self.initial = initial
    self.saved = initial
    self.visible = initial
    self.openedAt = openedAt
  }

  /// Guard the start of the press even if it is released after the delay.
  @discardableResult
  public mutating func choose(
    _ value: Value?, beganAt: Duration, endedAt: Duration, answeredAt: Int64
  ) -> Bool {
    guard !leaving, beganAt - openedAt > Self.pressGuard else { return false }
    let repeating = value != nil && value == visible
    guard repeatGuard.accept(repeating: repeating, beganAt: beganAt, endedAt: endedAt)
    else { return false }
    let next = repeating ? nil : value
    deadline = next == nil ? nil : endedAt + Self.chosenTime
    if failed || next != visible {
      visible = next
      nextID += 1
      pending.append(Write(id: nextID, value: next, answeredAt: answeredAt))
    }
    failed = false
    return true
  }

  /// The next write cannot overtake one already in progress.
  public mutating func beginWrite() -> Write? {
    guard writing == nil, !pending.isEmpty else { return nil }
    writing = pending.removeFirst()
    return writing
  }

  public mutating func finishWrite(_ id: Int?, succeeded: Bool) {
    guard let writing, writing.id == id else { return }
    self.writing = nil
    if succeeded {
      saved = writing.value
    } else {
      failed = true
      visible = saved
      pending.removeAll()
      deadline = nil
    }
  }

  public mutating func leave() { leaving = true }

  public func shouldClose(at now: Duration) -> Bool {
    guard writing == nil, pending.isEmpty else { return false }
    if leaving { return true }
    return !failed && deadline.map { now >= $0 } == true
  }
}

/// The only edits that cross the boundary between the two UIKit fields.
public enum DishTextEdit: Equatable {
  case system
  case focusMemo(utf16Offset: Int)
  case replaceName(String, utf16Offset: Int)
  case split(name: String, memo: String, utf16Offset: Int)

  public static func nameChange(
    name: String, memo: String, ranges: [NSRange], replacement: String, isReturn: Bool = false
  ) -> Self {
    let lines = nameLines(replacement)
    guard lines.count > 1 else { return .system }
    if isReturn, isSingleLineBreak(replacement) { return .focusMemo(utf16Offset: memo.utf16.count) }
    let ordered = ranges.sorted { $0.location < $1.location }
    let result = NSMutableString(string: name)
    var end = result.length
    for (index, range) in ordered.enumerated().reversed() {
      guard range.location >= 0, range.location <= end, range.length >= 0,
        range.length <= end - range.location
      else { return .system }
      result.replaceCharacters(in: range, with: index == 0 ? lines[0] : "")
      end = range.location
    }
    guard let first = ordered.first else { return .system }
    if lines.count == 2, lines[1].isEmpty {
      return .replaceName(result as String, utf16Offset: first.location + lines[0].utf16.count)
    }
    let inserted = lines.dropFirst().joined(separator: "\n")
    return .split(
      name: result as String,
      memo: memo.isEmpty ? inserted : inserted + "\n" + memo,
      utf16Offset: inserted.utf16.count)
  }

  /// UIKit can supply a single line break as either a keyboard action or a paste.
  public static func isSingleLineBreak(_ text: String) -> Bool {
    text == "\r\n" || (text.utf16.count == 1 && text.rangeOfCharacter(from: .newlines) != nil)
  }

  private static func nameLines(_ text: String) -> [String] {
    text.replacingOccurrences(of: "\r\n", with: "\n")
      .components(separatedBy: .newlines)
  }

  public enum History { case undo, redo }

  /// Walks past the transient state between the original edit and its two-field normalization.
  @MainActor
  public static func continueHistory(
    _ history: History, using manager: UndoManager, while nameHasLineBreak: () -> Bool
  ) {
    while nameHasLineBreak() {
      switch history {
      case .undo:
        guard manager.canUndo else { return }
        manager.undo()
      case .redo:
        guard manager.canRedo else { return }
        manager.redo()
      }
    }
  }

  public static func memoBackspace(memo: String, name: String) -> Int? {
    memo.isEmpty ? name.utf16.count : nil
  }
}
