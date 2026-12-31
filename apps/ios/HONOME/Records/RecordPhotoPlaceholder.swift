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
          Image(systemName: state == .elsewhere ? "iphone" : "photo.slash")
            .font(.system(size: large ? 32 : 22))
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

/// The explanation above the list while photos are waiting for a known connection problem.
struct RecordPhotoDelayNotice: View {
  let state: DaysPhoto.State

  var body: some View {
    HStack(alignment: .top, spacing: Tokens.Space.space1) {
      Image(systemName: state == .offline ? "wifi.slash" : "info.circle")
        .font(.system(size: 16))
        .frame(width: 20)
      VStack(alignment: .leading, spacing: Tokens.Space.space1) {
        Text(.syncPhotosTitle).fontWeight(.semibold)
        Text(state == .offline ? .syncPhotosOffline : .syncPhotosDown)
          .textStyle(Tokens.Typography.footnote)
      }
    }
    .textStyle(Tokens.Typography.subhead)
    .foregroundStyle(.ink)
    .padding(Tokens.Space.space3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay {
      RoundedRectangle(cornerRadius: Tokens.Radius.radiusField).strokeBorder(.rule)
    }
    .padding(.horizontal, Tokens.Layout.screenMargin)
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityIdentifier("days.photos.delay")
  }
}
