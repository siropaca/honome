import HONOMEDesign
import SwiftUI

/// The same photo status fits a small print or the full frame in a meal review.
struct RecordPhotoPlaceholder: View {
  let state: DaysPhoto.State
  var name: String?
  var large = false

  var body: some View {
    Group {
      if state.unavailable {
        VStack(spacing: Tokens.Space.space2) {
          Image(state == .elsewhere ? CustomSymbol.iphoneOutline : .photoSlash)
            .font(.system(size: large ? 28 : 18, weight: state == .elsewhere ? .light : .regular))
            .frame(width: large ? 28 : 18, height: large ? 28 : 18)
            .foregroundStyle(.inkSecondary)
          if large {
            Text(state == .elsewhere ? .syncPhotoElsewhereTitle : .syncPhotoLostTitle)
              .textStyle(Tokens.Typography.body)
              .fontWeight(.semibold)
            Text(state == .elsewhere ? .syncPhotoElsewhereNote : .syncPhotoLostNote)
              .textStyle(Tokens.Typography.footnote)
              .foregroundStyle(.inkSecondary)
          } else if state == .elsewhere {
            Text(.syncPhotoElsewhere)
              .textStyle(Tokens.Typography.caption)
              .foregroundStyle(.inkSecondary)
              .lineLimit(2)
          } else if let name, !name.isEmpty {
            Text(verbatim: name)
              .textStyle(Tokens.Typography.footnote)
              .fontWeight(.semibold)
              .lineLimit(2)
          }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.ink)
        .padding(.horizontal, large ? Tokens.Layout.screenMargin : Tokens.Space.space1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.surface)
      } else {
        DaysWaitingPhoto()
          .overlay {
            if large, state.explainsDelay {
              Text(state == .offline ? .syncPhotoOffline : .syncPhotoDown)
                .textStyle(Tokens.Typography.footnote)
                .foregroundStyle(.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Tokens.Layout.screenMargin)
            }
          }
      }
    }
    .accessibilityIdentifier("record.photo.placeholder.\(state.rawValue)")
  }
}

struct RecordListDelay: View {
  let cause: RecordSyncPresentation.Cause
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let title = Tokens.Typography.title
    VStack(alignment: .leading, spacing: space(Tokens.Space.space4)) {
      HStack(alignment: .top, spacing: space(Tokens.Space.space2)) {
        (cause == .offline ? PaperNoticeIcon.offline : .info)
          .glyph(size: 20 * title.scale(at: textSize))
          .frame(width: 24)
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

  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
