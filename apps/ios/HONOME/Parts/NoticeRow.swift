import HONOMEDesign
import SwiftUI

/// A notice on paper, with an arrow and a tap target when it opens another page.
struct NoticeRow: View {
  let icon: HonomeIconName
  let title: String
  let note: String
  var caution = false
  var open: (() -> Void)?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    if let open {
      Button(action: open) { box }
        .buttonStyle(.plain)
    } else {
      box
    }
  }

  private var box: some View {
    let headline = Tokens.Typography.subhead
    let detail = Tokens.Typography.footnote
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
    return HStack(spacing: space(Tokens.Space.space2)) {
      HStack(alignment: .top, spacing: space(Tokens.Space.space1)) {
        HonomeIcon(icon, size: .noticeLead)
          .foregroundStyle(caution ? Color.shu : .ink)
          .frame(height: headline.lineHeight * headline.scale(at: textSize))
        VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
          Text(verbatim: title).textStyle(headline).fontWeight(.semibold)
          JapaneseCounter.display(note, pointSize: detail.size * detail.scale(at: textSize))
            .textStyle(detail)
        }
        .foregroundStyle(.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
      }
      if open != nil {
        HonomeIcon(.forward, size: .notice).foregroundStyle(.inkSecondary)
      }
    }
    .padding(space(Tokens.Space.space3))
    .background(caution ? Color.shu.opacity(0.08) : .clear, in: shape)
    .overlay(
      shape.strokeBorder(caution ? Color.shu.opacity(0.45) : .rule, lineWidth: Tokens.Line.hairline)
    )
    .contentShape(shape)
  }

  /// Grows the gaps and insets with the text.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
