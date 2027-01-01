import HONOMEDesign
import SwiftUI

/// The 「…」 beside a dish's name. Only the dots take room in the row: the area to touch reaches
/// over the end of the name, so that it does not look like an empty column.
struct DishMenu: View {
  let id: String
  let rows: DishMenuRows

  private static let room = Tokens.Symbol.button + Tokens.Space.space1

  var body: some View {
    Menu {
      rows
    } label: {
      MoreDots()
        .foregroundStyle(.inkSecondary)
        .frame(
          width: Tokens.Touch.touchLeast, height: Tokens.Touch.touchLeast, alignment: .trailing
        )
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .menuOrder(.fixed)
    .accessibilityIdentifier(id)
    .padding(.leading, Self.room - Tokens.Touch.touchLeast)
  }
}
