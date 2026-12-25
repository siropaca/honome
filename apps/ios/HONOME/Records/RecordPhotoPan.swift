import CoreGraphics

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
