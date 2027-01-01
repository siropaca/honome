import HONOMEDesign
import SwiftUI

/// The non-interactive glass mark placed at the bottom right of a photo that opens large.
struct ZoomMark: View {
  var body: some View {
    HonomeIcon(.zoom, size: .notice)
      .foregroundStyle(.ink)
      .frame(
        width: Tokens.PhotoOverlay.zoomMarkDiameter, height: Tokens.PhotoOverlay.zoomMarkDiameter
      )
      // Tinted with the paper: clear glass alone loses the symbol on a photo of its own tone.
      .photoGlass(in: .circle)
      .allowsHitTesting(false)
  }
}
