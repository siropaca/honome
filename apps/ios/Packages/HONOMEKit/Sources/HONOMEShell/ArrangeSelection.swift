import Foundation

/// The transient selection in an arrangement sheet, in the order of its opening snapshot.
public struct ArrangeSelection {
  public enum Scope: Equatable {
    case none, partial, all
  }

  public enum Question: Hashable, Sendable {
    case place(other: UUID)
    case name
  }

  private let dishes: [UUID]
  private var chosen: Set<UUID>
  public private(set) var folded: Bool
  public private(set) var question: Question?

  public init(
    dishes: [UUID], selected: [UUID] = [], folded: Bool = false, question: Question? = nil
  ) {
    self.dishes = dishes
    chosen = Set(selected).intersection(dishes)
    self.folded = folded && !chosen.isEmpty
    self.question = question
  }

  public var selected: [UUID] { dishes.filter(chosen.contains) }

  public var scope: Scope {
    guard !chosen.isEmpty else { return .none }
    return chosen.count == dishes.count ? .all : .partial
  }

  public func contains(_ id: UUID) -> Bool {
    chosen.contains(id)
  }

  /// Returns whether this tap newly selected a dish and may need to bring it into view.
  @discardableResult
  public mutating func toggle(_ id: UUID) -> Bool {
    guard question == nil, dishes.contains(id) else { return false }
    if chosen.remove(id) != nil {
      if chosen.isEmpty { folded = false }
      return false
    }
    chosen.insert(id)
    return true
  }

  public mutating func ask(_ question: Question) {
    guard self.question == nil else { return }
    self.question = question
  }

  public mutating func back() {
    question = nil
  }

  public mutating func setFolded(_ folded: Bool) {
    guard question == nil, !chosen.isEmpty else { return }
    self.folded = folded
  }
}
