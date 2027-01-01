import HONOMEDesign
import SwiftUI

/// The handle and its reserved top row in a sheet that can be pulled down.
struct SheetGrabber: View {
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Capsule().fill(.inkPlaceholder.opacity(Tokens.Opacity.grabber))
      .frame(width: Tokens.Grabber.width, height: Tokens.Grabber.height)
      .frame(maxWidth: .infinity)
      .padding(.top, Tokens.Space.scaled(Tokens.Space.space2, at: textSize))
      .frame(height: Tokens.Grabber.levelHeight, alignment: .top)
      .contentShape(.rect)
  }
}
