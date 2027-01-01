import HONOMEDesign
import HONOMEShell
import SwiftUI

/// Places a round button at the top of a page or on the Duo's right rail.
enum RailPlace {
  enum Placement {
    case page(edge: HorizontalEdge, safeTop: CGFloat)
    case duo
  }

  /// Finds the button center in full-view coordinates, or nil when it cannot clear the display.
  static func center(
    in size: CGSize, placement: Placement, occlusions: [CGRect]
  ) -> CGPoint? {
    let diameter = Tokens.Touch.touchLeast
    let inset = Tokens.FloatingControl.navBarInset
    let x: CGFloat
    let y: CGFloat
    switch placement {
    case .page(let edge, let safeTop):
      x = edge == .leading ? inset : size.width - inset - diameter
      y = safeTop + Tokens.FloatingControl.topInset
    case .duo:
      x = size.width - Tokens.FloatingControl.railCenter - diameter / 2
      y = Tokens.FloatingControl.railTop
    }
    return RailGeometry.center(
      of: CGRect(x: x, y: y, width: diameter, height: diameter),
      in: CGRect(origin: .zero, size: size),
      avoiding: occlusions,
      clearance: Tokens.FloatingControl.occlusionGap
    )
  }
}
