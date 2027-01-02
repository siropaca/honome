import HONOMEDesign
import SwiftUI

/// A low line about a photo that is not a dish to be named: what became of it, and one thing to do.
struct PhotoNoteRow<Lead: View>: View {
  static var leadSide: CGFloat { Tokens.Touch.touchLeast }

  let words: String
  var action: (id: String, title: LocalizedStringResource, act: () -> Void)?
  @ViewBuilder let lead: Lead

  var body: some View {
    let token = Tokens.Typography.footnote
    HStack(spacing: Tokens.Space.space3) {
      lead.frame(minWidth: Self.leadSide, minHeight: Self.leadSide)
      JapaneseCounter.display(words, pointSize: token.size)
        .textStyle(token)
        .foregroundStyle(.inkSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      if let action {
        InkTextButton(title: Text(action.title), alignment: .trailing, action: action.act)
          .accessibilityIdentifier(action.id)
          .fixedSize()
      }
    }
  }
}
