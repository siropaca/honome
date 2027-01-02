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

    var type: TextStyleToken {
      switch self {
      case .filled, .destructive: Tokens.Typography.bodyStrong
      case .quiet, .photo: Tokens.Typography.bodyMedium
      }
    }
  }

  let title: Text
  var kind: Kind = .filled
  var icon: HonomeIconName?
  var tight = false
  var waiting = false
  var fitsTitle = false
  var singleLine = false
  var menuContent: AnyView?
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isEnabled) private var isEnabled

  /// Gives a single-line action the same height when it is positioned outside a stack.
  static func singleLineHeight(at size: DynamicTypeSize) -> CGFloat {
    let token = Tokens.Typography.body
    return max(
      Tokens.Touch.buttonHeight, token.lineHeight * token.scale(at: size) + 2 * Tokens.Space.space3)
  }

  var body: some View {
    Group {
      if let menuContent {
        Menu {
          menuContent
        } label: {
          face
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
      } else {
        switch kind {
        case .filled:
          button.buttonStyle(PressStyle.fill)
        case .quiet, .destructive:
          button.buttonStyle(OutlinePressStyle(rule: kind == .destructive ? .shu : .rule))
        case .photo:
          button.buttonStyle(.plain)
        }
      }
    }
    .disabled(waiting)
    .opacity(isEnabled ? 1 : Tokens.Opacity.disabled)
  }

  private var button: some View {
    Button(role: kind == .destructive ? .destructive : nil, action: action) {
      face
    }
  }

  private var face: some View {
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusButton)
    let face =
      label
      .padding(.vertical, Tokens.Space.space3)
      .padding(.horizontal, tight ? Tokens.Space.space2 : Tokens.Space.space6)
      .frame(maxWidth: fitsTitle ? nil : .infinity, minHeight: Tokens.Touch.buttonHeight)
      .frame(height: singleLine ? Self.singleLineHeight(at: textSize) : nil)
      .overlay { if waiting { Spinner(tint: kind.ink) } }
    return Group {
      switch kind {
      case .filled: face.background(.ink, in: shape)
      case .photo: face.modifier(GlassPanel(ground: .photo, radius: Tokens.Radius.radiusButton))
      case .quiet, .destructive: face
      }
    }
    .contentShape(shape)
    .frame(maxWidth: fitsTitle ? nil : Tokens.Layout.controlMaxWidth)
  }

  private var label: some View {
    let token = kind.type
    return HStack(spacing: Tokens.Space.scaled(Tokens.Layout.iconLabelGap, at: textSize)) {
      if let icon { HonomeIcon(icon, size: .beside(token)) }
      title.textStyle(token)
        .multilineTextAlignment(.center)
        .lineLimit(singleLine ? 1 : nil)
        .minimumScaleFactor(singleLine ? 0.75 : 1)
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
