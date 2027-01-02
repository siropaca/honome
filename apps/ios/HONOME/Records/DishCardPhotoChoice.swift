import HONOMEDesign
import SwiftUI

/// Over the name of a dish recorded without a photo: where its photo goes, and the way to choose it.
/// The card keeps this form until the photo chosen is here.
struct DishCardPhotoChoice: View {
  /// The photo chosen is still coming from iCloud, or did not come.
  enum Wait { case loading, failed }

  var wait: Wait?
  var freezesMotion = false
  let choose: () -> Void
  var readAgain: () -> Void = {}

  /// The side of the frame, the same as on the page where the name was written.
  static func side(in width: CGFloat) -> CGFloat { min(Tokens.EmptyPhotoFrame.side, width / 3) }

  var body: some View {
    GeometryReader { space in
      HStack(spacing: Tokens.Space.space4) {
        Button(action: choose) {
          EmptyPhotoFrame(width: Self.side(in: space.size.width), mark: mark).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(wait == .loading)
        switch wait {
        case nil:
          WideButton(
            title: Text(.recordPick), kind: .quiet, icon: .photos, fitsTitle: true,
            singleLine: true, action: choose
          )
          .accessibilityIdentifier("record.dish.choosePhoto")
        case .loading:
          note(.daysPhotoLoading)
        case .failed:
          VStack(alignment: .leading, spacing: 0) {
            note(.pickPhotoUnread)
            HStack(spacing: Tokens.Space.space4) {
              InkTextButton(title: Text(.cameraRetry), alignment: .leading, action: readAgain)
                .accessibilityIdentifier("record.dish.readPhotoAgain")
              InkTextButton(title: Text(.pickAgain), alignment: .leading, action: choose)
                .accessibilityIdentifier("record.dish.pickAgain")
            }
            .fixedSize()
          }
        }
        Spacer(minLength: 0)
      }
      .frame(height: space.size.height)
    }
  }

  private var mark: EmptyPhotoFrame.Mark {
    switch wait {
    case nil: .photo
    case .loading: .loading(frozen: freezesMotion)
    case .failed: .failed
    }
  }

  private func note(_ words: LocalizedStringResource) -> some View {
    Text(words)
      .textStyle(Tokens.Typography.footnote)
      .foregroundStyle(.inkSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}
