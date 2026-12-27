import HONOMEDesign
import SwiftUI

struct DishCardButton: View {
  let label: LocalizedStringResource
  let icon: String?
  let strong: Bool
  let alignment: Alignment
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Group {
        if let icon {
          Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(width: 44)
        } else {
          Text(label)
            .textStyle(Tokens.Typography.body, placeCap: 1.25)
            .fontWeight(strong ? .semibold : .regular)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 18)
        }
      }
      .foregroundStyle(.ink)
      .frame(height: 44)
      .background(.paper.opacity(0.93), in: Capsule())
      .overlay { Capsule().strokeBorder(.white.opacity(0.4), lineWidth: 0.75) }
      .shadow(color: .black.opacity(0.22), radius: 7, y: 3)
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: alignment)
  }
}

struct DishCardPlaceLine: View {
  let place: DishCardPlace
  let canSelect: Bool
  let select: () -> Void

  var body: some View {
    Group {
      if canSelect {
        Button(action: select) { label }
          .buttonStyle(.plain)
          .accessibilityIdentifier("record.dish.place")
      } else {
        label
      }
    }
    .overlay(alignment: .top) { Rectangle().fill(.rule).frame(height: Tokens.Line.hairline) }
  }

  private var label: some View {
    HStack(spacing: Tokens.Space.space3) {
      Text(.dishPlace).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
      Spacer(minLength: 0)
      Text(verbatim: place.label)
        .textStyle(Tokens.Typography.name)
        .foregroundStyle(place.muted ? Color.inkSecondary : .ink)
        .lineLimit(1)
      if canSelect {
        Image(systemName: "chevron.right")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.inkSecondary)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .contentShape(.rect)
  }
}
