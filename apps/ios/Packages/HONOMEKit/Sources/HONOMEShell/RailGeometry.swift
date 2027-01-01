import Foundation

/// Resolves a control's bounds against reserved regions in the same coordinate space.
public enum RailGeometry {
  /// Returns the first center at or below the preferred frame with clearance from every region.
  /// A control that would extend outside the display has no position.
  public static func center(
    of preferredFrame: CGRect, in bounds: CGRect, avoiding occlusions: [CGRect],
    clearance: CGFloat
  ) -> CGPoint? {
    var control = preferredFrame
    for region in occlusions.sorted(by: { $0.minY < $1.minY }) where !region.isEmpty {
      let occupied = region.insetBy(dx: -clearance, dy: -clearance)
      if control.intersects(occupied) { control.origin.y = occupied.maxY }
    }
    guard bounds.contains(control) else { return nil }
    return CGPoint(x: control.midX, y: control.midY)
  }
}
