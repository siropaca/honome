import HONOMEAPI
import HONOMEDesign
import SwiftUI

struct CoverHeading: View {
  let title: LocalizedStringResource
  let message: LocalizedStringResource

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Image(.logoLockup)
        .accessibilityLabel(Text(.logo))
      Text(title)
        .textStyle(Tokens.Typography.titleLarge)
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
  @ViewBuilder var message: () -> Message
  @ViewBuilder var details: (Bool) -> Details
  @ViewBuilder var near: (Bool) -> Near
  @ViewBuilder var actions: () -> Actions
  @ViewBuilder var after: () -> After

  var body: some View {
    AccountPages { book, size in
      if book {
        HStack(spacing: 0) {
          ScrollView {
            VStack(alignment: .leading, spacing: 14) {
              Spacer(minLength: 18)
              message()
            }
            .frame(minHeight: max(0, size.height - 92), alignment: .bottomLeading)
            .padding(.horizontal, 36)
          }
          .frame(width: size.width / 2)
          page(book: true)
            .frame(width: size.width / 2)
        }
      } else {
        page(book: false)
      }
    }
    .background { PaperBackground() }
    .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.21), value: toast?.id)
  }

  private func page(book: Bool) -> some View {
    FootedPage(column: 460, spacing: 13) {
      if let toast { AccountToast(notice: toast, close: closeToast) }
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
  @Environment(\.accountWindow) private var window

  var body: some View {
    let different = model.otherEmail != nil
    AccountCover(toast: model.notice, closeToast: model.dismissNotice) {
      VStack(alignment: .leading, spacing: 15) {
        CoverHeading(
          title: different ? .expiredOtherTitle : .expiredTitle,
          message: different ? .expiredOtherBody : .expiredBody)
        if different, let email = model.email {
          AccountIdentity(email: email, caption: nil, spokenCaption: .expiredOtherBody)
            .padding(14)
            .background(.surface, in: .rect(cornerRadius: 12))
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
        VStack(spacing: 12) {
          AccountAction(title: .expiredChooseAgain) {
            Task { await model.signIn(window: window?.window) }
          }
          AccountAction(title: .expiredSignOut, filled: false) { Task { await model.signOut() } }
        }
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
  }

  private func chosen(_ address: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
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
        Text(.updateCurrent).foregroundStyle(.inkSecondary)
        Text(verbatim: version).foregroundStyle(.ink)
      }
      .textStyle(Tokens.Typography.footnote)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: String(localized: .updateCurrent) + " " + version))
    } actions: {
      if channel == .store {
        AccountAction(title: .updateAppStore) {
          guard let updateURL, let url = URL(string: updateURL),
            url.scheme == "https", url.host == "apps.apple.com"
          else { return }
          openURL(url)
        }
      }
    } after: {
      EmptyView()
    }
    .accessibilityAddTraits(.isModal)
  }
}
