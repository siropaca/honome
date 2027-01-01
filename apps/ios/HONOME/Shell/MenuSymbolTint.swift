import SwiftUI

extension View {
  /// Matches ordinary symbols to the menu's words instead of inheriting the gold tab tint.
  /// A destructive row uses the OS tint for both the symbol and the words.
  @ViewBuilder func menuSymbolMatchesWords(destructive: Bool = false) -> some View {
    if destructive {
      self
    } else {
      tint(Color(uiColor: .label))
    }
  }
}
