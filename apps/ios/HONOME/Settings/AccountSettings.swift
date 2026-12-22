import HONOMEDesign
import SwiftUI

func breakableEmail(_ email: String) -> String {
  guard let at = email.firstIndex(of: "@") else { return email }
  var wrapped = email
  wrapped.insert("\u{200B}", at: at)
  return wrapped
}

struct AccountIdentity: View {
  let email: String
  var caption: LocalizedStringResource? = .accountGoogle
  var spokenCaption: LocalizedStringResource?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Group {
      if textSize >= .xxxLarge {
        VStack(alignment: .leading, spacing: 7) {
          if let caption {
            HStack(alignment: .top, spacing: 8) {
              GoogleMark(size: 28, badge: true)
              captionText(caption)
            }
          } else {
            GoogleMark(size: 38, badge: true)
          }
          emailText
        }
      } else {
        HStack(spacing: 10) {
          GoogleMark(size: 38, badge: true)
          VStack(alignment: .leading, spacing: 3) {
            if let caption { captionText(caption) }
            emailText
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spoken))
  }

  private func captionText(_ caption: LocalizedStringResource) -> some View {
    Text(caption)
      .textStyle(Tokens.Typography.footnote)
      .foregroundStyle(.inkSecondary)
  }

  private var emailText: some View {
    Text(verbatim: breakableEmail(email))
      .textStyle(Tokens.Typography.body)
      .foregroundStyle(.ink)
      .fixedSize(horizontal: false, vertical: true)
  }

  var spoken: String {
    let prefix = (spokenCaption ?? caption).map { String(localized: $0) }
    return spokenAccountLabel([prefix, email].compactMap { $0 })
  }
}

struct AccountSettings: View {
  @Bindable var model: AppModel
  @Binding var path: [SettingsDestination]
  @State private var asking: Bool
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  init(model: AppModel, path: Binding<[SettingsDestination]>) {
    self.model = model
    self._path = path
    self._asking = State(initialValue: model.asksSignOut)
  }

  var body: some View {
    AccountPages { book, _ in
      Group {
        if book {
          HStack(spacing: 0) {
            settingsList(selected: true)
            accountPage
          }
        } else if isAccount {
          accountPage
        } else {
          settingsList(selected: false)
        }
      }
      .toolbarVisibility(book ? .hidden : .automatic, for: .tabBar)
    }
    .background { PaperBackground() }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(removing: .title)
    .toolbar {
      if horizontalSizeClass == .regular {
        ToolbarItem(placement: .topBarTrailing) {
          Button(role: .close) { path.removeAll() }
            .accessibilityLabel(Text(.settingsClose))
        }
      } else {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            if !path.isEmpty { path.removeLast() }
          } label: {
            Image(systemName: "chevron.backward")
          }
          .accessibilityLabel(Text(.navBack))
        }
      }
    }
    .alert(
      Text(.settingsSignOutQuestion),
      isPresented: Binding(
        get: { asking && model.phase == .tabs },
        set: { if model.phase == .tabs { asking = $0 } })
    ) {
      Button(role: .cancel) {
      } label: {
        Text(.settingsCancel)
      }
      Button(role: .destructive) {
        Task { await model.signOut() }
      } label: {
        Text(.settingsSignOut)
      }
    } message: {
      Text(.settingsSignOutMessage)
    }
    .alert(Text(.signInFailed), isPresented: $model.signOutError) {
      Button(role: .cancel) {
      } label: {
        Text(.settingsCancel)
      }
    }
  }

  private var isAccount: Bool { path.last == .account }

  private func settingsList(selected: Bool) -> some View {
    page(title: .settingsTitle) {
      VStack(alignment: .leading, spacing: 0) {
        Text(.settingsAccountSection)
          .font(.subheadline)
          .accessibilityAddTraits(.isHeader)
          .padding(.bottom, 5)
        Rectangle().fill(.ink.opacity(0.75)).frame(height: 0.6)
        Button {
          if path.last != .account { path.append(.account) }
        } label: {
          HStack(spacing: 10) {
            AccountIdentity(email: model.email ?? "")
            if !selected {
              Image(systemName: "chevron.forward")
                .font(.system(size: 11))
                .foregroundStyle(.inkSecondary)
                .accessibilityHidden(true)
            }
          }
          .padding(.vertical, 10)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accountRowLabel))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("settings.account")
        .background(selected ? Color.surface : .clear, in: .rect(cornerRadius: 12))
        .overlay(alignment: .trailing) {
          if selected { Rectangle().fill(.ink).frame(width: 1.5).accessibilityHidden(true) }
        }
        Rectangle().fill(.ink.opacity(0.22)).frame(height: 0.5)
      }
    }
  }

  private var accountRowLabel: String {
    spokenAccountLabel([
      String(localized: .settingsAccount), String(localized: .accountGoogle), model.email ?? "",
    ])
  }

  private var accountPage: some View {
    page(title: .settingsAccount) {
      VStack(alignment: .leading, spacing: 19) {
        AccountIdentity(email: model.email ?? "")
        Text(.settingsAccountNote)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
        VStack(alignment: .leading, spacing: 10) {
          Text(.settingsSignOutNote)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
          AccountAction(title: .settingsSignOut, filled: false) { asking = true }
            .accessibilityIdentifier("account.signOut")
            .disabled(model.signingOut)
        }
      }
    }
  }

  private func page<Content: View>(
    title: LocalizedStringResource, @ViewBuilder content: () -> Content
  ) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text(title).textStyle(Tokens.Typography.titleLarge).accessibilityAddTraits(.isHeader)
        content()
      }
      .foregroundStyle(.ink)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      .padding(.top, 16)
      .padding(.bottom, 24)
    }
  }
}

func spokenAccountLabel(_ parts: [String]) -> String {
  parts.joined(separator: "、")  // check-literals: allow spoken list punctuation
}
