import Foundation

/// The foreground clock is shared across windows and stays fixed during transient inactivity.
public struct RecordBandForeground: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public let id: UInt64
    public let atMs: Int64
    public let offsetMinutes: Int
    public let beganAt: ContinuousClock.Instant
  }

  public private(set) var entry: Entry?
  private var lastID: UInt64 = 0

  public init() {}

  public mutating func setActive(atMs: Int64, offsetMinutes: Int) {
    guard entry == nil else { return }
    lastID += 1
    entry = .init(id: lastID, atMs: atMs, offsetMinutes: offsetMinutes, beganAt: .now)
  }

  public mutating func setBackground() {
    entry = nil
  }
}

/// Holds only the candidate captured at entry. A different band permanently retires it for that entry.
public struct RecordBandQuestionScope: Sendable {
  public private(set) var hasCaptured = false
  public private(set) var candidateID: UUID?

  public init() {}

  public mutating func capture(previousMealID: UUID?) {
    guard !hasCaptured else { return }
    hasCaptured = true
    candidateID = previousMealID
  }

  public mutating func bandChanged(
    to mealID: UUID?, readStartedAt: ContinuousClock.Instant, in entry: RecordBandForeground.Entry
  ) {
    guard readStartedAt >= entry.beganAt, hasCaptured else { return }
    if candidateID != mealID { candidateID = nil }
  }

  public func permits(mealID: UUID?, uncovered: Bool, notice: Bool) -> Bool {
    uncovered && !notice && mealID != nil && mealID == candidateID
  }

  /// Only an unchanged one-item meal can keep the suggestion to open the feeling picker.
  public static func itemToOpen(recommended: UUID?, items: [UUID]) -> UUID? {
    guard items.count == 1, items.first == recommended else { return nil }
    return recommended
  }
}

/// The current accessory inputs survive the removal of another identical placement.
public struct RecordBandQuestionSurfaces<Value: Equatable> {
  private var entries: [(id: UUID, value: Value)] = []

  public init() {}

  public var current: Value? { entries.last?.value }

  @discardableResult
  public mutating func update(_ value: Value?, for id: UUID) -> Bool {
    guard entries.first(where: { $0.id == id })?.value != value else { return false }
    let previous = current
    entries.removeAll { $0.id == id }
    if let value { entries.append((id, value)) }
    return previous != current
  }
}

public struct RecordBandAutoOpening {
  public private(set) var consumed = false

  public init() {}

  public mutating func consume() { consumed = true }

  public func permits(sceneActive: Bool, photoExpanded: Bool, cardPresented: Bool) -> Bool {
    !consumed && sceneActive && !photoExpanded && !cardPresented
  }
}

public enum RecordStripPrintBudget {
  public static let edge: CGFloat = 32
  public static let step: CGFloat = 10
  public static let textGap: CGFloat = 10

  /// Fits the largest possible stack without hiding the protected part of the caption.
  public static func count(
    available: Int, room: CGFloat, widestLine: CGFloat, protectedCaption: CGFloat, keepsNewest: Bool
  ) -> Int {
    guard available > 0 else { return 0 }
    for count in stride(from: min(3, available), through: 1, by: -1) {
      if edge + textGap + CGFloat(count - 1) * step + widestLine <= room { return count }
    }
    return keepsNewest || edge + textGap + protectedCaption <= room ? 1 : 0
  }
}
