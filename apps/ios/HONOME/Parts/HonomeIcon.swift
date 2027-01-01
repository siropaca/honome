import HONOMEDesign
import SwiftUI

/// Draws a shared icon with the size of its placement and the weight of its artwork.
struct HonomeIcon: View {
  enum Size {
    case button
    case row
    case notice
    case noticeLead
    case chevron
    case chevronDown
    case beside(TextStyleToken)

    /// Resolves a fixed symbol size or follows the size of the words next to it.
    func points(at textSize: DynamicTypeSize) -> CGFloat {
      switch self {
      case .button: Tokens.Symbol.button
      case .row: Tokens.Symbol.row
      case .notice: Tokens.Symbol.notice
      case .noticeLead: Tokens.Symbol.noticeLead
      case .chevron: Tokens.Symbol.chevron
      case .chevronDown: Tokens.Symbol.chevronDown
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
    case .template(let resource):
      Image(resource)
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
        .frame(width: points, height: points)
    case .customSymbol(let name):
      Image(name)
        .renderingMode(.template)
        .font(.system(size: points, weight: .regular))
        .imageScale(.medium)
    case .systemSymbol(let name):
      Image(systemName: name)
        .font(.system(size: points, weight: .light))
        .imageScale(.medium)
    }
  }
}
