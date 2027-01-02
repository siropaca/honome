import HONOMEDesign
import SwiftUI

/// A dish recorded from a chosen photo: the photo, which opens large, with its name beside it.
struct RecordPickDishRow: View {
  let dish: RecordPickPageState.Dish
  let width: CGFloat
  let focused: Bool
  let editable: Bool
  let freezesMotion: Bool
  let menu: DishMenuRows
  let enlarge: () -> Void
  let changeName: (String) -> Void
  let focusName: (Bool) -> Void
  let markedNameChanged: (String?) -> Void

  var body: some View {
    let side = min(Tokens.EmptyPhotoFrame.side, width / 3)
    HStack(alignment: .top, spacing: Tokens.Space.space4) {
      Button(action: enlarge) {
        RecordMealImage(print: dish.print, pixels: 700)
          .frame(width: side, height: side)
          .overlay(alignment: .bottomTrailing) {
            ZoomMark().padding(Tokens.Space.space1)
          }
          .contentShape(.rect)
      }
      .buttonStyle(PressStyle.words)
      .accessibilityIdentifier("pick.photo")
      RecordNameEntry(
        id: "pick.name", name: dish.name, focused: focused,
        showsExample: focused || dish.name.isEmpty, editable: editable,
        freezesMotion: freezesMotion, change: changeName, focusChanged: focusName,
        markedNameChanged: markedNameChanged
      ) {
        if !menu.isEmpty { DishMenu(id: "pick.more", rows: menu) }
      }
    }
  }
}
