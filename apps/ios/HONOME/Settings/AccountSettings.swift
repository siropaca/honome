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

}

struct AccountSettings: View {
  let model: AppModel?
  @Binding var path: [SettingsDestination]
  let destination: SettingsDestination
  let book: Bool
  /// The clock and the way back are in the band at the side, so nothing holds the page down.
  let band: Bool
  let askSignOut: (RecordSignOutPrompt) -> Void
  var sync: RecordSyncSettings?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Group {
      if book {
        bookPage
      } else {
        compactPage
          .safeAreaPadding(.top, band ? RecordMealBandLayout.pageTop : 0)
          .navigationBarTitleDisplayMode(.inline)
          .toolbar(removing: .title)
      }
    }
    .background { PaperBackground() }
    .tint(.ink)
  }

  @ViewBuilder
  private var compactPage: some View {
    if destination == .settings { settingsList(selected: nil) } else { detailPage }
  }

  /// Leaves room for the same side band and close control as the book meal sheet.
  private var bookPage: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let spread = AccountSpread(
          contentWidth: max(0, size.width - RecordMealBandLayout.railWidth), screenWidth: size.width
        )
        HStack(spacing: AccountSpread.hingeWidth) {
          settingsList(selected: detail == .sources ? .sources : .account)
            .frame(width: spread.left)
          detailPage.frame(width: spread.right)
        }
        .padding(.top, max(safe.safeAreaInsets.top, RecordMealBandLayout.pageTop))
        .padding(.bottom, safe.safeAreaInsets.bottom)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
          Button(role: .close) {
            path.removeAll()
          } label: {
            Image(.cameraCloseGlyph)
              .renderingMode(.template).resizable().frame(width: 20, height: 20)
              .foregroundStyle(.ink)
              .frame(width: RecordMealBandLayout.closeSize, height: RecordMealBandLayout.closeSize)
              .recordGlass()
              .contentShape(.circle)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("settings.close")
          .position(RecordMealBandLayout.closePosition(in: size))
        }
      }
      .ignoresSafeArea(.container)
    }
  }

  private var shownEmail: String {
    if let model { return model.email ?? "" }
    #if INTERNAL
      if sync != nil { return PatternFixtures.mainEmail }
    #endif
    return ""
  }

  /// The selection is present only when the detail is beside the list.
  private func settingsList(selected: SettingsDestination?) -> some View {
    page(title: .settingsTitle) {
      if let sync { sync }
      VStack(alignment: .leading, spacing: 0) {
        Text(.settingsAccountSection)
          .textStyle(Tokens.Typography.name)
          .padding(.bottom, 6)
        Rectangle().fill(.ink).frame(height: Tokens.Line.ruleStrong)
        openingRow(.account, selected: selected, identifier: "settings.account") {
          AccountIdentity(
            email: shownEmail,
            caption: sync?.state.expired == nil ? .accountGoogle : .expiredAccount)
        }
      }
      VStack(alignment: .leading, spacing: Tokens.Space.space3) {
        Text(.settingsSignOutNote)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
        AccountAction(title: .settingsSignOut, filled: false) {
          Task { if let prompt = await model?.readSignOutPrompt() { askSignOut(prompt) } }
        }
        .accessibilityIdentifier("settings.signOut")
        .disabled(model.map { $0.signingOut || $0.reauthenticationBusy } ?? true)
      }
      openingRow(.sources, selected: selected, identifier: "settings.sources") {
        Text(.settingsSources)
          .textStyle(Tokens.Typography.body)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  /// Changes the detail in place in book form and retains the compact back path.
  private func openingRow<Label: View>(
    _ target: SettingsDestination, selected: SettingsDestination?, identifier: String,
    @ViewBuilder label: () -> Label
  ) -> some View {
    VStack(spacing: 0) {
      Button {
        guard selected != target else { return }
        path = [.settings, target]
      } label: {
        HStack(spacing: Tokens.Space.space3) {
          label()
          if selected == nil {
            Image(systemName: "chevron.forward")
              .font(.system(size: 13))
              .foregroundStyle(.inkSecondary)
          }
        }
        .padding(.vertical, Tokens.Space.scaled(Tokens.Space.space3, at: textSize))
        .frame(minHeight: AccountAction.minimumHeight)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier(identifier)
      .overlay(alignment: .trailing) {
        if selected == target {
          GeometryReader { geometry in
            SelectionRibbon()
              .fill(.ink)
              .frame(width: 3, height: geometry.size.height + 14)
              .position(
                x: geometry.size.width + Tokens.Layout.screenMargin - 7 - 1.5,
                y: (geometry.size.height + 14) / 2 - 4)
          }
          .allowsHitTesting(false)
        }
      }
      Rectangle().fill(.rule).frame(height: Tokens.Line.hairline)
    }
  }

  private var detail: SettingsDestination { book ? path.last ?? .settings : destination }

  @ViewBuilder
  private var detailPage: some View {
    if detail == .sources { sourcesPage } else { accountPage }
  }

  private var accountPage: some View {
    page(title: .settingsAccount) {
      VStack(alignment: .leading, spacing: Tokens.Space.space3) {
        AccountIdentity(email: shownEmail)
        Text(.settingsAccountNote)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
      }
      .accessibilityIdentifier("account.page")
    }
  }

  /// Credits both data sources in the order in which they are shown in the mock.
  private var sourcesPage: some View {
    page(title: .settingsSources) {
      VStack(alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space5, at: textSize)) {
        Text(.settingsSourcesNote).textStyle(Tokens.Typography.body)
        source(.settingsSourcesCensus, from: .settingsSourcesCensusFrom)
        source(.settingsSourcesTowns, from: .settingsSourcesTownsFrom)
      }
    }
    .accessibilityIdentifier("sources.page")
  }

  /// Shows the processing statement above its attribution, including the URL as plain text.
  private func source(_ title: LocalizedStringResource, from: LocalizedStringResource) -> some View
  {
    VStack(alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space1, at: textSize)) {
      Text(title).textStyle(Tokens.Typography.subhead)
      Text(verbatim: String(localized: from))
        .textStyle(Tokens.Typography.footnote)
        .foregroundStyle(.inkSecondary)
    }
  }

  private func page<Content: View>(
    title: LocalizedStringResource, @ViewBuilder content: () -> Content
  ) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space6, at: textSize)) {
        Text(title).textStyle(Tokens.Typography.titleLarge)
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

/// Presents settings alerts on the window so folding does not replace the presenter.
struct AccountSettingsAlerts: ViewModifier {
  let account: AppModel?
  let visible: Bool
  @Binding var prompt: RecordSignOutPrompt?

  @ViewBuilder
  func body(content: Content) -> some View {
    if let account {
      content
        .recordSignOutAlert(
          account,
          prompt: Binding(
            get: { visible && account.phase == .tabs ? prompt : nil },
            set: { if visible && account.phase == .tabs { prompt = $0 } })
        )
        .alert(
          Text(.signInSignOutFailed),
          isPresented: Binding(
            get: { visible && account.signOutError },
            set: { if !$0 { account.dismissNotice() } })
        ) {
          Button(role: .cancel) {
          } label: {
            Text(.settingsCancel)
          }
        }
    } else {
      content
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
