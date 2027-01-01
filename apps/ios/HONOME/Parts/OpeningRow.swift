import HONOMEDesign
import SwiftUI

/// A full-row action with a hairline and an arrow when it pushes a compact page.
struct OpeningRow<Label: View>: View {
  var showsChevron = true
  var compact = false
  var identifier: String?
  let action: () -> Void
  @ViewBuilder let label: () -> Label
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(spacing: 0) {
      Button(action: action) {
        HStack(spacing: Tokens.Space.space3) {
          label().frame(maxWidth: .infinity, alignment: .leading)
          if showsChevron { Chevron().foregroundStyle(.inkSecondary) }
        }
        .foregroundStyle(.ink)
        .padding(.vertical, compact ? 0 : Tokens.Space.scaled(Tokens.Space.space3, at: textSize))
        .frame(minHeight: compact ? Tokens.Touch.touchLeast : Tokens.Touch.buttonHeight)
        .contentShape(.rect)
      }
      .buttonStyle(PressStyle.words)
      .accessibilityIdentifier(identifier ?? "", isEnabled: identifier != nil)
      if !compact { PaperRule() }
    }
  }
}
