import HONOMEDesign
import SwiftUI

/// A dish recorded from a chosen photo: the photo, which opens large, with its name beside it. A
/// photo that is not to be recorded is a low line in the same place.
struct RecordPickDishRow: View {
  let dish: RecordPickPageState.Dish
  let width: CGFloat
  let focused: Bool
  /// The only dish of the page has an example under its name from the start. Among others, only the
  /// one being written in has it.
  var alone = false
  let editable: Bool
  let freezesMotion: Bool
  let actions: Actions

  struct Actions {
    var menu = DishMenuRows()
    var enlarge: () -> Void = {}
    var changeName: (String) -> Void = { _ in }
    var focusName: (Bool) -> Void = { _ in }
    var markedNameChanged: (String?) -> Void = { _ in }
    var putBack: () -> Void = {}
    var showRecord: () -> Void = {}
    var joinSimilar: () -> Void = {}
  }

  var body: some View {
    switch dish.standing {
    case .chosen:
      VStack(alignment: .leading, spacing: Tokens.Space.space2) {
        entry
        if let similar = dish.similar {
          PhotoNoteRow(
            words: String(localized: .pickSimilar),
            action: ("pick.join", .arrangeMerge, actions.joinSimilar)
          ) { small(similar) }
        }
      }
    case .leftOut:
      PhotoNoteRow(
        words: String(localized: .pickLeftOut),
        action: ("pick.putBack", .pickPutBack, actions.putBack)
      ) { small(dish.print).opacity(Tokens.Opacity.disabled) }
    case .recorded:
      PhotoNoteRow(
        words: String(localized: .pickRecorded),
        action: ("pick.showRecord", .pickShowRecord, actions.showRecord)
      ) { small(dish.print) }
    }
  }

  private func small(_ print: RecordMealPrint) -> some View {
    ArrangePrint(print: print, edge: PhotoNoteRow<EmptyView>.leadSide)
  }

  private var entry: some View {
    let side = min(Tokens.EmptyPhotoFrame.side, width / 3)
    return HStack(alignment: .top, spacing: Tokens.Space.space4) {
      Button(action: actions.enlarge) {
        RecordMealImage(print: dish.print, pixels: 700)
          .frame(width: side, height: side)
          .overlay(alignment: .bottomLeading) { SecondPhotoPrint(photos: dish.photos) }
          .overlay(alignment: .bottomTrailing) {
            ZoomMark().padding(Tokens.Space.space1)
          }
          .contentShape(.rect)
      }
      .buttonStyle(PressStyle.words)
      .accessibilityIdentifier("pick.photo")
      RecordNameEntry(
        id: "pick.name", name: dish.name, focused: focused,
        showsExample: dish.name.isEmpty && (focused || alone), reservesExample: true,
        editable: editable, freezesMotion: freezesMotion, change: actions.changeName,
        focusChanged: actions.focusName, markedNameChanged: actions.markedNameChanged
      ) {
        if !actions.menu.isEmpty { DishMenu(id: "pick.more", rows: actions.menu) }
      }
      .frame(minHeight: side, alignment: .top)
    }
  }
}
