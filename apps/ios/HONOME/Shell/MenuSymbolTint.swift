import SwiftUI

func menuSymbolColor(destructive: Bool) -> UIColor {
  destructive ? .systemRed : .label
}

extension View {
  /// Draws the symbol of a row in an OS menu in the color of its words. Otherwise the symbol takes
  /// the tint around the menu, which is gold in the tabs.
  func menuSymbolMatchesWords(destructive: Bool = false) -> some View {
    tint(Color(uiColor: menuSymbolColor(destructive: destructive)))
  }
}
