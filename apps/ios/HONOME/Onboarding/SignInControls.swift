import AuthenticationServices
import HONOMEDesign
import SwiftUI

struct GoogleMark: View {
  var size: CGFloat = 20
  var badge = false

  var body: some View {
    Image(.googleMark)
      .resizable()
      .scaledToFit()
      .frame(width: badge ? size * 0.58 : size, height: badge ? size * 0.58 : size)
      .frame(width: size, height: size)
      .background(badge ? Color.white : .clear, in: .circle)
      .accessibilityHidden(true)
  }
}

struct GoogleButton: View {
  let title: LocalizedStringResource
  let light: Bool
  let action: () -> Void
  @ScaledMetric(relativeTo: .body) private var logoSize = 20.0
  @ScaledMetric(relativeTo: .body) private var gap = 12.0
  @ScaledMetric(relativeTo: .body) private var fontSize = 16.0

  var body: some View {
    Button(action: action) {
      HStack(spacing: min(gap, 21)) {
        GoogleMark(size: min(logoSize, 34), badge: !light)
        Text(title)
          .font(.system(size: min(fontSize, 30), weight: .medium))
          .multilineTextAlignment(.center)
          .foregroundStyle(light ? .black : .white)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, minHeight: AccountAction.minimumHeight)
      .background(light ? Color.white : .black, in: .capsule)
      .overlay { Capsule().strokeBorder(.gray.opacity(0.7), lineWidth: 1) }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("account.google")
  }
}

private struct AppleButton: UIViewRepresentable {
  let outline: Bool

  func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
    let view = ASAuthorizationAppleIDButton(
      type: .continue, style: outline ? .whiteOutline : .white)
    view.cornerRadius = 80
    return view
  }

  func updateUIView(_ view: ASAuthorizationAppleIDButton, context: Context) {}
}

struct SignInControls: View {
  let model: AppModel
  var welcome = false
  var appleOutline = 0.0
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accountWindow) private var window
  @ScaledMetric(relativeTo: .body) private var height = AccountAction.minimumHeight
  private var buttonHeight: CGFloat { min(max(AccountAction.minimumHeight, height), 83) }

  var body: some View {
    if model.signingIn {
      HStack(spacing: 10) {
        if model.pattern == nil {
          ProgressView().accessibilityHidden(true)
        } else {
          Image(systemName: "progress.indicator").accessibilityHidden(true)
        }
        Text(.signInSigningIn)
      }
      .frame(minHeight: welcome ? buttonHeight * 2 + 12 : AccountAction.minimumHeight)
      .frame(maxWidth: .infinity)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(.signInSigningIn))
    } else if model.showsRetry {
      VStack(spacing: 12) {
        AccountAction(title: .signInRetry) {
          Task { await model.signIn(window: window?.window, retrying: true) }
        }
        AccountAction(title: .signInChooseAgain, filled: false) {
          Task { await model.signIn(window: window?.window, selection: .accountPicker) }
        }
      }
    } else {
      VStack(spacing: 12) {
        GoogleButton(
          title: welcome ? .welcomeGoogle : .expiredGoogle, light: welcome || scheme == .dark
        ) {
          Task { await model.signIn(window: window?.window) }
        }
        if welcome {
          AppleButton(outline: false)
            .overlay {
              AppleButton(outline: true)
                .opacity(appleOutline)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(height: buttonHeight)
        }
      }
    }
  }
}
