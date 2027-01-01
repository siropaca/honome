import HONOMEDesign
import SwiftUI

/// Backs short words and controls with a rounded glass panel appropriate to the surface.
struct GlassPanel: ViewModifier {
  enum Ground {
    case page
    case photo
    case photoNotice
  }

  let ground: Ground
  var radius = Tokens.Radius.radiusPanel
  var capsule = false
  var interactive = false

  /// Uses regular glass over paper and progressively deeper backing over photographs.
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius)
    switch ground {
    case .page:
      if capsule {
        content.glassEffect(.regular.interactive(interactive), in: .capsule)
      } else {
        content.glassEffect(.regular.interactive(interactive), in: shape)
      }
    case .photo:
      content.photoGlass(in: shape)
    case .photoNotice:
      content.photoGlass(in: shape, opacity: Tokens.Opacity.noticeOnPhoto)
    }
  }
}

extension View {
  /// Applies the token for the elevation of a floating paper surface.
  func paperShadow(opacity: Double, radius: CGFloat, y: CGFloat) -> some View {
    shadow(color: .black.opacity(opacity), radius: radius, y: y)
  }

  /// Applies the camera glass to either a round control or a rounded panel.
  func photoGlass<S: InsettableShape>(
    in shape: S, tint: Color = .paper, opacity: Double = Tokens.Opacity.glassOnPhoto,
    interactive: Bool = false
  ) -> some View {
    background(tint.opacity(opacity), in: shape)
      .glassEffect(interactive ? .clear.interactive() : .clear, in: shape)
      .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
  }
}
