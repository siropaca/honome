import HONOMEDesign
import SwiftUI

/// A scrollable page with its actions at the bottom. Large reading text joins the scroll,
/// and an unusually tall action group joins it as well.
struct FootedPage<Page: View, Nearby: View, Actions: View, After: View>: View {
  var column: CGFloat = 440
  var spacing: CGFloat = 12
  var afterSpacing: CGFloat = 18
  var paddedTop: CGFloat = 12
  var paddedBottom: CGFloat = 12
  var footerHeightChanged: (CGFloat) -> Void = { _ in }
  @ViewBuilder var page: () -> Page
  @ViewBuilder var nearby: () -> Nearby
  @ViewBuilder var actions: () -> Actions
  @ViewBuilder var after: () -> After

  @Environment(\.dynamicTypeSize) private var textSize
  @State private var actionHeight: CGFloat = 0
  @State private var scrollHeight: CGFloat = 0
  @State private var visibleHeight: CGFloat = 0
  @State private var remainder: CGFloat = 0
  @State private var flash = 0

  var body: some View {
    GeometryReader { geometry in
      let inset = max(geometry.safeAreaInsets.bottom, paddedBottom)
      let loose = actionHeight > geometry.size.height * 0.3
      let readingsScroll = textSize.isAccessibilitySize
      VStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: spacing) {
            page().frame(maxWidth: .infinity, alignment: .leading)
            if readingsScroll || loose { nearby().frame(maxWidth: .infinity, alignment: .leading) }
            if loose {
              measuredActions
              after().padding(.top, afterSpacing - spacing)
            } else if readingsScroll {
              after()
            }
          }
          .frame(maxWidth: column)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, paddedTop)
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
        .scrollIndicatorsFlash(trigger: flash)

        if !loose {
          VStack(alignment: .leading, spacing: spacing) {
            if !readingsScroll { nearby().frame(maxWidth: .infinity, alignment: .leading) }
            measuredActions
            if !readingsScroll { after().padding(.top, afterSpacing - spacing) }
          }
          .frame(maxWidth: column)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, remainder > 1 ? spacing : 0)
          .padding(.bottom, max(0, inset - geometry.safeAreaInsets.bottom))
          .frame(maxWidth: .infinity)
          .overlay(alignment: .top) {
            if remainder > 1 { Rectangle().fill(.ink.opacity(0.16)).frame(height: 0.5) }
          }
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            footerHeightChanged($0)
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

  private func flashIfNeeded() {
    if scrollHeight > visibleHeight + 1, visibleHeight > 0, flash == 0 { flash += 1 }
  }
}

struct AccountToast: View {
  let notice: AppNotice
  let close: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Text(notice.message)
        .textStyle(Tokens.Typography.subhead)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
      Button(action: close) {
        Image(systemName: "xmark")
          .font(.system(size: 11))
          .frame(width: 24, height: 24)
          .contentShape(.rect.inset(by: -8))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(.signInCloseNotice))
    }
    .foregroundStyle(.ink)
    .padding(.vertical, 10)
    .padding(.leading, 15)
    .padding(.trailing, 8)
    .glassEffect(.regular.tint(.paper.opacity(0.6)), in: .rect(cornerRadius: 17))
    .accessibilityIdentifier("account.toast")
    .transition(reduceMotion ? .opacity : .offset(y: -8).combined(with: .opacity))
  }
}

struct AccountAction: View {
  static let minimumHeight: CGFloat = 52
  let title: LocalizedStringResource
  var filled = true
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.body.weight(.medium))
        .multilineTextAlignment(.center)
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: Self.minimumHeight)
        .foregroundStyle(filled ? Color.paper : Color.ink)
        .background(filled ? Color.ink : .clear, in: .capsule)
        .overlay { Capsule().strokeBorder(.ink.opacity(filled ? 0 : 0.24), lineWidth: 0.7) }
        .contentShape(.capsule)
    }
    .buttonStyle(.plain)
  }
}

/// The safe area excludes the outer control band. Only a landscape inner window has two pages.
struct AccountPages<Content: View>: View {
  @ViewBuilder var content: (Bool, CGSize) -> Content
  @Environment(\.horizontalSizeClass) private var widthClass

  var body: some View {
    GeometryReader { geometry in
      content(widthClass == .regular && geometry.size.width > geometry.size.height, geometry.size)
    }
  }
}
