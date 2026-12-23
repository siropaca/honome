/// Time and pause policy shared by the welcome clock and its tests. All times are in seconds.
public struct WelcomePlayback: Sendable {
  public enum Reason: Hashable, Sendable, CaseIterable {
    case manual, signingIn, background, reduceMotion, voiceOver, largeText, noFilm
    case autoplayDisabled, thermal

    var canOverride: Bool {
      self == .autoplayDisabled || self == .thermal
    }

    var isLatched: Bool {
      switch self {
      case .manual, .reduceMotion, .voiceOver, .largeText, .noFilm: true
      case .signingIn, .background, .autoplayDisabled, .thermal: false
      }
    }
  }

  public private(set) var reasons: Set<Reason> = []
  public private(set) var time: Double = 0
  public let fixed: Bool
  private let start: Double
  private var overrideWhileActive: Set<Reason> = []
  private var pause: Double?
  private var pin: WelcomePin?
  private var priorTick: Double?

  /// Starts from the launch screen's opening, or, when the launch screen is not what was on
  /// screen before (after signing out), from the first dish of the next round.
  public init(
    pinned: Double? = nil, skippingOpening: Bool = false, initiallyStopped: Set<Reason> = []
  ) {
    fixed = pinned != nil
    start = skippingOpening ? WelcomeFilm.roundStart : 0
    time = start
    reasons = initiallyStopped
    if let pinned {
      time = pinned
    } else if !reasons.isEmpty {
      time = WelcomeFilm.stillTime
      pause = time
    }
  }

  public var frame: WelcomeFrame {
    var frame = welcomeFrame(time, pausedAt: pause ?? .infinity, pin: pin)
    if !isPlaying {
      for index in frame.cards.indices {
        frame.cards[index].plays = false
        frame.cards[index].rate = 0
      }
    }
    return frame
  }

  public var needsTicks: Bool {
    !fixed && (pause.map { time < restEnd($0, pin: pin) } ?? true)
  }
  public var isPlaying: Bool { !fixed && reasons.isEmpty }

  public var canPlayByHand: Bool {
    !fixed && (reasons.contains(.manual) || reasons.contains(where: \.canOverride))
      && reasons.allSatisfy { $0 == .manual || $0.canOverride }
  }

  public mutating func tick(at stamp: Double) {
    guard !fixed else { return }
    defer { priorTick = stamp }
    guard let priorTick else { return }
    let next = time + max(0, stamp - priorTick)
    if let pause { time = min(next, restEnd(pause, pin: pin)) } else { time = next }
  }

  public mutating func resetTimestamp() { priorTick = nil }

  public mutating func stop(_ reason: Reason) {
    guard !overrideWhileActive.contains(reason) else { return }
    if reasons.insert(reason).inserted && pause == nil && !fixed { pause = time }
    // A reason that already applies before the first frame starts from the sample still.
    if !fixed, priorTick == nil, time == start, reason != .background, reason != .manual {
      time = WelcomeFilm.stillTime
      pause = time
    }
  }

  public mutating func resume(_ reason: Reason) {
    overrideWhileActive.remove(reason)
    guard !reason.isLatched else { return }
    reasons.remove(reason)
    restartIfReady()
  }

  public mutating func playByHand() {
    guard canPlayByHand else { return }
    overrideWhileActive.formUnion(reasons.filter(\.canOverride))
    reasons.remove(.manual)
    reasons.subtract(overrideWhileActive)
    restartIfReady()
  }

  private mutating func restartIfReady() {
    guard reasons.isEmpty, let pause, !fixed else { return }
    let rest = restEnd(pause, pin: pin)
    if let pin, pause < pin.until {
      self.pin = pin
    } else if time >= rest {
      pin = WelcomePin(resumingFrom: pause)
    }
    time = pause
    self.pause = nil
    priorTick = nil
  }
}
