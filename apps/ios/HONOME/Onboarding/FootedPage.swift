import HONOMEDesign
import SwiftUI

/// A scrollable page with its actions at the bottom. Large reading text joins the scroll,
/// and an unusually tall action group joins it as well.
struct FootedPage<Page: View, Nearby: View, Actions: View, After: View>: View {
  var column: CGFloat = Tokens.Layout.controlMaxWidth
  var spacing: CGFloat = Tokens.Space.space4
  var afterSpacing: CGFloat = Tokens.Layout.footNoteGap
  var topNotice: AppNotice?
  var closeNotice: () -> Void = {}
  var noticeGround: GlassPanel.Ground = .page
  var noticeTop: CGFloat = Tokens.Space.space2
  var paddedTop: CGFloat = Tokens.Space.space3
  /// Where the scrolled part ends on screen, over the line and the space of the held actions.
  var pageBottom: Binding<CGFloat?> = .constant(nil)
  @ViewBuilder var page: () -> Page
  @ViewBuilder var nearby: () -> Nearby
  @ViewBuilder var actions: () -> Actions
  @ViewBuilder var after: () -> After

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accountBottomInset) private var safeBottom
  @State private var actionHeight: CGFloat = 0
  @State private var scrollHeight: CGFloat = 0
  @State private var visibleHeight: CGFloat = 0
  @State private var remainder: CGFloat = 0
  @State private var flash = 0

  var body: some View {
    GeometryReader { geometry in
      // This stack is already inside the scene's safe area.
      let inset =
        max(0, Tokens.Layout.bottomEdgeMin - safeBottom)
        + Tokens.Space.scaled(Tokens.Space.space1, at: textSize)
      let gap = Tokens.Space.scaled(spacing, at: textSize)
      let afterGap = Tokens.Space.scaled(afterSpacing - spacing, at: textSize)
      let readingsScroll = Tokens.Typography.body.scale(at: textSize) >= 1.5
      let loose = readingsScroll && actionHeight > geometry.size.height * 0.3
      VStack(spacing: 0) {
        if let topNotice {
          TopToast(notice: topNotice, ground: noticeGround, close: closeNotice)
            .frame(maxWidth: column)
            .padding(.horizontal, Tokens.Layout.screenMargin)
            .padding(
              .top,
              AccountTopInset.padding(noticeTop, at: geometry.frame(in: .global).minY)
            )
            .id(topNotice.id)
            .padding(.bottom, max(0, gap - paddedTop))
            .transition(TopToast.transition(reduced: reduceMotion))
        }
        ScrollView {
          VStack(alignment: .leading, spacing: gap) {
            page().frame(maxWidth: .infinity, alignment: .leading)
            if readingsScroll {
              after()
              nearby().frame(maxWidth: .infinity, alignment: .leading)
            }
            if loose { measuredActions }
          }
          .frame(maxWidth: column)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, AccountTopInset.padding(paddedTop, at: geometry.frame(in: .global).minY))
          .padding(.bottom, inset)
          .frame(maxWidth: .infinity, alignment: .top)
        }
        .onScrollGeometryChange(for: CGFloat.self) {
          $0.contentSize.height - $0.visibleRect.maxY
        } action: { _, value in
          remainder = value
        }
        .onScrollGeometryChange(for: CGFloat.self) {
          $0.contentSize.height
        } action: { _, value in
          scrollHeight = value
          flashIfNeeded()
        }
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: { value in
          visibleHeight = value
          flashIfNeeded()
        }
        .onGeometryChange(for: CGFloat.self) {
          $0.frame(in: .global).maxY
        } action: {
          pageBottom.wrappedValue = $0
        }
        .scrollIndicatorsFlash(trigger: flash)

        if !loose {
          VStack(alignment: .leading, spacing: gap) {
            if !readingsScroll { nearby().frame(maxWidth: .infinity, alignment: .leading) }
            measuredActions
            if !readingsScroll { after().padding(.top, afterGap) }
          }
          .frame(maxWidth: column)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, remainder > 1 ? gap : 0)
          .padding(.bottom, inset)
          .frame(maxWidth: .infinity)
          .overlay(alignment: .top) {
            if remainder > 1 { PaperRule() }
          }
        }
      }
    }
  }

  private var measuredActions: some View {
    actions()
      .frame(maxWidth: .infinity)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        actionHeight = $0
      }
  }

  /// Flashes the scroll indicator once when the content extends beyond the viewport.
  private func flashIfNeeded() {
    if scrollHeight > visibleHeight + 1, visibleHeight > 0, flash == 0 { flash += 1 }
  }
}

/// The safe area excludes the outer control band. Only a landscape inner window has two pages.
struct AccountPages<Content: View>: View {
  @ViewBuilder var content: (Bool, CGSize, CGFloat) -> Content
  @Environment(\.horizontalSizeClass) private var widthClass

  var body: some View {
    GeometryReader { geometry in
      content(
        widthClass == .regular && geometry.size.width > geometry.size.height,
        geometry.size, geometry.frame(in: .global).minY
      )
      .environment(\.accountBottomInset, geometry.safeAreaInsets.bottom)
    }
  }
}

extension EnvironmentValues {
  @Entry var accountBottomInset: CGFloat = 0
}

/// The mock keeps a forty-point band clear of the physical hinge.
struct AccountSpread {
  static let hingeWidth: CGFloat = 40
  let left: CGFloat
  let right: CGFloat
  var rightStart: CGFloat { left + Self.hingeWidth }

  /// Sizes the two pages from the full display and the space the scene actually offers.
  init(contentWidth: CGFloat, screenWidth: CGFloat?) {
    let fullWidth = screenWidth ?? contentWidth
    let half = max(0, (fullWidth - Self.hingeWidth) / 2)
    left = min(half, max(0, contentWidth - Self.hingeWidth))
    right = max(0, contentWidth - left - Self.hingeWidth)
  }
}

/// Where the screen has no clock over the page (the iPhone Duo's outer screen, and the inner one on
/// its side), the page starts as far down as beside the Duo's band, as the spec mock's does.
enum AccountTopInset {
  /// Keeps the page head aligned with the side band on a display without a clock above it.
  static func padding(_ usual: CGFloat, at safeTop: CGFloat) -> CGFloat {
    usual + max(0, RecordMealBandLayout.pageTop - safeTop)
  }
}
