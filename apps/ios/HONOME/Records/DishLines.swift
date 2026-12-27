import HONOMEDesign
import SwiftUI

struct DishLines: View {
  let name: String
  let feeling: DishFeeling?
  let id: UUID
  let open: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Group {
      if name.isEmpty {
        Text(.dishUnnamed)
      } else {
        Text(verbatim: name)
      }
    }
    .textStyle(Tokens.Typography.name).fontWeight(.semibold)
    .lineLimit(2)
    .fixedSize(horizontal: false, vertical: true)
    .foregroundStyle(.ink)
    .accessibilityIdentifier("record.dish.name")

    Button(action: open) {
      let token = Tokens.Typography.nameSmall
      HStack(spacing: 3) {
        Text(feeling?.label ?? .dishFeelingAdd)
          .textStyle(feeling == nil ? Tokens.Typography.footnote : token)
          .foregroundStyle(feeling == nil ? Color.inkSecondary : .ink)
          .lineLimit(1)
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(.inkSecondary)
      }
      .frame(height: token.lineHeight * token.scale(at: textSize))
      .padding(.top, Tokens.Space.scaled(Tokens.Space.space1, at: textSize))
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("record.dish.feeling")
    .background {
      GeometryReader { geometry in
        Color.clear.preference(
          key: DishFeelingAnchors.self, value: [id: geometry.frame(in: .global)])
      }
    }
  }
}

struct DishFeelingAnchors: PreferenceKey {
  static let defaultValue: [UUID: CGRect] = [:]

  static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
  }
}
