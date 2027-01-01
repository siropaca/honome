import HONOMEDesign
import SwiftUI

/// The label of a round control, also usable as the face of a native menu.
struct RoundGlassFace: View {
  enum Ground {
    case page
    case photo
  }

  enum Appearance {
    case normal
    case filled
    case on
  }

  let icon: HonomeIconName
  var ground: Ground = .page
  var appearance: Appearance = .normal
  @Environment(\.isEnabled) private var isEnabled

  private var ink: Color {
    switch appearance {
    case .filled: .paper
    case .on: .gold
    case .normal: .ink
    }
  }

  var body: some View {
    let shape = Circle()
    let glyph = HonomeIcon(icon, size: .button)
      .foregroundStyle(ink)
      // The glass stays when there is nothing to press, as on the OS's own bars.
      .opacity(isEnabled || appearance == .filled ? 1 : Tokens.Opacity.disabled)
      .frame(width: Tokens.Touch.touchLeast, height: Tokens.Touch.touchLeast)
    Group {
      switch appearance {
      case .filled:
        glyph.background(.ink, in: shape)
          // The paper rim separates the filled button from a dark photo underneath.
          .overlay(shape.strokeBorder(.paper, lineWidth: Tokens.Line.hairline))
          .glassEffect(.regular.interactive(isEnabled), in: shape)
      case .normal, .on:
        switch ground {
        case .page:
          glyph.glassEffect(.regular.interactive(isEnabled), in: shape)
        case .photo:
          glyph.photoGlass(in: shape, interactive: isEnabled)
        }
      }
    }
    .contentShape(shape)
    .opacity(isEnabled || appearance != .filled ? 1 : Tokens.Opacity.disabled)
  }
}
