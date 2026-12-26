import HONOMEDesign
import SwiftUI

/// Draws a warning on paper when overlooking it could lose a record or photo.
struct Caution: View {
  let title: String
  let note: String
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let headline = Tokens.Typography.subhead
    let detail = Tokens.Typography.footnote
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
    let shu = Color(.shu)

    HStack(alignment: .top, spacing: space(Tokens.Space.space2)) {
      Image(systemName: "exclamationmark.circle")
        .font(.system(size: 20))
        .foregroundStyle(shu)
        .frame(height: headline.lineHeight * headline.scale(at: textSize))
      VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
        Text(verbatim: title)
          .textStyle(headline)
          .fontWeight(.semibold)
        JapaneseCounter.display(note, pointSize: detail.size * detail.scale(at: textSize))
          .textStyle(detail)
      }
      .foregroundStyle(.ink)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(space(Tokens.Space.space3))
    .background(shu.opacity(0.08), in: shape)
    .overlay(shape.strokeBorder(shu.opacity(0.45), lineWidth: Tokens.Line.hairline))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  /// Reads the visible copy after the warning cue, without the counter's typesetting join.
  private var spoken: String {
    [String(localized: .caution), title, note.replacingOccurrences(of: "\u{2060}", with: "")]
      .joined(separator: "。")  // check-literals: allow pauses between localized phrases
  }

  /// Uses the same text-size spacing scale as other components on paper.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
