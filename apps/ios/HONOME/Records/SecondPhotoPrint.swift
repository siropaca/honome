import HONOMEDesign
import SwiftUI

/// The second photo of a dish that has several, small in the corner of the first.
struct SecondPhotoPrint: View {
  /// All of the dish's photos, the first among them.
  let photos: [RecordMealPrint]

  var body: some View {
    if let second = photos.dropFirst().first {
      ArrangePrint(print: second, edge: 36, loadsWhenVisible: true)
        .overlay {
          if photos.count > 2 {
            PhotoOverflowCount(count: photos.count - 1)
          }
        }
        .overlay {
          RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
            .strokeBorder(.paper, lineWidth: Tokens.Line.noteRule)
        }
        .padding(Tokens.Space.space1)
    }
  }
}
