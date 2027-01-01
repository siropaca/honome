import HONOMEDesign
import SwiftUI

/// A notice on paper, with an arrow and a tap target when it opens another page.
struct NoticeRow: View {
  var icon: HonomeIconName?
  let title: String
  let note: String?
  var caution = false
  var open: (() -> Void)?
  var inline = false
  var waiting = false
  var freezesMotion = false
  var titleID: String?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    if inline {
      words
    } else if let open {
      Button(action: open) { box }
        .buttonStyle(PressStyle.words)
    } else {
      box
    }
  }

  private var words: some View {
    let headline = inline ? Tokens.Typography.bodyStrong : Tokens.Typography.subheadStrong
    let detail = Tokens.Typography.footnote
    let lineHeight = headline.lineHeight * headline.scale(at: textSize)
    return HStack(
      alignment: .top, spacing: space(inline ? Tokens.Space.space2 : Tokens.Space.space1)
    ) {
      if let icon {
        HonomeIcon(icon, size: .noticeLead)
          .foregroundStyle(caution ? Color.shu : .ink)
          .frame(height: lineHeight)
      } else if waiting {
        Spinner(staticFixture: freezesMotion)
          .frame(width: Tokens.Symbol.noticeLead, height: lineHeight)
      }
      VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
        JapaneseCounter.display(title, pointSize: headline.size * headline.scale(at: textSize))
          .textStyle(headline)
          .accessibilityIdentifier(titleID ?? "", isEnabled: titleID != nil)
        if let note {
          JapaneseCounter.display(note, pointSize: detail.size * detail.scale(at: textSize))
            .textStyle(detail)
            .foregroundStyle(inline ? Color.inkSecondary : .ink)
        }
      }
      .foregroundStyle(.ink)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var box: some View {
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
    return HStack(spacing: space(Tokens.Space.space2)) {
      words
      if open != nil {
        HonomeIcon(.forward, size: .notice).foregroundStyle(.inkSecondary)
      }
    }
    .padding(space(Tokens.Space.space3))
    .background(caution ? Color.shu.opacity(Tokens.Opacity.cautionFill) : .clear, in: shape)
    .overlay(
      shape.strokeBorder(
        caution ? Color.shu.opacity(Tokens.Opacity.cautionRule) : .rule,
        lineWidth: Tokens.Line.hairline)
    )
    .contentShape(shape)
  }

  /// Grows the gaps and insets with the text.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
