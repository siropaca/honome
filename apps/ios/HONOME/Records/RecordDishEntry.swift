import HONOMEDesign
import SwiftUI

/// The square of a dish being recorded with its name beside it, or under it where the page has one
/// dish to itself on the open Duo.
struct RecordDishEntry<Picture: View, Name: View>: View {
  let width: CGFloat
  var stacked = false
  /// The room for both, when the page has no more to scroll.
  var maximumHeight: CGFloat = .infinity
  /// Given the side of the square.
  @ViewBuilder let picture: (CGFloat) -> Picture
  /// Given the room left for the name.
  @ViewBuilder let name: (CGFloat) -> Name

  var body: some View {
    let side = min(Tokens.EmptyPhotoFrame.side, width / 3)
    let gap = Tokens.Space.space4
    let layout =
      stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: gap))
      : AnyLayout(HStackLayout(alignment: .top, spacing: gap))
    layout {
      picture(side)
      name(maximumHeight - (stacked ? side + gap : 0))
    }
  }
}
