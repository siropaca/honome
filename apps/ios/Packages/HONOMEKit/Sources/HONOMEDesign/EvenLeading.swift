#if canImport(UIKit)
  import SwiftUI
  import UIKit

  /// Puts the first baseline where the space added by an exact line height is split evenly over
  /// and under the letters, as the spec mock sets its lines. SwiftUI's exact line height keeps the
  /// box but sets the letters higher in it, which shows where words sit in the middle of a shape
  /// or are placed by their distance to another part.
  struct EvenLeadingLayout: Layout {
    let baseline: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(
      in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
      guard let words = subviews.first else { return }
      let proposed = ProposedViewSize(bounds.size)
      let shift = baseline - words.dimensions(in: proposed)[VerticalAlignment.firstTextBaseline]
      words.place(at: CGPoint(x: bounds.minX, y: bounds.minY + shift), proposal: proposed)
    }
  }

  private struct TokenEvenLeading: ViewModifier {
    let token: TextStyleToken
    let placeCap: CGFloat?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
      let scale = token.scale(at: dynamicTypeSize, placeCap: placeCap)
      content.evenLeading(
        token.font, size: token.size * scale, lineHeight: token.lineHeight * scale)
    }
  }

  extension View {
    /// Centers the letters of text set in a step of the type scale in their line boxes.
    /// - Parameters:
    ///   - token: The step the text is set in.
    ///   - placeCap: The cap given to `textStyle`, if any.
    /// - Returns: The view, in the same size.
    public func evenLeading(_ token: TextStyleToken, placeCap: CGFloat? = nil) -> some View {
      modifier(TokenEvenLeading(token: token, placeCap: placeCap))
    }

    /// Centers the letters of text in line boxes of an exact height.
    /// - Parameters:
    ///   - role: The typeface whose ascent and descent set the line.
    ///   - size: The size in points, already scaled.
    ///   - lineHeight: The exact line height in points, already scaled.
    /// - Returns: The view, in the same size.
    public func evenLeading(_ role: FontRole, size: CGFloat, lineHeight: CGFloat) -> some View {
      BundledFonts.register()
      let font =
        role.fontName.flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
      let baseline = (lineHeight + font.ascender + font.descender) / 2
      return EvenLeadingLayout(baseline: baseline) { self }
    }
  }
#endif
