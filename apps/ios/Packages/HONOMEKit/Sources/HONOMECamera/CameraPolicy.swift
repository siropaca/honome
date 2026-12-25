import CoreGraphics
import Foundation

/// Capture settings shared by the camera and its tests.
public enum CameraPolicy {
  public struct Dimensions: Equatable, Sendable {
    public let width: Int
    public let height: Int

    /// Records the native pixel dimensions.
    public init(width: Int, height: Int) {
      self.width = width
      self.height = height
    }
  }

  /// Chooses the largest supported native 4:3 size within the original limit.
  public static func dimensions(from supported: [Dimensions]) -> Dimensions? {
    supported.filter {
      $0.width > 0 && $0.height > 0 && $0.width <= 4032 && $0.height <= 3024
        && $0.width * 3 == $0.height * 4
    }.max { $0.width < $1.width }
  }

  /// Finds the zoom factor corresponding to the virtual camera's wide lens.
  public static func standardZoom(
    ultraWideThenWide: Bool, switches: [CGFloat], range: ClosedRange<CGFloat>
  ) -> CGFloat? {
    guard ultraWideThenWide, let first = switches.first, range.contains(first) else { return nil }
    return first
  }

  /// Applies user zoom as a multiple of the standard field of view.
  public static func zoom(magnification: CGFloat, base: CGFloat, maximum: CGFloat) -> CGFloat {
    min(maximum, base * min(6, max(1, magnification)))
  }

  /// Leaves space for two originals and metadata, permitting the write when capacity is unknown.
  public static func hasCapacity(_ available: Int64?, recentLargest: Int64?) -> Bool {
    guard let available else { return true }
    let mib: Int64 = 1_048_576
    let estimate = max(24 * mib, recentLargest ?? 0)
    return available >= 32 * mib && (available - 32 * mib) / 2 >= estimate
  }
}
