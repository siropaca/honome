import HONOMEDesign
import SwiftUI

extension View {
  /// Fades a page that scrolls under the clock, and over the buttons at its foot, so that no line is
  /// cut across. `top` is where the clock ends. Nil leaves that edge as it is.
  func fadesAtPageEdges(top: CGFloat?, bottom: Bool = false) -> some View {
    mask {
      VStack(spacing: 0) {
        if let top {
          Color.clear.frame(height: max(0, top - Tokens.Space.space3))
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
            .frame(height: Tokens.Space.space3)
        }
        Color.black
        if bottom {
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: Tokens.Grabber.levelHeight)
        }
      }
    }
  }
}
