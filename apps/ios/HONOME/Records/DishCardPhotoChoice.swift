import HONOMEDesign
import SwiftUI

/// Where the photo of a dish recorded without one goes on its card, with the way to choose it. It
/// takes the place the photo will have, so that the name and the rest stay where they are when the
/// photo comes. The card keeps this form until the photo chosen is here.
struct DishCardPhotoChoice: View {
  /// The photo chosen is still coming from iCloud, or did not come.
  enum Wait { case loading, failed }

  var wait: Wait?
  var freezesMotion = false
  let choose: () -> Void
  var readAgain: () -> Void = {}

  /// The least height that holds what can be pressed.
  static func leastHeight(at size: DynamicTypeSize) -> CGFloat {
    WideButton.singleLineHeight(at: size) + 2 * Tokens.Space.space3
  }

  var body: some View {
    GeometryReader { space in
      EmptyPhotoFrame(width: space.size.width, height: space.size.height, mark: mark) {
        switch wait {
        case nil:
          chooseButton
        case .loading:
          note(.daysPhotoLoading)
        case .failed:
          ViewThatFits(in: .vertical) {
            VStack(spacing: Tokens.Space.space2) {
              note(.pickPhotoUnread)
              retry
              chooseButton
            }
            HStack(spacing: Tokens.Space.space4) {
              retry
              chooseButton
            }
          }
        }
      }
    }
  }

  private var chooseButton: some View {
    WideButton(
      title: Text(.recordPick), kind: .quiet, icon: .photos, fitsTitle: true, singleLine: true,
      action: choose
    )
    .accessibilityIdentifier("record.dish.choosePhoto")
  }

  private var retry: some View {
    InkTextButton(title: Text(.cameraRetry), action: readAgain)
      .fixedSize()
      .accessibilityIdentifier("record.dish.readPhotoAgain")
  }

  private var mark: EmptyPhotoFrameMark {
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
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
  }
}
