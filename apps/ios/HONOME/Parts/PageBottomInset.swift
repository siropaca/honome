import HONOMEDesign
import SwiftUI

/// The room under the buttons at the foot of a page that fills the screen: less over the keyboard,
/// which takes the place of the home indicator.
enum PageBottomInset {
  /// - Parameters:
  ///   - full: The page without the keyboard, in the window.
  ///   - safe: What the OS leaves of it.
  ///   - windowBottom: The end of the paper behind the page. Nil before it is measured.
  static func height(full: CGRect, safe: CGRect, windowBottom: CGFloat?, typing: Bool) -> CGFloat {
    windowBottom.map { full.maxY < $0 } ?? typing
      ? Tokens.Space.space2 : max(Tokens.Layout.bottomEdgeMin, full.maxY - safe.maxY)
  }
}
