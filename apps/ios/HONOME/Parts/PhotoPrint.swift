import HONOMEDesign
import SwiftUI

/// Crops a decoded print or displays the corresponding photo status or name slip.
struct PhotoPrint: View {
  enum Crop { case square, fill, fit }

  var image: Image?
  var state: DaysPhoto.State?
  var name: String?
  var crop: Crop = .square
  var explains = false

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      if let image {
        image.resizable().aspectRatio(contentMode: crop == .fit ? .fit : .fill)
          .frame(width: size.width, height: size.height)
      } else if state == DaysPhoto.State.none {
        DishSlip(name: name, width: min(size.width, size.height))
          .frame(width: size.width, height: size.height)
      } else if let state {
        PhotoPlaceholder(state: state, name: name, explains: explains)
      } else {
        Color.surface
      }
    }
    .clipped()
    .clipShape(.rect(cornerRadius: crop == .square ? Tokens.Radius.radiusPhoto : 0))
  }
}
