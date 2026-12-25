#if canImport(UIKit)
  import CoreText
  import SwiftUI
  import UIKit

  /// Centers the ideographic ink in each line without changing the text's layout.
  struct EvenLeadingRenderer: TextRenderer {
    let inkCenter: CGFloat

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
      for line in layout {
        let bounds = line.typographicBounds
        var centered = context
        centered.translateBy(x: 0, y: bounds.rect.height / 2 - bounds.ascent + inkCenter)
        centered.draw(line)
      }
    }
  }

  private enum IdeographicInk {
    static let sans = center(of: UIFont.systemFont(ofSize: 1000))
    static let mincho = center(of: UIFont(name: "HiraMinProN-W3", size: 1000))
    static let bold = center(of: UIFont(name: "HiraMinProN-W6", size: 1000))

    /// Measures representative ideographs in the system's shaping engine at a reference size.
    private static func center(of font: UIFont?) -> CGFloat {
      guard let font else { return sans }
      let sample = "\u{4FDD}\u{5B58}\u{5730}\u{57DF}"  // check-literals: allow Glyph metrics.
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: sample, attributes: [.font: font]))
      return CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).midY / font.pointSize
    }
  }

  extension View {
    /// Splits exact line height around the visible Japanese glyphs rather than the font baseline.
    @ViewBuilder
    public func evenLeading(_ role: FontRole, size: CGFloat) -> some View {
      let center: CGFloat =
        switch role {
        case .mincho: IdeographicInk.mincho
        case .minchoBold: IdeographicInk.bold
        case .sans: IdeographicInk.sans
        case .latin, .latinBold: 0
        }
      if center == 0 { self } else { textRenderer(EvenLeadingRenderer(inkCenter: center * size)) }
    }
  }
#endif
