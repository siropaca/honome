import HONOMEDesign
import SwiftUI

/// Draws a shared icon with the size of its placement and the weight of its artwork.
struct HonomeIcon: View {
  enum Size {
    case button
    case row
    case notice
    case noticeLead
    case photoStatus
    case chevron
    case chevronDown
    case points(CGFloat)
    case playback
    case beside(TextStyleToken)

    /// Resolves a fixed symbol size or follows the size of the words next to it.
    func points(at textSize: DynamicTypeSize) -> CGFloat {
      switch self {
      case .button: Tokens.Symbol.button
      case .row: Tokens.Symbol.row
      case .notice: Tokens.Symbol.notice
      case .noticeLead: Tokens.Symbol.noticeLead
      case .photoStatus: Tokens.Symbol.photoStatus
      case .chevron: Tokens.Symbol.chevron
      case .chevronDown: Tokens.Symbol.chevronDown
      case .points(let value): value
      case .playback: Tokens.Symbol.playback
      case .beside(let token):
        (token.size * token.scale(at: textSize) * Tokens.Layout.iconLabelRatio).rounded()
      }
    }
  }

  let name: HonomeIconName
  let size: Size
  @Environment(\.dynamicTypeSize) private var textSize

  /// Selects an icon by its name in the shared library and the role it plays here.
  init(_ name: HonomeIconName, size: Size) {
    self.name = name
    self.size = size
  }

  var body: some View {
    let points = size.points(at: textSize)
    switch name.artwork {
    case .template(let resource, _):
      Image(resource)
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
        .frame(width: points, height: points)
    case .customSymbol(let name):
      Image(name)
        .renderingMode(.template)
        // Made from icons.ts, so it already fills the square. Light outlines its lines as wide as
        // the drawing's own there, and as the regular SF Symbols below.
        .font(.system(size: points, weight: .light))
        .imageScale(.medium)
        // A symbol's own frame is a little taller than its drawing, and made its row taller too.
        .frame(width: points, height: points)
    case .systemSymbol(let name):
      Image(systemName: name)
        .font(.system(size: points * Tokens.Symbol.systemRatio, weight: .regular))
        .imageScale(.medium)
    }
  }
}

extension HonomeIconName {
  /// Supplies artwork for controls whose size and color belong to the OS.
  func nativeImage(configuration: UIImage.SymbolConfiguration? = nil) -> UIImage? {
    switch artwork {
    case .template(_, let system): UIImage(systemName: system, withConfiguration: configuration)
    case .customSymbol(let name): UIImage(named: name, in: .main, with: configuration)
    case .systemSymbol(let name): UIImage(systemName: name, withConfiguration: configuration)
    }
  }

  /// Keeps SwiftUI menu artwork under the system's rendering rules.
  func nativeLabel(_ title: LocalizedStringResource) -> some View {
    Label {
      Text(title)
    } icon: {
      switch artwork {
      case .template(_, let system): Image(systemName: system)
      case .customSymbol(let name): Image(name)
      case .systemSymbol(let name): Image(systemName: name)
      }
    }
  }
}
