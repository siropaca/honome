import HONOMEDesign
import SwiftUI

/// A hairline between rows or an ink rule under a section heading.
struct PaperRule: View {
  var strong = false

  var body: some View {
    Rectangle().fill(strong ? Color.ink : .rule)
      .frame(height: strong ? Tokens.Line.ruleStrong : Tokens.Line.hairline)
      .allowsHitTesting(false)
  }
}
