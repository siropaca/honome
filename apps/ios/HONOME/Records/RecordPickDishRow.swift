import HONOMEDesign
import SwiftUI

/// A dish recorded from a chosen photo: the photo, which opens large, with its name beside it. A
/// photo that is not to be recorded is a low line in the same place.
struct RecordPickDishRow: View {
  let dish: RecordPickPageState.Dish
  let width: CGFloat
  let focused: Bool
  let editable: Bool
  let freezesMotion: Bool
  var form = Form.row
  /// Follows the foot of the name being written, in the page's space.
  var space: String?
  var nameMoved: (CGFloat) -> Void = { _ in }
  let actions: Actions

  /// On the open Duo the dishes are listed on the left page, and the one open there is named on the
  /// right page.
  enum Form {
    case row
    case summary(opened: Bool, bindingInset: CGFloat)
    case page
  }

  struct Actions {
    var menu = DishMenuRows()
    /// Turns the right page to the dish.
    var open: () -> Void = {}
    var enlarge: () -> Void = {}
    var changeName: (String) -> Void = { _ in }
    var focusName: (Bool) -> Void = { _ in }
    var markedNameChanged: (String?) -> Void = { _ in }
    /// Goes to the name of the next dish.
    var next: (() -> Void)?
    var putBack: () -> Void = {}
    var showRecord: () -> Void = {}
    var joinSimilar: () -> Void = {}
  }

  var body: some View {
    switch dish.standing {
    case .chosen:
      VStack(alignment: .leading, spacing: Tokens.Space.space2) {
        switch form {
        case .row, .page: entry
        case .summary(let opened, let bindingInset):
          SpreadSummaryRow(
            name: dish.name.isEmpty ? nil : dish.name, opened: opened, bindingInset: bindingInset,
            open: actions.open
          ) {
            let side = SpreadSummaryRow<EmptyView>.pictureSide
            RecordMealImage(print: dish.print, pixels: 300)
              .frame(width: side, height: side)
              .overlay(alignment: .bottomLeading) { SecondPhotoPrint(photos: dish.photos) }
          }
          .accessibilityIdentifier("pick.summary")
        }
        if let similar = dish.similar, !isPage {
          PhotoNoteRow(
            words: String(localized: .pickSimilar),
            action: ("pick.join", .arrangeMerge, actions.joinSimilar)
          ) {
            HStack(spacing: Tokens.Space.space1) {
              small(similar)
              small(dish.print)
            }
          }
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

  private var isPage: Bool { if case .page = form { true } else { false } }

  private func small(_ print: RecordMealPrint) -> some View {
    ArrangePrint(print: print, edge: PhotoNoteRow<EmptyView>.leadSide)
  }

  private var entry: some View {
    let side = min(Tokens.EmptyPhotoFrame.side, width / 3)
    let layout =
      isPage
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Space.space4))
      : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.Space.space4))
    return layout {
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
        showsExample: dish.name.isEmpty || focused, reservesExample: true,
        editable: editable, freezesMotion: freezesMotion, change: actions.changeName,
        focusChanged: actions.focusName, markedNameChanged: actions.markedNameChanged,
        next: actions.next
      ) {
        if !actions.menu.isEmpty { DishMenu(id: "pick.more", rows: actions.menu) }
      }
      .onGeometryChange(for: CGFloat?.self) { [focused, space] in
        guard focused, let space else { return nil }
        return $0.frame(in: .named(space)).maxY
      } action: {
        if let foot = $0 { nameMoved(foot) }
      }
      .frame(minHeight: isPage ? nil : side, alignment: .top)
    }
  }
}
