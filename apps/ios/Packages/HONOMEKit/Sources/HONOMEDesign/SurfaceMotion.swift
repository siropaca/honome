import CoreGraphics
import Foundation

/// Geometry and timing shared by the recording surfaces.
public enum SurfaceMotion {
  public static let fadeSeconds = Tokens.Motion.reducedMotionFadeMs / 1000
  public static let flightSeconds = Tokens.Motion.SheetMotion.openMs / 1000

  /// The sheet cannot move above its resting position.
  public static func downwardOffset(_ translation: CGFloat) -> CGFloat { max(0, translation) }

  /// A downward pull closes after sufficient travel or momentum.
  public static func dismisses(distance: CGFloat, velocity: CGFloat) -> Bool {
    distance > 90 || (distance > 12 && velocity > 500)
  }

  /// Maps release velocity onto the first control point of a monotone ease-out curve.
  public static func departureControl(velocity: CGFloat, distance: CGFloat, duration: TimeInterval)
    -> Double
  {
    guard distance > 0 else { return 0 }
    return min(1, max(0, Double(velocity / distance) * duration * 0.2))
  }

  /// Centers the drawn image within its viewport without changing its aspect.
  public static func fittedPhoto(_ size: CGSize, in bounds: CGRect) -> CGRect {
    guard size.width > 0, size.height > 0, !bounds.isEmpty else { return bounds }
    let scale = min(bounds.width / size.width, bounds.height / size.height)
    let width = size.width * scale
    let height = size.height * scale
    return CGRect(
      x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
  }

  /// Deducts only the time spent visible and untouched.
  public static func toastRemaining(
    _ remaining: TimeInterval, since start: TimeInterval, now: TimeInterval
  ) -> TimeInterval {
    max(0, remaining - max(0, now - start))
  }
}

/// A notice shared by account pages and the tab shell.
public struct AppNotice: Equatable, Identifiable {
  public enum Ground { case page, photo }

  public let id: UUID
  public let message: LocalizedStringResource
  public let text: String?
  public let detail: LocalizedStringResource?
  public let timed: Bool
  public let ground: Ground
  public let writtenAt: TimeInterval
  public let clock = ToastClock()

  /// Captures the ordering of successive notices at their originating operation.
  public init(
    id: UUID = UUID(), message: LocalizedStringResource, text: String? = nil,
    detail: LocalizedStringResource? = nil, timed: Bool = false, ground: Ground = .page
  ) {
    self.id = id
    self.message = message
    self.text = text
    self.detail = detail
    self.timed = timed
    self.ground = ground
    writtenAt = ProcessInfo.processInfo.systemUptime
  }

  public static func == (left: Self, right: Self) -> Bool { left.id == right.id }
}

/// Keeps the visible time with the notice as its view comes and goes.
@MainActor public final class ToastClock {
  public struct Run {
    fileprivate let id: UUID
    public let remaining: TimeInterval
  }

  private var remaining = Tokens.Motion.toastMs / 1000
  private var active: (id: UUID, started: TimeInterval)?

  public nonisolated init() {}

  /// Transfers the timer to the current view without charging time while hidden.
  public func resume(at now: TimeInterval) -> Run {
    if let active {
      remaining = SurfaceMotion.toastRemaining(remaining, since: active.started, now: now)
    }
    let run = Run(id: UUID(), remaining: remaining)
    active = (run.id, now)
    return run
  }

  /// Ignores cancellation delivered after a different view has resumed the notice.
  public func pause(_ run: Run, at now: TimeInterval) {
    guard let active, active.id == run.id else { return }
    remaining = SurfaceMotion.toastRemaining(remaining, since: active.started, now: now)
    self.active = nil
  }
}
