import SwiftUI

extension View {
  /// Draws the symbol of a row in an OS menu in the color of its words. Otherwise the symbol takes
  /// the tint around the menu, which is gold in the tabs.
  func menuSymbolMatchesWords(destructive: Bool = false) -> some View {
    tint(destructive ? Color(uiColor: .systemRed) : Color(uiColor: .label))
  }
}
