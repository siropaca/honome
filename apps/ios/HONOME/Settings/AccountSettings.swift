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
  var badgeSize: CGFloat = 44
  var spokenCaption: LocalizedStringResource?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Group {
      if Tokens.Typography.body.scale(at: textSize) >= 1.3 {
        VStack(alignment: .leading, spacing: Tokens.Space.space2) {
          if let caption {
            HStack(alignment: .center, spacing: Tokens.Space.space2) {
              GoogleMark(size: Tokens.Space.space8, badge: true)
              captionText(caption)
            }
          } else {
            GoogleMark(size: badgeSize, badge: true)
          }
          emailText
        }
      } else {
        HStack(spacing: Tokens.Space.space3) {
          GoogleMark(size: badgeSize, badge: true)
          VStack(alignment: .leading, spacing: 2) {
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
  let destination: SettingsDestination
  @State private var asking: Bool
  @Environment(\.accountWindow) private var accountWindow
  @Environment(\.dynamicTypeSize) private var textSize

  init(
    model: AppModel, path: Binding<[SettingsDestination]>, destination: SettingsDestination
  ) {
    self.destination = destination
    self.model = model
    self._path = path
    self._asking = State(initialValue: model.asksSignOut && destination == .account)
  }

  var body: some View {
    AccountPages { book, size in
      Group {
        if book {
          let spread = AccountSpread(
            contentWidth: size.width, screenWidth: accountWindow?.window?.bounds.width)
          HStack(spacing: AccountSpread.hingeWidth) {
            settingsList(selected: true).frame(width: spread.left)
            accountPage.frame(width: spread.right)
          }
        } else if destination == .account {
          accountPage
        } else {
          settingsList(selected: false)
        }
      }
      .toolbarVisibility(book ? .hidden : .automatic, for: .tabBar)
      .navigationBarBackButtonHidden(book)
      .toolbar {
        if book {
          ToolbarItem(placement: .topBarTrailing) {
            Button(role: .close) {
              path.removeAll()
            } label: {
              Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(.ink)
            }
            .accessibilityLabel(Text(.settingsClose))
          }
        }
      }
      .accessibilityAction(.escape) {
        if book { path.removeAll() } else if !path.isEmpty { path.removeLast() }
      }
    }
    .background { PaperBackground() }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(removing: .title)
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
      Button {
        Task { await model.signOut() }
      } label: {
        Text(.settingsSignOut).foregroundStyle(.ink)
      }
    } message: {
      Text(.settingsSignOutMessage)
    }
    .alert(
      Text(.signInSignOutFailed),
      isPresented: Binding(
        get: { model.signOutError && path.last == destination },
        set: { if !$0 { model.dismissNotice() } })
    ) {
      Button(role: .cancel) {
      } label: {
        Text(.settingsCancel)
      }
    }
    .tint(.ink)
  }

  private func settingsList(selected: Bool) -> some View {
    page(title: .settingsTitle) {
      VStack(alignment: .leading, spacing: 0) {
        Text(.settingsAccountSection)
          .textStyle(Tokens.Typography.name)
          .accessibilityAddTraits(.isHeader)
          .padding(.bottom, 6)
        Rectangle().fill(.ink).frame(height: Tokens.Line.ruleStrong)
        Button {
          if path.last != .account { path.append(.account) }
        } label: {
          HStack(spacing: Tokens.Space.space3) {
            AccountIdentity(email: model.email ?? "")
            if !selected {
              Image(systemName: "chevron.forward")
                .font(.system(size: 13))
                .foregroundStyle(.inkSecondary)
                .accessibilityHidden(true)
            }
          }
          .padding(.vertical, Tokens.Space.space3)
          .frame(minHeight: AccountAction.minimumHeight)
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accountRowLabel))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("settings.account")
        .overlay(alignment: .trailing) {
          if selected {
            GeometryReader { geometry in
              SelectionRibbon()
                .fill(.ink)
                .frame(width: 3, height: geometry.size.height + 14)
                .position(
                  x: geometry.size.width + Tokens.Layout.screenMargin - 7 - 1.5,
                  y: (geometry.size.height + 14) / 2 - 4)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
          }
        }
        Rectangle().fill(.rule).frame(height: Tokens.Line.hairline)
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
      VStack(alignment: .leading, spacing: Tokens.Space.space6) {
        VStack(alignment: .leading, spacing: Tokens.Space.space3) {
          AccountIdentity(email: model.email ?? "")
          Text(.settingsAccountNote)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
        }
        VStack(alignment: .leading, spacing: Tokens.Space.space3) {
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
      VStack(alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space6, at: textSize)) {
        Text(title).textStyle(Tokens.Typography.titleLarge).accessibilityAddTraits(.isHeader)
        content()
      }
      .foregroundStyle(.ink)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      .padding(.top, Tokens.Space.scaled(Tokens.Space.space4, at: textSize))
      .padding(.bottom, Tokens.Space.space6)
    }
  }
}

private nonisolated struct SelectionRibbon: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.move(to: CGPoint(x: rect.minX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
      path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 3))
      path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
      path.closeSubpath()
    }
  }
}

func spokenAccountLabel(_ parts: [String]) -> String {
  let stop = "。"  // check-literals: allow spoken punctuation
  return parts.map { $0.hasSuffix(stop) ? String($0.dropLast()) : $0 }
    .joined(separator: "、")  // check-literals: allow spoken list punctuation
}
