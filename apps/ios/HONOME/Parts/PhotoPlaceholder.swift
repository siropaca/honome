import HONOMEDesign
import SwiftUI

/// The same photo status fits a small print or the full frame in a meal review.
struct PhotoPlaceholder: View {
  var state: DaysPhoto.State?
  var name: String?
  var fullFrame = false

  /// Fits the shared watermark into the photo's shortest edge.
  static func markFrame(in bounds: CGRect) -> CGRect {
    let side = min(bounds.width, bounds.height)
    let edge =
      side >= Tokens.PhotoOverlay.watermarkMinimumSide
      ? (side * Tokens.PhotoOverlay.watermarkShare).rounded() : 0
    return CGRect(x: bounds.midX - edge / 2, y: bounds.midY - edge / 2, width: edge, height: edge)
  }

  static var ground: Color { .surface }
  static var watermarkTint: Color { .rule }
  static var watermarkImage: UIImage { UIImage(resource: .logoSymbol) }

  /// Keeps the waiting caption in the shared typography when positioned by UIKit.
  static func captionFont(at size: DynamicTypeSize) -> UIFont {
    Tokens.Typography.footnote.uiFont(at: size)
  }

  var body: some View {
    GeometryReader { geometry in
      let bounds = CGRect(origin: .zero, size: geometry.size)
      let side = min(bounds.width, bounds.height)
      let large = fullFrame || side >= Tokens.PhotoOverlay.fullStatusSide
      if let state {
        face(state, in: bounds, large: large)
          .accessibilityIdentifier("record.photo.placeholder.\(state.rawValue)")
      } else {
        watermark(in: bounds)
      }
    }
  }

  /// Draws the same status at compact and full reading sizes.
  @ViewBuilder private func face(_ state: DaysPhoto.State, in bounds: CGRect, large: Bool)
    -> some View
  {
    if state.unavailable {
      VStack(spacing: Tokens.Space.space2) {
        let size: HonomeIcon.Size = large ? .photoStatus : .row
        HonomeIcon(state == .elsewhere ? .iphone : .photoOff, size: size)
          .foregroundStyle(.inkSecondary)
          .frame(width: size.points(at: .large), height: size.points(at: .large))
        if large {
          Text(state == .elsewhere ? .syncPhotoElsewhereTitle : .syncPhotoLostTitle)
            .textStyle(Tokens.Typography.bodyStrong)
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
            .textStyle(Tokens.Typography.footnoteStrong)
            .lineLimit(2)
        }
      }
      .multilineTextAlignment(.center)
      .foregroundStyle(.ink)
      .padding(.horizontal, large ? Tokens.Layout.screenMargin : Tokens.Space.space1)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Self.ground)
    } else {
      watermark(in: bounds)
        .overlay {
          // An ordinary load is short: words that flash by would only distract.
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

  /// Draws the neutral waiting surface used by a photo or a list skeleton.
  private func watermark(in bounds: CGRect) -> some View {
    let edge = Self.markFrame(in: bounds).width
    return Self.ground.overlay {
      Image(uiImage: Self.watermarkImage)
        .renderingMode(.template)
        .resizable().scaledToFit()
        .foregroundStyle(Self.watermarkTint)
        .frame(width: edge, height: edge)
    }
    .accessibilityIdentifier("days.waitingPhoto")
  }

}
