import Foundation

/// The pending measurement checkpoint the record owner can persist alongside a draft or item.
public struct FixWindow: Codable, Equatable, Sendable {
  private static let budget: TimeInterval = 15
  private static let wallLimit: TimeInterval = 120
  private static let stationarySampleGap: TimeInterval = 10
  public let capturedAt: Date
  public private(set) var best: CaptureLocation?
  public private(set) var startedAt: Date?
  public private(set) var isResolving = false
  private var anchor: CaptureLocation?
  private var secondsLeft: TimeInterval = Self.budget

  /// Seeds the search from the immediately preceding stream of foreground measurements.
  public init(capturedAt: Date, recent: [CaptureLocation], moving: Bool = false) {
    self.capturedAt = capturedAt
    let earlier = recent.filter { $0.measuredAt <= capturedAt }.sorted {
      $0.measuredAt < $1.measuredAt
    }
    let fresh = earlier.filter { capturedAt.timeIntervalSince($0.measuredAt) <= 10 }
    anchor = fresh.last
    for location in fresh { choose(location) }
    if best == nil, !moving, earlier.count >= 2, let latest = earlier.last {
      let previous = earlier[earlier.count - 2]
      if capturedAt.timeIntervalSince(latest.measuredAt) <= 60,
        (0...Self.stationarySampleGap).contains(
          latest.measuredAt.timeIntervalSince(previous.measuredAt)),
        latest.measuredAt > previous.measuredAt, previous.distance(to: latest) <= 25
      {
        anchor = latest
        best = latest
      }
    }
  }

  /// The first high-quality measurement near shutter time ends the active search.
  public var hasFreshPreciseFix: Bool {
    guard let best else { return false }
    return best.accuracy <= 25 && abs(best.measuredAt.timeIntervalSince(capturedAt)) <= 10
  }

  /// Offers a candidate after checking the measurement timestamp and movement from the shutter.
  public mutating func offer(_ location: CaptureLocation, receivedAt: Date) {
    guard !isResolving, location.measuredAt <= receivedAt,
      receivedAt >= capturedAt, receivedAt <= deadline,
      (-10...Self.wallLimit).contains(location.measuredAt.timeIntervalSince(capturedAt))
    else { return }
    if location.measuredAt >= capturedAt, let anchor {
      let distance = anchor.distance(to: location)
      guard distance <= 75 || distance <= anchor.accuracy + location.accuracy else { return }
    } else if anchor == nil, location.measuredAt <= capturedAt {
      anchor = location
    }
    choose(location)
  }

  /// Begins or continues the active-time budget without charging previous pauses.
  public mutating func resume(at now: Date) {
    if startedAt == nil && !expired(at: now) { startedAt = now }
  }

  /// Charges foreground time, including time since a persisted start after process death.
  public mutating func pause(at now: Date) {
    secondsLeft = remaining(at: now)
    startedAt = nil
  }

  /// Keeps the final location while the dictionary lookup is outstanding.
  public mutating func beginResolving(at now: Date) {
    pause(at: now)
    isResolving = true
  }

  /// Gives the active-time budget, excluding permissions and foreground suspensions.
  public func remaining(at now: Date) -> TimeInterval {
    guard let startedAt else { return secondsLeft }
    let elapsed = now.timeIntervalSince(startedAt)
    return elapsed < 0 ? 0 : max(0, secondsLeft - elapsed)
  }

  /// Gives the unconditional wall-clock limit for a measurement.
  public var deadline: Date { capturedAt.addingTimeInterval(Self.wallLimit) }

  /// The sooner of the active-time and wall-clock deadlines ends measurement.
  public func expired(at now: Date) -> Bool {
    now < capturedAt || now >= deadline || remaining(at: now) <= 0
  }

  /// Chooses by fresh window, then precision, then proximity in time to the shutter.
  private mutating func choose(_ candidate: CaptureLocation) {
    guard let best else {
      best = candidate
      return
    }
    let newAge = abs(candidate.measuredAt.timeIntervalSince(capturedAt))
    let oldAge = abs(best.measuredAt.timeIntervalSince(capturedAt))
    let newRank = (newAge <= 10 ? 0 : 1, candidate.accuracy, newAge)
    let oldRank = (oldAge <= 10 ? 0 : 1, best.accuracy, oldAge)
    if newRank < oldRank { self.best = candidate }
  }
}
