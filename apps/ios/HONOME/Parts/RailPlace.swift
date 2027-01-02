import HONOMEDesign
import HONOMEShell
import SwiftUI

/// Places a round button at the top of a page or on the Duo's right rail.
enum RailPlace {
  enum Placement {
    case page(edge: HorizontalEdge, safeTop: CGFloat)
    case duo
  }

  /// A Duo page without a safe area at the top starts this far down, clear of the round corner.
  static let pageTop: CGFloat = 24
  /// The width of the rail, which the page leaves free.
  static let width: CGFloat = 84

  /// Finds the button center in full-view coordinates, or nil when it cannot clear the display.
  static func center(
    in size: CGSize, placement: Placement, occlusions: [CGRect], row: Int = 0
  ) -> CGPoint? {
    let diameter = Tokens.Touch.touchLeast
    let inset = Tokens.FloatingControl.navBarInset
    let x: CGFloat
    var y: CGFloat
    switch placement {
    case .page(let edge, let safeTop):
      x = edge == .leading ? inset : size.width - inset - diameter
      y = safeTop + Tokens.FloatingControl.topInset
    case .duo:
      x = size.width - Tokens.FloatingControl.railCenter - diameter / 2
      y = Tokens.FloatingControl.railTop
    }
    let bounds = CGRect(origin: .zero, size: size)
    for index in 0...row {
      guard
        let center = RailGeometry.center(
          of: CGRect(x: x, y: y, width: diameter, height: diameter),
          in: bounds, avoiding: occlusions, clearance: Tokens.FloatingControl.occlusionGap
        )
      else { return nil }
      if index == row { return center }
      y = center.y + diameter / 2 + Tokens.Space.space3
    }
    return nil
  }

  /// Clears the reserved regions around a center already set by the camera or a control above it.
  static func center(
    in size: CGSize, preferred: CGPoint, occlusions: [CGRect],
    clearance: CGFloat = Tokens.FloatingControl.occlusionGap
  ) -> CGPoint? {
    let diameter = Tokens.Touch.touchLeast
    return RailGeometry.center(
      of: CGRect(
        x: preferred.x - diameter / 2, y: preferred.y - diameter / 2,
        width: diameter, height: diameter),
      in: CGRect(origin: .zero, size: size),
      avoiding: occlusions,
      clearance: clearance
    )
  }

  /// Reads reserved regions in a UIKit page's own coordinate space.
  static func occlusions(in page: UIView) -> [CGRect] {
    if #available(iOS 27.1, *) {
      return page.reservedRegions(kind: .occlusion).map(\.frame)
    }
    return []
  }

  /// Places a close control in the window's safe top row or the Duo rail. On a sheet that starts
  /// under the safe area (`sheetTop`), the control keeps inside the sheet.
  static func closeControl(
    identifier: String, role: ButtonRole? = nil, sheetTop: CGFloat = 0,
    action: @escaping () -> Void
  ) -> some View {
    CloseControl(identifier: identifier, role: role, sheetTop: sheetTop, action: action)
  }

  private struct CloseControl: View {
    let identifier: String
    let role: ButtonRole?
    let sheetTop: CGFloat
    let action: () -> Void
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var regions = CameraRegions()

    var body: some View {
      GeometryReader { safe in
        GeometryReader { full in
          let safeFrame = safe.frame(in: .global)
          let fullFrame = full.frame(in: .global)
          let regular = widthClass == .regular
          let posture = regions.posture(size: full.size, regular: regular)
          let onRail = posture == .outer || (regular && full.size.width > full.size.height)
          let top = max(0, safeFrame.minY - fullFrame.minY)
          let placement: Placement = onRail ? .duo : .page(edge: .trailing, safeTop: top + sheetTop)
          if let center = RailPlace.center(
            in: full.size, placement: placement, occlusions: regions.occlusions)
          {
            RoundGlassButton(icon: .close, role: role, action: action)
              .accessibilityIdentifier(identifier)
              .position(center)
          }
        }
        .background { CameraRegionReader { regions = $0 }.allowsHitTesting(false) }
        .ignoresSafeArea()
      }
    }
  }
}

/// The page edges are shared by the card editor and the page for writing a new item.
struct RecordEditorSpread {
  let leftWidth: CGFloat
  let rightStart: CGFloat
  let rightEdge: CGFloat

  init(size: CGSize, regions: CameraRegions, book: Bool, rail: Bool) {
    let division = regions.divisions.first
    let gutter = Tokens.Space.space3
    leftWidth = book ? (division?.minX ?? size.width / 2 - gutter) : 0
    rightStart = book ? (division?.maxX ?? size.width / 2 + gutter) : 0
    rightEdge = size.width - (rail ? RailPlace.width : 0)
  }
}
