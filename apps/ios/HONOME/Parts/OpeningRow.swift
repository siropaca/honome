import HONOMEDesign
import SwiftUI

/// A full-row action with a hairline and an arrow when it pushes a compact page.
struct OpeningRow<Label: View>: View {
  var showsChevron = true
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
        .padding(.vertical, Tokens.Space.scaled(Tokens.Space.space3, at: textSize))
        .frame(minHeight: Tokens.Touch.buttonHeight)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      PaperRule()
    }
  }
}
