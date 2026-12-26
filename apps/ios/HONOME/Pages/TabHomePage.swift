import HONOMEDesign
import HONOMEShell
import SwiftUI

/// The first page of a tab (段 0: the shell, with nothing in it yet). The logo stays at the top
/// left in the row of the buttons, and the large title (ライブラリ, 友だち, 検索) is set under it in
/// the page and moves with it (docs/ux/navigation.md "上の段のボタン"). 日々 shows no title but reads
/// one out, so that VoiceOver users hear which page they are on.
///
/// The OS's large title is not used: on the iPhone Duo's outer screen it moves into the row of the
/// buttons and pushes the logo to the right. The tab's name is still the page's navigation title
/// for where the OS uses it (the menu of a long press on the back button), and is kept out of the
/// row (docs/tech/ios.md "大きな題").
struct TabHomePage: View {
  let tab: TabKey
  var openSettings: (() -> Void)?
  /// Where the page's left edge is on the screen: 0 on a phone, and on the iPhone Duo wherever
  /// the OS puts the page beside its band.
  @State private var pageLeft: CGFloat = 0
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    ScrollView {
      PageTitle(tab: tab)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.Layout.screenMargin)
        .padding(.top, Tokens.Space.scaled(Tokens.Space.space4, at: dynamicTypeSize))
    }
    #if INTERNAL && targetEnvironment(simulator)
      .overlay(alignment: .topLeading) {
        RecordViewIdentityProbe(name: "tests.record.pageIdentity")
      }
    #endif
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.frame(in: .global).minX
    } action: { left in
      pageLeft = left
    }
    .background {
      PaperBackground()
    }
    .navigationTitle(Text(tab.name))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(removing: .title)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        LogoMark(pageLeft: pageLeft)
      }
      .sharedBackgroundVisibility(.hidden)
      if let openSettings {
        ToolbarItem(placement: .topBarTrailing) {
          Button(action: openSettings) {
            Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(.ink)
          }
          .accessibilityLabel(Text(.settingsOpen))
          .accessibilityIdentifier("settings.open")
        }
      }
    }
  }
}

/// The title of a tab's first page: shown on ライブラリ, 友だち and 検索, read out only on 日々.
struct PageTitle: View {
  let tab: TabKey

  var body: some View {
    if tab == .days {
      Color.clear
        .frame(width: 1, height: 1)
        .accessibilityElement()
        .accessibilityLabel(Text(tab.pageTitle))
        .accessibilityAddTraits(.isHeader)
    } else {
      Text(tab.pageTitle)
        .textStyle(Tokens.Typography.titleLarge)
        .foregroundStyle(.ink)
        .accessibilityAddTraits(.isHeader)
    }
  }
}

/// The wordmark HONOME at the left of the row of the buttons, in the gold of the paper, read out
/// as ほのめ (AGENTS.md "アプリの中の言葉"). It sits in the navigation bar's leading item without the
/// glass the OS gives an item, at its own width (without it the iPhone cut it to "H…"). Its left
/// edge lines up with the page's margin, over the title: the OS puts the item 16pt in on the
/// iPhone and 20pt in on the Duo, so the logo measures where the OS put it and moves by the
/// difference. It moves by an offset, which leaves the item's size alone: a padding would change
/// the size, the bar would lay the item out again, and the measuring would not settle.
struct LogoMark: View {
  /// The height of the wordmark's box, which the letters fill (layout.ts `wordmarkHeight`, as
  /// the spec mock's).
  static let height = Tokens.Layout.wordmarkHeight
  /// Width over height of the wordmark's drawing.
  private static let aspect: CGFloat = {
    let size = UIImage(resource: .logoWordmark).size
    return size.height > 0 ? size.width / size.height : 0
  }()

  /// Where the page's left edge is on the screen.
  let pageLeft: CGFloat
  /// Where the OS put the item's left edge on the screen.
  @State private var placedLeft: CGFloat?

  var body: some View {
    // The box stays where the OS put it, and is measured; the drawing moves inside it. Measuring
    // the moved drawing would take in its own move.
    Color.clear
      .frame(width: Self.height * Self.aspect, height: Self.height)
      .overlay {
        Image(.logoWordmark)
          .resizable()
          .foregroundStyle(.gold)
          .offset(x: shift)
          .accessibilityHidden(true)
      }
      .fixedSize()
      .onGeometryChange(for: CGFloat.self) { proxy in
        proxy.frame(in: .global).minX
      } action: { left in
        placedLeft = left
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(.logo))
      .accessibilityAddTraits(.isImage)
  }

  /// How far to move the logo so that its left edge is on the page's margin.
  private var shift: CGFloat {
    guard let placedLeft else { return 0 }
    return pageLeft + Tokens.Layout.screenMargin - placedLeft
  }
}

#Preview("The first page of Days") {
  NavigationStack {
    TabHomePage(tab: .days)
  }
}

#Preview("The first page of Library") {
  NavigationStack {
    TabHomePage(tab: .library)
  }
}
