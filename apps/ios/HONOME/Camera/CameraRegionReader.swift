import HONOMECamera
import SwiftUI
import UIKit

/// The regions are expressed in the full camera view's own coordinate space.
struct CameraRegions: Equatable {
  var divisions: [CGRect] = []
  var occlusions: [CGRect] = []

  /// Infers the active display from its regions, class and dimensions.
  func posture(size: CGSize, regular: Bool) -> CameraLayout.Posture {
    if regular {
      if let division = divisions.first {
        return division.width > division.height ? .innerUpright : .innerSideways
      }
      if min(size.width, size.height) >= 600 {
        return size.width > size.height ? .innerSideways : .innerUpright
      }
    } else if occlusions.contains(where: { $0.minX > size.width / 2 && $0.minY < 70 }) {
      return .outer
    }
    return .phone
  }
}

/// Reads the operating system's live display geometry following a fold or rotation.
struct CameraRegionReader: UIViewRepresentable {
  let receive: (CameraRegions) -> Void

  /// Creates a view in the camera's full-screen coordinate space.
  func makeUIView(context: Context) -> RegionView { RegionView() }

  /// Supplies the state update callback without invalidating a sibling view during layout.
  func updateUIView(_ view: RegionView, context: Context) {
    view.receive = receive
    view.setNeedsLayout()
  }

  final class RegionView: UIView {
    var receive: ((CameraRegions) -> Void)?
    private var last: CameraRegions?

    /// Reads reserved regions at layout time, including inactive fold regions.
    override func layoutSubviews() {
      super.layoutSubviews()
      let regions: CameraRegions
      if #available(iOS 27.1, *) {
        regions = CameraRegions(
          divisions: reservedRegions(kind: .division, options: .includeInactive).map(\.frame),
          occlusions: reservedRegions(kind: .occlusion).map(\.frame))
      } else {
        let insets = window?.safeAreaInsets ?? safeAreaInsets
        let right = insets.right
        regions = CameraRegions(
          occlusions: right > 40
            ? [CGRect(x: bounds.width - right, y: 0, width: right, height: max(52, insets.top))]
            : [])
      }
      guard regions != last else { return }
      last = regions
      DispatchQueue.main.async { [weak self] in
        if self?.last == regions { self?.receive?(regions) }
      }
    }
  }
}
