import HONOMEDesign
import SwiftUI

/// A section's name over an ink rule, with the same spacing as the spec mock.
struct SectionHeading: View {
  let title: Text
  var identifier: String?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(
      alignment: .leading,
      spacing: Tokens.Space.scaled(Tokens.Layout.sectionHeadingGap, at: textSize)
    ) {
      title.textStyle(Tokens.Typography.name)
        .foregroundStyle(.ink)
        .accessibilityIdentifier(identifier ?? "", isEnabled: identifier != nil)
        .fixedSize(horizontal: false, vertical: true)
      PaperRule(strong: true)
    }
  }
}
