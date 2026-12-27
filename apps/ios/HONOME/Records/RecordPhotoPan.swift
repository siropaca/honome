import CoreGraphics
import Foundation
import HONOMEDesign

/// Restricts panning to the photo's overflow on each axis of the current display.
struct RecordPhotoPan: Equatable {
  let viewport: CGSize
  let photo: CGSize
  let baseY: CGFloat
  let zoom: CGFloat

  /// Keeps the centered composition on axes that do not fill the display.
  func clamped(_ offset: CGSize) -> CGSize {
    guard zoom > 1 else { return .zero }
    return CGSize(
      width: clamped(offset.width, coverage: photo.width * zoom - viewport.width, center: 0),
      height: clamped(offset.height, coverage: photo.height * zoom - viewport.height, center: baseY)
    )
  }

  /// Keeps both edges at or beyond the viewport when the image fills that axis.
  private func clamped(_ offset: CGFloat, coverage: CGFloat, center: CGFloat) -> CGFloat {
    guard coverage >= 0 else { return 0 }
    let limit = coverage / 2
    return min(limit, max(-limit, offset + center)) - center
  }
}

/// Treats every contact from the first touch to the final release as one gesture.
struct RecordPhotoGesture {
  struct Sample {
    let point: CGPoint
    let time: TimeInterval
  }

  private enum Phase {
    case idle
    case single(origin: CGPoint, last: Sample, velocity: CGFloat)
    case pinch(distance: CGFloat, zoom: CGFloat)
    case afterPinch
  }

  private var phase = Phase.idle
  private(set) var zoom: CGFloat = 1
  private(set) var offset: CGSize = .zero
  private(set) var pull: CGFloat = 0

  /// Tracks one finger until pinching takes over. A finger left after a pinch cannot dismiss.
  mutating func move(_ contacts: [Sample]) {
    guard let first = contacts.first else { return }
    if contacts.count > 1 {
      let second = contacts[1].point
      let distance = max(1, hypot(first.point.x - second.x, first.point.y - second.y))
      if case .pinch(let start, let previousZoom) = phase {
        zoom = min(4, max(1, previousZoom * distance / start))
      } else {
        phase = .pinch(distance: distance, zoom: zoom)
      }
      pull = 0
      return
    }
    switch phase {
    case .idle:
      phase = .single(origin: first.point, last: first, velocity: 0)
    case .single(let origin, let last, let velocity):
      let delta = first.point.y - last.point.y
      let elapsed = first.time - last.time
      let nextVelocity = elapsed > 0 ? delta / elapsed : velocity
      phase = .single(origin: origin, last: first, velocity: nextVelocity)
      if zoom > 1 {
        offset.width += first.point.x - last.point.x
        offset.height += delta
      } else {
        pull = SurfaceMotion.downwardOffset(first.point.y - origin.y)
      }
    case .pinch:
      phase = .afterPinch
    case .afterPinch:
      break
    }
  }

  /// Ends or cancels the whole gesture without deriving a new drag from the release event.
  mutating func finish(at time: TimeInterval?, cancelled: Bool) -> Bool {
    defer { phase = .idle }
    if !cancelled, zoom == 1, case .single(_, let last, let speed) = phase {
      let velocity = time.map { $0 - last.time <= 0.1 ? speed : 0 } ?? 0
      if SurfaceMotion.dismisses(distance: pull, velocity: velocity) { return true }
    }
    pull = 0
    return false
  }

  /// Prevents panning past the displayed photo, including after its viewport changes.
  mutating func constrain(to pan: RecordPhotoPan) {
    offset = pan.clamped(offset)
  }
}
