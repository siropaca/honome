import HONOMEDesign
import SwiftUI

struct DishCardButton: View {
  let icon: Image
  var size: CGFloat = 20
  var filled = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      icon.renderingMode(.template).resizable().scaledToFit()
        .fontWeight(.regular)
        .frame(width: size, height: size)
        .foregroundStyle(filled ? Color.paper : Color.ink)
        .frame(width: 44, height: 44)
        .background(filled ? Color.ink : Color.clear, in: Circle())
        // Keeps the filled button apart from a dark photo under it.
        .overlay { if filled { Circle().strokeBorder(.paper, lineWidth: 1) } }
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .glassEffect(.regular.interactive(), in: .circle)
  }
}
