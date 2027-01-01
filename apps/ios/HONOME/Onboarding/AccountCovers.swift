import HONOMEAPI
import HONOMEDesign
import SwiftUI

/// The row of the logo, level with the round buttons of the other pages.
private enum CoverLogo {
  private static let height = UIImage(resource: .logoLockup).size.height
  static let top = Tokens.FloatingControl.topInset + (Tokens.Touch.touchLeast - height) / 2
  /// The heading starts where the row ends.
  static let bottom = max(0, Tokens.Touch.buttonHeight - top - height)
}

struct CoverHeading: View {
  let title: LocalizedStringResource
  let message: LocalizedStringResource

  var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space4) {
      Image(.logoLockup)
        .padding(.bottom, CoverLogo.bottom)
      Text(title)
        .textStyle(Tokens.Typography.title)
        .fixedSize(horizontal: false, vertical: true)
      Text(message)
        .textStyle(Tokens.Typography.body)
        .fixedSize(horizontal: false, vertical: true)
    }
    .foregroundStyle(.ink)
  }
}

struct AccountCover<Message: View, Details: View, Near: View, Actions: View, After: View>: View {
  var toast: AppNotice?
  var closeToast: () -> Void = {}
  var noticeTop = Tokens.Space.space2
  @Environment(\.accountWindow) private var accountWindow
  @ViewBuilder var message: () -> Message
  @ViewBuilder var details: (Bool) -> Details
  @ViewBuilder var near: (Bool) -> Near
  @ViewBuilder var actions: () -> Actions
  @ViewBuilder var after: () -> After

  var body: some View {
    AccountPages { book, size, _ in
      if book {
        let spread = AccountSpread(
          contentWidth: size.width, screenWidth: accountWindow?.window?.bounds.width)
        HStack(spacing: AccountSpread.hingeWidth) {
          ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.space4) {
              Spacer(minLength: 18)
              message()
            }
            .frame(minHeight: max(0, size.height - 92), alignment: .bottomLeading)
            .padding(.horizontal, 36)
          }
          .frame(width: spread.left)
          page(book: true)
            .frame(width: spread.right)
        }
      } else {
        page(book: false)
      }
    }
    .background { PaperBackground() }
    .animation(TopToast.animation, value: toast?.id)
  }

  /// Lays out the actions and notice in the column that contains sign-in.
  private func page(book: Bool) -> some View {
    FootedPage(
      topNotice: toast, closeNotice: closeToast, noticeTop: noticeTop,
      paddedTop: max(0, CoverLogo.top)
    ) {
      if !book { message() }
      details(book)
    } nearby: {
      near(book)
    } actions: {
      actions()
    } after: {
      after()
    }
  }
}

struct ExpiredPage: View {
  let model: AppModel
  let close: () -> Void
  @State private var signOutPrompt: RecordSignOutPrompt?
  @Environment(\.accountWindow) private var window

  var body: some View {
    let different = model.otherEmail != nil
    AccountCover(
      toast: model.notice, closeToast: model.dismissNotice,
      noticeTop: Tokens.Touch.touchLeast + Tokens.Space.space2 * 2
    ) {
      VStack(alignment: .leading, spacing: Tokens.Space.space4) {
        CoverHeading(
          title: different ? .expiredOtherTitle : .expiredTitle,
          message: different ? .expiredOtherBody : .expiredBody)
        if different, let email = model.email {
          AccountIdentity(
            email: email, caption: nil, badgeSize: 40
          )
          .padding(Tokens.Space.space4)
          .background(.surface, in: .rect(cornerRadius: Tokens.Radius.radiusField))
          .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
              .strokeBorder(.rule, lineWidth: Tokens.Line.hairline)
          }
        }
      }
    } details: { book in
      if !book, let other = model.otherEmail { chosen(other) }
    } near: { book in
      if book, let other = model.otherEmail {
        ViewThatFits {
          chosen(other)
        }
      } else if !different, let email = model.email, !model.signingIn {
        AccountIdentity(email: email, caption: .expiredAccount)
      }
    } actions: {
      if (different || model.expiredAccountUnavailable) && !model.signingIn
        && !model.reauthenticationBusy && !model.showsRetry
      {
        VStack(spacing: Tokens.Layout.buttonStackGap) {
          if different {
            WideButton(title: Text(.expiredChooseAgain)) {
              guard !model.signInBusy, !model.signingOut else { return }
              Task {
                await model.signIn(
                  window: window?.window, selection: model.rememberedSubject.map { .loginHint($0) })
              }
            }
            .accessibilityIdentifier("expired.chooseAgain")
          } else {
            SignInControls(model: model)
          }
          WideButton(title: Text(.expiredSignOut), kind: .quiet) {
            guard !model.signInBusy, !model.signingOut else { return }
            Task { signOutPrompt = await model.readSignOutPrompt() }
          }
          .accessibilityIdentifier("expired.signOut")
        }
        .allowsHitTesting(!model.signInBusy && !model.signingOut)
      } else {
        SignInControls(model: model)
      }
    } after: {
      if different || model.expiredAccountUnavailable {
        Text(.expiredSignOutNote)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
      }
    }
    .overlay { RailPlace.closeControl(identifier: "expired.close", action: close) }
    .recordSignOutAlert(model, prompt: $signOutPrompt)
  }

  /// Shows the other address selected during sign-in.
  private func chosen(_ address: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(.expiredChosen)
      Text(verbatim: breakableEmail(address))
    }
    .textStyle(Tokens.Typography.footnote)
    .foregroundStyle(.inkSecondary)
  }
}

struct UpdatePage: View {
  let channel: Distribution
  let updateURL: String?
  let version: String
  @Environment(\.openURL) private var openURL

  var body: some View {
    AccountCover {
      CoverHeading(title: .updateTitle, message: channel == .store ? .updateBody : .updateDirect)
    } details: { _ in
      EmptyView()
    } near: { _ in
      VStack(alignment: .leading, spacing: 2) {
        Text(.updateCurrent)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
        Text(verbatim: version).textStyle(Tokens.Typography.body).monospacedDigit()
      }
    } actions: {
      if channel == .store, let updateURL, let url = URL(string: updateURL),
        url.scheme == "https", url.host == "apps.apple.com"
      {
        WideButton(title: Text(.updateAppStore)) { openURL(url) }
      }
    } after: {
      EmptyView()
    }
  }
}
