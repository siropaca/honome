import HONOMEDesign
import SwiftUI

/// The date and time above a meal's place, shared by review and the memo editor.
struct MealHeading: View {
  let when: String?
  let place: String
  let muted: Bool
  /// The time the meal began, set after the last words of its place, as in the list of 日々.
  var time: String?
  var titleStyle = Tokens.Typography.title
  var dateHeight: CGFloat?
  var dateID: String?
  var placeID: String?

  @Environment(\.dynamicTypeSize) private var textSize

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
        words
          .textStyle(titleStyle)
          .fixedSize(horizontal: false, vertical: true),
        by: placeID)
    }
  }

  /// One run of text, so that a long place wraps at the full width and the time follows it.
  private var words: Text {
    let name = Text(verbatim: place).foregroundStyle(muted ? .inkPlaceholder : .ink)
    guard let time else { return name }
    let token = Tokens.Typography.caption
    let clock = Text(verbatim: time)
      .font(token.font(size: token.size * token.scale(at: textSize)))
      .foregroundStyle(.inkSecondary)
    return Text("\(name) \(clock)")
  }

  /// Retains identifiers for the surfaces with separately addressable heading lines.
  @ViewBuilder private func identified<Content: View>(_ content: Content, by id: String?)
    -> some View
  {
    if let id { content.accessibilityIdentifier(id) } else { content }
  }
}
