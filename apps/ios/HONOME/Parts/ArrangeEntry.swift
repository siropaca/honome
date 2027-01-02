import HONOMEDesign
import SwiftUI

/// The way into 「品をまとめる・分ける」 under a meal's dishes, with the page's own name and symbol.
struct ArrangeEntry: View {
  let id: String
  let action: () -> Void

  var body: some View {
    InkTextButton(title: Text(.arrangeTitle), icon: .merge, action: action)
      .accessibilityIdentifier(id)
      .frame(maxWidth: .infinity, alignment: .trailing)
  }
}
