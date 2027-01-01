import HONOMEDesign
import SwiftUI

/// The number of photos that cannot be seen. A photo under the number counts as one of them.
struct PhotoOverflowCount: View {
  let count: Int
  var overPhoto = true

  var body: some View {
    Text(count, format: .number.sign(strategy: .always()))
      .textStyle(Tokens.Typography.subheadStrong, placeCap: Tokens.Typography.compactControlTextCap)
      .foregroundStyle(overPhoto ? .white : .inkSecondary)
      .frame(maxWidth: overPhoto ? .infinity : nil, maxHeight: overPhoto ? .infinity : nil)
      .background(
        overPhoto ? Color.black.opacity(Tokens.Opacity.countOnPhoto) : .clear,
        in: .rect(cornerRadius: Tokens.Radius.radiusPhoto))
  }
}
