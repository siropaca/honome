import HONOMEDesign
import SwiftUI

/// The full-width action, including the glass alternative for retaking a photo.
struct WideButton: View {
  enum Kind {
    case filled
    case quiet
    case destructive
    case photo

    var ink: Color {
      switch self {
      case .filled: .paper
      case .destructive: .shu
      case .quiet, .photo: .ink
      }
    }

    var weight: Font.Weight {
      switch self {
      case .filled, .destructive: .semibold
      case .quiet, .photo: .medium
      }
    }
  }

  let title: Text
  var kind: Kind = .filled
  var icon: HonomeIconName?
  var tight = false
  var waiting = false
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Group {
      switch kind {
      case .filled:
        button.buttonStyle(PressStyle.fill)
      case .quiet, .destructive:
        button.buttonStyle(OutlinePressStyle(rule: kind == .destructive ? .shu : .rule))
      case .photo:
        button.buttonStyle(.plain)
      }
    }
    .disabled(waiting)
    .opacity(isEnabled ? 1 : Tokens.Opacity.disabled)
  }

  private var button: some View {
    Button(role: kind == .destructive ? .destructive : nil, action: action) {
      let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusButton)
      let face =
        label
        .padding(.vertical, Tokens.Space.space3)
        .padding(.horizontal, tight ? Tokens.Space.space2 : Tokens.Space.space6)
        .frame(maxWidth: .infinity, minHeight: Tokens.Touch.buttonHeight)
        .overlay { if waiting { Spinner(tint: kind.ink) } }
      Group {
        switch kind {
        case .filled: face.background(.ink, in: shape)
        case .photo: face.modifier(GlassPanel(ground: .photo, radius: Tokens.Radius.radiusButton))
        case .quiet, .destructive: face
        }
      }
      .contentShape(shape)
      .frame(maxWidth: Tokens.Layout.controlMaxWidth)
    }
  }

  private var label: some View {
    let token = Tokens.Typography.body
    return HStack(spacing: Tokens.Space.scaled(Tokens.Layout.iconLabelGap, at: textSize)) {
      if let icon { HonomeIcon(icon, size: .beside(token)) }
      title.textStyle(token).fontWeight(kind.weight)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
    .foregroundStyle(kind.ink)
    .opacity(waiting ? 0 : 1)
  }
}

/// Fills the outlined actions with the paper surface during a press.
private struct OutlinePressStyle: ButtonStyle {
  let rule: Color

  /// Draws the border in both states and keeps the words at full strength.
  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusButton)
    return configuration.label
      .background(configuration.isPressed ? Color.surface : .clear, in: shape)
      .overlay(shape.strokeBorder(rule, lineWidth: Tokens.Line.hairline))
  }
}
