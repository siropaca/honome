import HONOMEAPI
import HONOMEDesign
import SwiftUI

private var coverLogoInset: CGFloat { (52 - UIImage(resource: .logoLockup).size.height) / 2 }

struct CoverHeading: View {
  let title: LocalizedStringResource
  let message: LocalizedStringResource

  var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space4) {
      Image(.logoLockup)
        .padding(.bottom, coverLogoInset)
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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.21), value: toast?.id)
  }

  private func page(book: Bool) -> some View {
    FootedPage(
      topNotice: toast, closeNotice: closeToast, noticeTop: noticeTop,
      paddedTop: max(0, coverLogoInset)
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
  private let closeSize: CGFloat = 44
  let model: AppModel
  let close: () -> Void
  @State private var signOutPrompt: RecordSignOutPrompt?
  @Environment(\.accountWindow) private var window

  var body: some View {
    let different = model.otherEmail != nil
    AccountCover(
      toast: model.notice, closeToast: model.dismissNotice,
      noticeTop: closeSize + Tokens.Space.space2 * 2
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
          .background(.surface, in: .rect(cornerRadius: Tokens.Radius.radiusPhoto * 3))
          .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto * 3)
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
            AccountAction(title: .expiredChooseAgain) {
              Task {
                await model.signIn(
                  window: window?.window, selection: model.rememberedSubject.map { .loginHint($0) })
              }
            }
            .accessibilityIdentifier("expired.chooseAgain")
          } else {
            SignInControls(model: model)
          }
          AccountAction(title: .expiredSignOut, filled: false) {
            Task { signOutPrompt = await model.readSignOutPrompt() }
          }
          .accessibilityIdentifier("expired.signOut")
        }
        .disabled(model.signInBusy || model.signingOut)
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
    .overlay(alignment: .topTrailing) {
      Button(action: close) {
        Image(systemName: "xmark")
          .font(.system(size: 14, weight: .semibold))
          .frame(width: closeSize, height: closeSize)
      }
      .buttonStyle(.plain)
      .foregroundStyle(.ink)
      .glassEffect(in: .circle)
      .accessibilityIdentifier("expired.close")
      .padding(.trailing, Tokens.Space.space4)
      .padding(.top, Tokens.Space.space2)
    }
    .recordSignOutAlert(model, prompt: $signOutPrompt)
  }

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
        AccountAction(title: .updateAppStore) { openURL(url) }
      }
    } after: {
      EmptyView()
    }
  }
}
