import HONOMEDesign
import SwiftUI

nonisolated enum PaperNoticeIcon: Equatable, Sendable {
  case caution, info, person, offline, phone, check

  @MainActor func glyph(size: CGFloat) -> some View {
    image.font(.system(size: size, weight: .light))
  }

  @MainActor private var image: Image {
    switch self {
    case .caution: Image(systemName: "exclamationmark.circle")
    case .info: Image(systemName: "info.circle")
    case .person: Image(systemName: "person.crop.circle")
    case .offline: Image(systemName: "wifi.slash")
    case .phone: Image(CustomSymbol.iphoneOutline)
    case .check: Image(systemName: "checkmark")
    }
  }
}

/// A still notice and a link use the same paper, baseline and outside dimensions.
struct PaperNotice: View {
  let icon: PaperNoticeIcon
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
      HStack(alignment: .top, spacing: space(Tokens.Space.space2)) {
        icon.glyph(size: 15 * headline.scale(at: textSize))
          .frame(width: 17)
          .foregroundStyle(caution ? Color.shu : .ink)
          .frame(height: headline.lineHeight * headline.scale(at: textSize))
        VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
          JapaneseCounter.display(title, pointSize: headline.size * headline.scale(at: textSize))
            .textStyle(headline).fontWeight(.semibold)
          JapaneseCounter.display(note, pointSize: detail.size * detail.scale(at: textSize))
            .textStyle(detail)
        }
        .foregroundStyle(.ink)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if open != nil {
        Image(systemName: "chevron.forward")
          .font(.system(size: 13))
          .foregroundStyle(.inkSecondary)
      }
    }
    .padding(space(Tokens.Space.space3))
    .background(caution ? Color.shu.opacity(0.08) : .clear, in: shape)
    .overlay(
      shape.strokeBorder(caution ? Color.shu.opacity(0.45) : .rule, lineWidth: Tokens.Line.hairline)
    )
    .contentShape(shape)
  }

  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

struct Caution: View {
  let title: String
  let note: String

  var body: some View { PaperNotice(icon: .caution, title: title, note: note, caution: true) }
}
