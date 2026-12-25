import Foundation

/// Tracks animations independently of the record flow and its next shutter.
public struct RecordFlights {
  public enum Start: Equatable { case animate, land }
  public private(set) var moving: [UUID] = []

  /// Starts with no moving prints.
  public init() {}

  /// Reduced motion lands immediately; a normal save adds only this print to the overlay.
  public mutating func start(_ id: UUID, reduceMotion: Bool) -> Start {
    if reduceMotion { return .land }
    if !moving.contains(id) { moving.append(id) }
    return .animate
  }

  /// Consumes the matching completion, even if a later save is already flying.
  @discardableResult
  public mutating func land(_ id: UUID) -> Bool {
    guard let index = moving.firstIndex(of: id) else { return false }
    moving.remove(at: index)
    return true
  }
}
