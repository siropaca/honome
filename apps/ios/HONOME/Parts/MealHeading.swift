import HONOMEDesign
import SwiftUI

/// The date and time above a meal's place, shared by review and the memo editor.
struct MealHeading: View {
  let when: String?
  let place: String
  let muted: Bool
  var titleStyle = Tokens.Typography.title
  var dateHeight: CGFloat?
  var dateID: String?
  var placeID: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let when {
        identified(
          Text(verbatim: when)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
            .frame(height: dateHeight),
          by: dateID)
      }
      identified(
        Text(verbatim: place)
          .textStyle(titleStyle)
          .foregroundStyle(muted ? .inkPlaceholder : .ink)
          .fixedSize(horizontal: false, vertical: true),
        by: placeID)
    }
  }

  /// Retains identifiers for the surfaces with separately addressable heading lines.
  @ViewBuilder private func identified<Content: View>(_ content: Content, by id: String?)
    -> some View
  {
    if let id { content.accessibilityIdentifier(id) } else { content }
  }
}
