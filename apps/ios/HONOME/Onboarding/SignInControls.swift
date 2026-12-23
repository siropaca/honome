import AuthenticationServices
import HONOMEDesign
import SwiftUI

struct GoogleMark: View {
  var size: CGFloat = 20
  var badge = false
  var discStroke = true

  var body: some View {
    Image(.googleMark)
      .resizable()
      .scaledToFit()
      .frame(
        width: badge ? (discStroke ? (size * 0.45).rounded() : 18) : size,
        height: badge ? (discStroke ? (size * 0.45).rounded() : 18) : size
      )
      .frame(width: size, height: size)
      .background(badge ? Color.white : .clear, in: .circle)
      .overlay {
        if badge && discStroke { Circle().strokeBorder(.rule, lineWidth: Tokens.Line.hairline) }
      }
      .accessibilityHidden(true)
  }
}

struct GoogleButton: View {
  let title: LocalizedStringResource
  let light: Bool
  let action: () -> Void
  var height = AccountAction.minimumHeight
  @Environment(\.dynamicTypeSize) private var textSize
  private var labelSize: CGFloat {
    // Match the native Apple button's label at the same height.
    let baseSize: CGFloat = 19
    if height > AccountAction.minimumHeight {
      return baseSize * height / AccountAction.minimumHeight
    }
    return baseSize * Tokens.Typography.body.scale(at: textSize, placeCap: 1.35)
  }

  private var fill: Color { light ? .white : brandColor(19, 19, 20) }
  private var stroke: Color { light ? brandColor(116, 119, 117) : brandColor(142, 145, 143) }
  private var ink: Color { light ? brandColor(31, 31, 31) : brandColor(227, 227, 227) }

  private func brandColor(_ r: Double, _ g: Double, _ b: Double) -> Color {
    Color(red: r / 255, green: g / 255, blue: b / 255)  // check-literals: allow brand
  }

  private var buttonShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: AccountAction.minimumHeight / 2)
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: Tokens.Space.space3) {
        GoogleMark(size: light ? 20 : 26, badge: !light, discStroke: false)
        Text(title)
          .font(.system(size: labelSize, weight: .medium))
          .minimumScaleFactor(0.65)
          .lineLimit(1)
          .foregroundStyle(ink)
      }
      .padding(.horizontal, Tokens.Space.space4)
      .frame(maxWidth: .infinity)
      .frame(height: height)
      .background(fill, in: buttonShape)
      .overlay { buttonShape.strokeBorder(stroke, lineWidth: Tokens.Line.hairline) }
      .contentShape(buttonShape)
    }
    .buttonStyle(AccountButtonStyle())
    .accessibilityIdentifier("account.google")
  }

}

private struct AppleButton: UIViewRepresentable {
  let outline: Bool

  func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
    let view = ASAuthorizationAppleIDButton(
      type: .continue, style: outline ? .whiteOutline : .white)
    view.cornerRadius = AccountAction.minimumHeight / 2
    return view
  }

  func updateUIView(_ view: ASAuthorizationAppleIDButton, context: Context) {}
}

struct SignInControls: View {
  let model: AppModel
  var welcome = false
  var openingClock: WelcomeFilmClock?
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accountWindow) private var window
  @ScaledMetric(relativeTo: .body) private var height = AccountAction.minimumHeight
  private var buttonHeight: CGFloat { min(max(AccountAction.minimumHeight, height), 83) }

  var body: some View {
    if model.signingIn {
      HStack(spacing: 10) {
        if !model.isPattern {
          ProgressView().accessibilityHidden(true)
        } else {
          Image(systemName: "progress.indicator").accessibilityHidden(true)
        }
        Text(.signInSigningIn).textStyle(Tokens.Typography.body)
      }
      .frame(
        minHeight: welcome
          ? buttonHeight * 2 + Tokens.Layout.buttonStackGap : AccountAction.minimumHeight
      )
      .frame(maxWidth: .infinity)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(.signInSigningIn))
    } else if model.showsRetry {
      VStack(spacing: Tokens.Layout.buttonStackGap) {
        AccountAction(title: .signInRetry) {
          Task { await model.signIn(window: window?.window, retrying: true) }
        }
        AccountAction(title: .signInChooseAgain, filled: false) {
          Task { await model.signIn(window: window?.window, selection: .accountPicker) }
        }
      }
      .disabled(model.signInBusy)
    } else {
      VStack(spacing: Tokens.Layout.buttonStackGap) {
        GoogleButton(
          title: welcome ? .welcomeGoogle : .expiredGoogle, light: welcome || scheme == .dark,
          action: { Task { await model.signIn(window: window?.window) } },
          height: welcome ? buttonHeight : AccountAction.minimumHeight
        )
        if welcome {
          AppleButton(outline: false)
            .overlay {
              if let openingClock {
                WelcomeFrameLayer(clock: openingClock) { frame in
                  AppleButton(outline: true)
                    .opacity(1 - frame.m)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
              }
            }
            .frame(height: buttonHeight)
        }
      }
      .disabled(model.signInBusy)
    }
  }
}
