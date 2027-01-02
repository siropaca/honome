import HONOMEDesign
import SwiftUI

/// A text action that takes a press in its own width and at least 44 points of height.
struct InkTextButton: View {
  enum Tone {
    case gold
    case shu

    var color: Color { self == .gold ? .gold : .shu }
  }

  let title: Text
  var tone: Tone = .gold
  var icon: HonomeIconName?
  /// Where words narrower than the press stand in it.
  var alignment: Alignment = .center
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button(role: tone == .shu ? .destructive : nil, action: action) {
      let token = Tokens.Typography.subheadMedium
      HStack(spacing: Tokens.Space.scaled(Tokens.Layout.iconLabelGap, at: textSize)) {
        if let icon { HonomeIcon(icon, size: .beside(token)) }
        title.textStyle(token)
          .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(tone.color)
      .frame(
        minWidth: Tokens.Touch.touchLeast, minHeight: Tokens.Touch.touchLeast, alignment: alignment
      )
      .contentShape(.rect)
    }
    .buttonStyle(PressStyle.words)
    .opacity(isEnabled ? 1 : Tokens.Opacity.disabled)
  }
}
