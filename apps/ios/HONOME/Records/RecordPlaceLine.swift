import HONOMEDesign
import SwiftUI

/// Where a meal is, at its head on the pages that record dishes. Without `change`, the place is the
/// existing meal's and stays as it is.
struct RecordPlaceLine: View {
  let id: String
  let place: RecordWords.Place
  /// The time the meal began, as in the list of 日々.
  var time: String?
  var note: LocalizedStringResource?
  var freezesMotion = false
  var change: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: Tokens.Space.space4) {
        if place.kind == .locating {
          HStack(spacing: Tokens.Layout.iconLabelGap) {
            Spinner(staticFixture: freezesMotion)
            Text(.placeLocating)
              .textStyle(Tokens.Typography.body)
              .foregroundStyle(.inkSecondary)
          }
        } else {
          HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.space2) {
            MealHeading(when: nil, place: place.name, muted: place.kind.isMuted)
            if let time {
              Text(verbatim: time)
                .textStyle(Tokens.Typography.caption)
                .foregroundStyle(.inkSecondary)
                .fixedSize()
            }
          }
        }
        Spacer(minLength: 0)
        if let change {
          InkTextButton(title: Text(.placeChange), action: change)
            .accessibilityIdentifier(id)
        }
      }
      .frame(minHeight: Tokens.Touch.touchLeast)
      if change != nil, let note {
        Text(note)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}
