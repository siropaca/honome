import HONOMEDesign
import SwiftUI

/// The name or placeholder uses the same hierarchy in a sheet or a review.
struct DishNameLine: View {
  let name: String
  var reviewing = false

  var body: some View {
    Group {
      if name.isEmpty { Text(.dishUnnamed) } else { Text(verbatim: name) }
    }
    .textStyle(reviewing ? Tokens.DaysText.dishTitle : Tokens.Typography.name, face: .minchoBold)
    .lineLimit(2)
    .fixedSize(horizontal: false, vertical: true)
    .foregroundStyle(name.isEmpty ? .inkPlaceholder : .ink)
    .accessibilityIdentifier("record.dish.name")
  }
}
