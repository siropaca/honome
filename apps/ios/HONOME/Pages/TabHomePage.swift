import HONOMEDesign
import HONOMEShell
import SwiftUI

/// The first page of a tab (段 0: the shell, with nothing in it yet). The row of the logo and the
/// settings button is the one of 日々 (`DaysHeader`), so neither moves when the tab changes, and
/// the large title (ライブラリ, 友だち, 検索) is set under it and moves with the page
/// (docs/ux/navigation.md "上の段のボタン"). 日々 shows no title.
///
/// The OS's bar is not used here: it sets its buttons a little higher than the row of 日々, and its
/// large title pushes the logo to the right on the iPhone Duo's outer screen. The tab's name is
/// still the page's navigation title for where the OS uses it (the menu of a long press on the
/// back button).
struct TabHomePage: View {
  let tab: TabKey
  var openSettings: (() -> Void)?
  /// The settings button stays when the page scrolls (the iPhone Duo held open upright).
  var settingsStays = false
  /// The iPhone Duo has the clock in its side band, and the OS lets the page start at the edge.
  var band = false
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        DaysHeader()
          .frame(height: Tokens.DaysLayout.header)
          .overlay(alignment: .trailing) {
            if !settingsStays { settingsButton }
          }
        if let title = tab.pageTitle {
          Text(title)
            .textStyle(Tokens.Typography.titleLarge)
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Layout.screenMargin)
            .padding(.top, Tokens.Space.scaled(Tokens.Space.space4, at: dynamicTypeSize))
        }
      }
    }
    .safeAreaPadding(.top, band ? RecordMealBandLayout.pageTop : 0)
    .overlay(alignment: .topTrailing) {
      if settingsStays { settingsButton.frame(height: Tokens.DaysLayout.header) }
    }
    // With nothing in it yet, the scroll view of 日々 would take no room, and the paper with it.
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    #if INTERNAL && targetEnvironment(simulator)
      .overlay(alignment: .topLeading) {
        RecordViewIdentityProbe(name: "tests.record.pageIdentity")
      }
    #endif
    .background {
      PaperBackground()
      ThinBackButton()
    }
    .navigationTitle(Text(tab.name))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(removing: .title)
    .toolbarVisibility(.hidden, for: .navigationBar)
  }

  @State private var headerRegions = CameraRegions()

  @ViewBuilder
  private var settingsButton: some View {
    if let openSettings {
      GeometryReader { header in
        if let center = RailPlace.center(
          in: header.size, placement: .page(edge: .trailing, safeTop: 0),
          occlusions: headerRegions.occlusions)
        {
          DaysSettingsButton(open: openSettings).position(center)
        }
      }
      .background { CameraRegionReader { headerRegions = $0 }.allowsHitTesting(false) }
    }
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
