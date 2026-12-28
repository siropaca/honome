/// Tracks the tap lost to stopping momentum and the lifetime of a held month control.
public struct DaysThumbInteraction {
  private enum Phase { case idle, interruptedTap, held }
  private var phase: Phase = .idle

  public init() {}

  public mutating func begin(stoppedMomentum: Bool) {
    phase = stoppedMomentum ? .interruptedTap : .idle
  }

  public mutating func startHold() { phase = .held }

  public mutating func endTap() -> Bool {
    guard phase == .interruptedTap else { return false }
    phase = .idle
    return true
  }

  public mutating func endHold() -> Bool {
    guard phase == .held else { return false }
    phase = .idle
    return true
  }

  /// Returns whether UIKit must deliver the release while cancelling this touch sequence.
  public mutating func reset() -> Bool {
    let released = phase == .held
    phase = .idle
    return released
  }
}

/// Defers structural layout during a gesture and keeps the newest structure for its end.
public struct DaysListUpdates<Value: Equatable> {
  public enum Action: Equatable { case ignore, maskRemoved, apply }
  public private(set) var pending: Value?

  public init() {}

  public mutating func submit(_ next: Value, current: Value, moving: Bool) -> Action {
    guard next != pending, next != current || pending != nil else { return .ignore }
    pending = moving && next != current ? next : nil
    if moving { return .maskRemoved }
    return next == current ? .ignore : .apply
  }

  public mutating func takeWhenStill(moving: Bool) -> Value? {
    guard !moving else { return nil }
    defer { pending = nil }
    return pending
  }
}
