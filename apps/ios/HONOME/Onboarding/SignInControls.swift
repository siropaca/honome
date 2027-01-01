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
  }
}

struct GoogleButton: View {
  let title: LocalizedStringResource
  let light: Bool
  let action: () -> Void
  var height = Tokens.Touch.buttonHeight
  @Environment(\.dynamicTypeSize) private var textSize
  private var labelSize: CGFloat {
    // Match the native Apple button's label at the same height.
    let baseSize: CGFloat = 19
    if height > Tokens.Touch.buttonHeight {
      return baseSize * height / Tokens.Touch.buttonHeight
    }
    return baseSize * Tokens.Typography.body.scale(at: textSize, placeCap: 1.35)
  }

  private var fill: Color { light ? .white : brandColor(19, 19, 20) }
  private var stroke: Color { light ? brandColor(116, 119, 117) : brandColor(142, 145, 143) }
  private var ink: Color { light ? brandColor(31, 31, 31) : brandColor(227, 227, 227) }

  /// Uses the component colors specified for the Google sign-in button.
  private func brandColor(_ r: Double, _ g: Double, _ b: Double) -> Color {
    Color(red: r / 255, green: g / 255, blue: b / 255)  // check-literals: allow brand
  }

  private var buttonShape: RoundedRectangle {
    RoundedRectangle(cornerRadius: Tokens.Touch.buttonHeight / 2)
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
    .buttonStyle(PressStyle.fill)
    .accessibilityIdentifier("account.google")
  }

}

private struct AppleButton: UIViewRepresentable {
  /// Builds Apple’s native button with the same outline as the provider requires.
  func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
    let view = ASAuthorizationAppleIDButton(type: .continue, style: .white)
    view.accessibilityIdentifier = "account.apple"
    view.cornerRadius = Tokens.Touch.buttonHeight / 2
    return view
  }

  /// The branded view has no changing inputs.
  func updateUIView(_ view: ASAuthorizationAppleIDButton, context: Context) {}
}

struct SignInControls: View {
  let model: AppModel
  var welcome = false
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accountWindow) private var window
  @ScaledMetric(relativeTo: .body) private var height = Tokens.Touch.buttonHeight
  private var buttonHeight: CGFloat { min(max(Tokens.Touch.buttonHeight, height), 83) }

  var body: some View {
    if model.signingIn || (!welcome && model.reauthenticationBusy) {
      HStack(spacing: 10) {
        Spinner(staticFixture: model.isPattern, tint: .secondary)
          .accessibilityIdentifier("progress.indicator")
        Text(.signInSigningIn).textStyle(Tokens.Typography.body)
      }
      .frame(
        minHeight: welcome
          ? buttonHeight * 2 + Tokens.Layout.buttonStackGap : Tokens.Touch.buttonHeight
      )
      .frame(maxWidth: .infinity)
    } else if model.showsRetry {
      VStack(spacing: Tokens.Layout.buttonStackGap) {
        WideButton(title: Text(.signInRetry)) {
          guard !model.signInBusy else { return }
          Task { await model.signIn(window: window?.window, retrying: true) }
        }
        WideButton(title: Text(.signInChooseAgain), kind: .quiet) {
          guard !model.signInBusy else { return }
          Task { await model.signIn(window: window?.window, selection: .accountPicker) }
        }
      }
      // The system prompt owns this wait, so the buttons keep their normal ink.
      .allowsHitTesting(!model.signInBusy)
    } else {
      VStack(spacing: Tokens.Layout.buttonStackGap) {
        GoogleButton(
          title: welcome ? .welcomeGoogle : .expiredGoogle, light: welcome || scheme == .dark,
          action: { Task { await model.signIn(window: window?.window) } },
          height: welcome ? buttonHeight : Tokens.Touch.buttonHeight
        )
        if welcome {
          AppleButton()
            .frame(height: buttonHeight)
        }
      }
      .disabled(model.signInBusy)
    }
  }
}
