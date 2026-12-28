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
