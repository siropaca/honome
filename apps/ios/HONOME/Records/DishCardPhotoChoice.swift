import HONOMEDesign
import SwiftUI

/// Over the name of a dish recorded without a photo: where its photo goes, and the way to choose it.
struct DishCardPhotoChoice: View {
  let choose: () -> Void

  /// The side of the frame, the same as on the page where the name was written.
  static func side(in width: CGFloat) -> CGFloat { min(Tokens.EmptyPhotoFrame.side, width / 3) }

  var body: some View {
    GeometryReader { space in
      HStack(spacing: Tokens.Space.space4) {
        Button(action: choose) {
          EmptyPhotoFrame(width: Self.side(in: space.size.width)).contentShape(.rect)
        }
        .buttonStyle(.plain)
        WideButton(
          title: Text(.recordPick), kind: .quiet, icon: .photos, fitsTitle: true,
          singleLine: true, action: choose
        )
        .accessibilityIdentifier("record.dish.choosePhoto")
        Spacer(minLength: 0)
      }
    }
  }
}
