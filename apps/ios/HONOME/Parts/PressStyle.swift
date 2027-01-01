import HONOMEDesign
import SwiftUI

/// Feedback for a press on a filled surface or on words alone.
enum PressStyle: ButtonStyle {
  case fill
  case words

  /// Dims all of the label's layers together.
  func makeBody(configuration: Configuration) -> some View {
    let pressedOpacity = self == .fill ? Tokens.Opacity.pressedFill : Tokens.Opacity.pressedWords
    return configuration.label
      .compositingGroup()
      .opacity(configuration.isPressed ? pressedOpacity : 1)
  }
}
