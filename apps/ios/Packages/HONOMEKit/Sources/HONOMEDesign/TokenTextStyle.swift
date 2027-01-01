#if canImport(UIKit)
  import SwiftUI
  import UIKit

  extension FontRole {
    /// The font at a size already scaled for the text size: fixed, so that SwiftUI does not
    /// scale it a second time. The bundled fonts are registered first (BundledFonts).
    /// - Parameter size: The size in points.
    /// - Returns: The font.
    public func font(size: CGFloat) -> Font {
      BundledFonts.register()
      return fontName.map { Font.custom($0, fixedSize: size) } ?? .system(size: size)
    }

    /// Resolves the same typeface for a UIKit control at a size already scaled by its token.
    public func uiFont(size: CGFloat) -> UIFont {
      BundledFonts.register()
      return fontName.flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
    }
  }

  extension TextStyleToken {
    /// Returns this token's font at an already resolved size, with an optional typeface override.
    public func font(size: CGFloat, face: FontRole? = nil) -> Font {
      let faceFont = (face ?? font).font(size: size)
      switch weight {
      case 400: return faceFont.weight(.regular)
      case 500: return faceFont.weight(.medium)
      case 600: return faceFont.weight(.semibold)
      case 700: return faceFont.weight(.bold)
      default: return faceFont
      }
    }
  }

  extension TextStyleToken {
    /// Resolves the design token for UIKit text at the same reading size as SwiftUI.
    public func uiFont(at textSize: DynamicTypeSize) -> UIFont {
      BundledFonts.register()
      let points = size * scale(at: textSize)
      if let name = font.fontName, let face = UIFont(name: name, size: points) { return face }
      let emphasis: UIFont.Weight =
        switch weight {
        case 500: .medium
        case 600: .semibold
        case 700: .bold
        default: .regular
        }
      return .systemFont(ofSize: points, weight: emphasis)
    }
  }

  /// Sets text in a step of the type scale: its typeface, and its size and line height grown
  /// with the Dynamic Type size as `TextStyleToken.scale` allows.
  struct TokenTextStyle: ViewModifier {
    let token: TextStyleToken
    let placeCap: CGFloat?
    let leading: CGFloat?
    let face: FontRole?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Applies the scaled metrics and any weight declared by the token.
    func body(content: Content) -> some View {
      let scale = token.scale(at: dynamicTypeSize, placeCap: placeCap)
      let size = token.size * scale
      let lineHeight = leading.map { size * $0 } ?? token.lineHeight * scale
      content
        .font(token.font(size: size, face: face))
        .lineHeight(.exact(points: lineHeight))
        .monospacedDigit(token.tabularNums)
        .evenLeading(face ?? token.font, size: size)
    }
  }

  extension View {
    /// Sets text in a step of the type scale (packages/design type.ts), grown with the text size
    /// under the token's cap and, if given, the cap of the place it is drawn in.
    /// - Parameters:
    ///   - token: The step, as `Tokens.Typography.titleLarge`.
    ///   - placeCap: The cap of the place, as `Tokens.Typography.stripTextCap`.
    ///   - leading: The line height as a ratio of the size, in place of the token's: for words set
    ///     tight where the OS fixes the height (the strip).
    ///   - face: Optional typeface for a placement that uses the same metrics with another weight.
    /// - Returns: The view with its text set.
    public func textStyle(
      _ token: TextStyleToken, placeCap: CGFloat? = nil, leading: CGFloat? = nil,
      face: FontRole? = nil
    ) -> some View {
      modifier(TokenTextStyle(token: token, placeCap: placeCap, leading: leading, face: face))
    }

    /// Applies a token's font to editable text while leaving caret and line placement to UIKit.
    public func inputTextStyle(
      _ token: TextStyleToken, at size: DynamicTypeSize, showsPlaceholder: Bool = false
    ) -> some View {
      let points = token.size * token.scale(at: size)
      // UIKit centers the entry line, but its prompt's Japanese ink sits above that baseline.
      return font(token.font.font(size: points)).offset(y: showsPlaceholder ? points * 0.14 : 0)
    }

    /// Uses digits of one width when asked to.
    /// - Parameter tabular: Whether the digits should line up.
    /// - Returns: The view.
    @ViewBuilder
    fileprivate func monospacedDigit(_ tabular: Bool) -> some View {
      if tabular { monospacedDigit() } else { self }
    }
  }
#endif
