import Foundation

/// The foreground clock is shared across windows and stays fixed during transient inactivity.
public struct RecordBandForeground: Equatable, Sendable {
  public struct Entry: Equatable, Sendable {
    public let id: UInt64
    public let atMs: Int64
    public let offsetMinutes: Int
  }

  public private(set) var entry: Entry?
  private var lastID: UInt64 = 0

  public init() {}

  public mutating func setActive(atMs: Int64, offsetMinutes: Int) {
    guard entry == nil else { return }
    lastID += 1
    entry = .init(id: lastID, atMs: atMs, offsetMinutes: offsetMinutes)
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

  public mutating func bandChanged(to mealID: UUID?) {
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

public enum RecordStripPrintBudget {
  public static func count(
    available: Int, room: CGFloat, widestLine: CGFloat, protectedCaption: CGFloat, keepsNewest: Bool
  ) -> Int {
    guard available > 0 else { return 0 }
    for count in stride(from: min(3, available), through: 1, by: -1) {
      if 42 + CGFloat(count - 1) * 10 + widestLine <= room { return count }
    }
    return keepsNewest || 42 + protectedCaption <= room ? 1 : 0
  }
}
