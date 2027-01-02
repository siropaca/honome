import HONOMEDesign
import SwiftUI

/// The ink cord by the binding of the open row.
nonisolated struct SelectionRibbon: Shape {
  private static let width: CGFloat = 3
  private static let bindingGap: CGFloat = 7
  private static let head: CGFloat = 4
  private static let tail: CGFloat = 10

  /// Hangs over the rule at the binding without changing the row's measured size.
  @MainActor static func rowMarker(bindingInset: CGFloat) -> some View {
    GeometryReader { geometry in
      let rowHeight = geometry.size.height - Tokens.Line.hairline
      let height = rowHeight + head + tail
      SelectionRibbon()
        .fill(.ink)
        .frame(width: width, height: height)
        .position(
          x: geometry.size.width + bindingInset - bindingGap - width / 2,
          y: height / 2 - head)
    }
    .allowsHitTesting(false)
  }

  /// Draws the fold-side marker of the selected row.
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.minX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
      path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - Self.width))
      path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
      path.closeSubpath()
    }
  }
}
