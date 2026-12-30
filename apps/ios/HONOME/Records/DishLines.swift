import HONOMEDesign
import SwiftUI

struct DishNameLine: View {
  let name: String
  var reviewing = false

  var body: some View {
    Group {
      if name.isEmpty { Text(.dishUnnamed) } else { Text(verbatim: name) }
    }
    .textStyle(reviewing ? Tokens.DaysText.dishTitle : Tokens.Typography.name)
    .fontWeight(.semibold)
    .lineLimit(2)
    .fixedSize(horizontal: false, vertical: true)
    .foregroundStyle(name.isEmpty ? .inkPlaceholder : .ink)
    .accessibilityIdentifier("record.dish.name")
  }
}

struct DishFeelingLine: View {
  let feeling: DishFeeling?
  let open: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Button(action: open) {
      let token = Tokens.Typography.nameSmall
      let subdued = feeling == nil || feeling == .declined
      HStack(spacing: 3) {
        Text(feeling?.label ?? .dishFeelingAdd)
          .textStyle(feeling == nil ? Tokens.Typography.footnote : token)
          .foregroundStyle(subdued ? Color.inkSecondary : .ink)
          .lineLimit(1)
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(.inkSecondary)
      }
      .frame(height: token.lineHeight * token.scale(at: textSize))
      .padding(.top, Tokens.Space.scaled(Tokens.Space.space1, at: textSize))
      .frame(minHeight: 44, alignment: .topLeading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("record.dish.feeling")
    // Only the words take the tap. The rest of the line belongs to the page.
    .frame(maxWidth: .infinity, alignment: .topLeading)
  }
}

struct DishFeelingAnchors: PreferenceKey {
  static let defaultValue: [UUID: CGRect] = [:]

  static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
  }
}
