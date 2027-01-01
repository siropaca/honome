import SwiftUI

extension View {
  /// Matches ordinary symbols to the menu's words instead of inheriting the gold tab tint.
  /// Destructive rows leave their symbols and words to the OS.
  func menuSymbolMatchesWords() -> some View {
    tint(Color(uiColor: .label))
  }
}
