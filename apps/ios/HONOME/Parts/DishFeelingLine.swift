import HONOMEDesign
import SwiftUI

/// Opens the feeling chooser from the label and its expansion arrow.
struct DishFeelingLine: View {
  let feeling: DishFeeling?
  /// Whether the dish's 「…」 is in this row, as for a dish whose name stands in the photo's place.
  var besideMenu = false
  let open: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Button(action: open) {
      let token = Tokens.Typography.nameSmall
      let subdued = feeling == nil || feeling == .declined
      HStack(spacing: 3) {
        Text(feeling?.label ?? .dishFeelingAdd)
          .textStyle(feeling == nil ? Tokens.Typography.footnote : token)
          .foregroundStyle(subdued ? Color.inkSecondary : .ink)
          .lineLimit(1)
        Chevron(direction: .down).foregroundStyle(.inkSecondary)
      }
      .frame(height: token.lineHeight * token.scale(at: textSize))
      .padding(.top, besideMenu ? 0 : Tokens.Space.scaled(Tokens.Space.space1, at: textSize))
      .frame(minHeight: Tokens.Touch.touchLeast, alignment: besideMenu ? .leading : .topLeading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("record.dish.feeling")
    // Only the words take the tap. The rest of the line belongs to the page.
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }
}
