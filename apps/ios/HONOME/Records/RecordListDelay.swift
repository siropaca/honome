import HONOMEDesign
import SwiftUI

struct RecordListDelay: View {
  let cause: RecordSyncPresentation.Cause
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let title = Tokens.Typography.title
    VStack(alignment: .leading, spacing: space(Tokens.Space.space4)) {
      HStack(alignment: .top, spacing: space(Tokens.Space.space2)) {
        HonomeIcon(cause == .offline ? .wifiOff : .info, size: .beside(title))
          .frame(height: title.lineHeight * title.scale(at: textSize))
        Text(.syncListTitle).textStyle(title)
      }
      Text(cause == .offline ? .syncListOffline : .syncListDown)
        .textStyle(Tokens.Typography.body)
    }
    .fixedSize(horizontal: false, vertical: true)
    .foregroundStyle(.ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, Tokens.Layout.screenMargin)
    .accessibilityIdentifier("days.sync.listDelay")
  }

  /// Scales the notice spacing with its text.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
