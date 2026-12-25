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
        .accessibilityLabel(Text(.logo))
        .padding(.bottom, coverLogoInset)
      Text(title)
        .textStyle(Tokens.Typography.title)
        .accessibilityAddTraits(.isHeader)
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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accountWindow) private var accountWindow
  @ViewBuilder var message: () -> Message
  @ViewBuilder var details: (Bool) -> Details
  @ViewBuilder var near: (Bool) -> Near
  @ViewBuilder var actions: () -> Actions
  @ViewBuilder var after: () -> After

  var body: some View {
    AccountPages { book, size in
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
    FootedPage(topNotice: toast, closeNotice: closeToast, paddedTop: max(0, coverLogoInset)) {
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
  @State private var askingSignOut = false
  @Environment(\.accountWindow) private var window

  var body: some View {
    let different = model.otherEmail != nil
    AccountCover(toast: model.notice, closeToast: model.dismissNotice) {
      VStack(alignment: .leading, spacing: Tokens.Space.space4) {
        CoverHeading(
          title: different ? .expiredOtherTitle : .expiredTitle,
          message: different ? .expiredOtherBody : .expiredBody)
        if different, let email = model.email {
          AccountIdentity(
            email: email, caption: nil, badgeSize: 40, spokenCaption: .expiredOtherBody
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
      if different && !model.signingIn && !model.showsRetry {
        VStack(spacing: Tokens.Layout.buttonStackGap) {
          AccountAction(title: .expiredChooseAgain) {
            Task {
              await model.signIn(
                window: window?.window, selection: model.rememberedSubject.map { .loginHint($0) })
            }
          }
          AccountAction(title: .expiredSignOut, filled: false) {
            Task {
              guard await model.readSignOutPrompt() else { return }
              if model.signOutPrompt.hasLocalWork {
                askingSignOut = true
              } else {
                await model.signOut()
              }
            }
          }
        }
        .disabled(model.signInBusy || model.signingOut)
      } else {
        SignInControls(model: model)
      }
    } after: {
      if different {
        Text(.expiredSignOutNote)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
      }
    }
    .recordSignOutAlert(model, isPresented: $askingSignOut)
  }

  private func chosen(_ address: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(.expiredChosen)
      Text(verbatim: breakableEmail(address))
    }
    .textStyle(Tokens.Typography.footnote)
    .foregroundStyle(.inkSecondary)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      Text(verbatim: spokenAccountLabel([String(localized: .expiredChosen), address])))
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
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: String(localized: .updateCurrent) + " " + version))
    } actions: {
      if channel == .store, let updateURL, let url = URL(string: updateURL),
        url.scheme == "https", url.host == "apps.apple.com"
      {
        AccountAction(title: .updateAppStore) { openURL(url) }
      }
    } after: {
      EmptyView()
    }
    .accessibilityAddTraits(.isModal)
  }
}
