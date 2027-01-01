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
  var noticeTop: CGFloat = Tokens.Space.space2
  var paddedTop: CGFloat = Tokens.Space.space3
  /// Where the scrolled part ends on screen, over the line and the space of the held actions.
  var pageBottom: Binding<CGFloat?> = .constant(nil)
  @ViewBuilder var page: () -> Page
  @ViewBuilder var nearby: () -> Nearby
  @ViewBuilder var actions: () -> Actions
  @ViewBuilder var after: () -> After

  @Environment(\.dynamicTypeSize) private var textSize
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
          AccountToast(notice: topNotice, close: closeNotice)
            .frame(maxWidth: column)
            .padding(.horizontal, Tokens.Layout.screenMargin)
            .padding(
              .top,
              AccountTopInset.padding(noticeTop, at: geometry.frame(in: .global).minY)
            )
            .id(topNotice.id)
            .padding(.bottom, max(0, gap - paddedTop))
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
            if remainder > 1 { Rectangle().fill(.rule).frame(height: Tokens.Line.hairline) }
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

/// A shared top notice that follows an upward swipe and pauses its timeout during a touch.
struct AccountToast: View {
  /// Let go with the finger heading this far up, the toast closes.
  private static let swipeDistance: CGFloat = 24
  let notice: AppNotice
  let close: () -> Void
  @GestureState private var dragging = false
  @State private var lift: CGFloat = 0
  @State private var movedAt = Date.distantPast
  @State private var closing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let token = Tokens.Typography.subhead
    let inset = Tokens.Space.space3
    let target: CGFloat = 44
    let firstLine = token.lineHeight * token.scale(at: textSize)
    HStack(alignment: .top, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        if let text = notice.text {
          JapaneseCounter.display(text, pointSize: token.size * token.scale(at: textSize))
        } else {
          Text(notice.message)
        }
        if let detail = notice.detail { Text(detail) }
      }
      .textStyle(token)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.vertical, inset)
      .padding(.leading, Tokens.Space.space4)
      Color.clear
        .frame(width: target + Tokens.Space.space1, height: 0)
    }
    .foregroundStyle(.ink)
    .glassEffect(.regular.tint(.paper.opacity(0.6)), in: .rect(cornerRadius: 22))
    .overlay(alignment: .topTrailing) {
      Button(action: dismiss) {
        Image(systemName: "xmark")
          .font(.system(size: 13))
          .foregroundStyle(.inkSecondary)
          .frame(width: target, height: target)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("account.toast.close")
      .padding(.top, inset + (firstLine - target) / 2)
      .padding(.trailing, Tokens.Space.space1)
    }
    .contentShape(.rect(cornerRadius: 22))
    .offset(y: lift)
    // Beside the press on ×, so a swipe that starts there counts too.
    .simultaneousGesture(swipeUp)
    .task(id: dragging) {
      guard notice.timed, !dragging else { return }
      #if INTERNAL
        // A slow CI Mac can take longer to read the screen than the notice stays.
        if ProcessInfo.processInfo.arguments.contains("-uiTestKeepToast") { return }
      #endif
      let run = notice.clock.resume(at: ProcessInfo.processInfo.systemUptime)
      defer { notice.clock.pause(run, at: ProcessInfo.processInfo.systemUptime) }
      do { try await Task.sleep(for: .seconds(run.remaining)) } catch { return }
      if !Task.isCancelled { dismiss() }
    }
    .onChange(of: dragging) {
      guard !dragging, !closing else { return }
      withAnimation(reduceMotion ? nil : .easeOut(duration: RecordMotionView.fade)) { lift = 0 }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("account.toast")
    .transition(Self.transition(reduced: reduceMotion))
  }

  /// Slides in from just above the destination, or fades with Reduce Motion.
  static func transition(reduced: Bool) -> AnyTransition {
    reduced ? .opacity : .offset(y: -Tokens.Space.space2).combined(with: .opacity)
  }

  /// Ends button, gesture and timer dismissals with the same transition.
  private func dismiss() {
    guard !closing else { return }
    closing = true
    withAnimation(.easeOut(duration: RecordMotionView.fade)) { close() }
  }

  /// Measured on the screen, as the toast itself moves under the finger.
  private var swipeUp: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .global)
      .updating($dragging) { _, dragging, _ in dragging = true }
      .onChanged { drag in
        guard !closing else { return }
        lift = reduceMotion ? 0 : min(0, drag.translation.height)
        movedAt = drag.time
      }
      .onEnded { drag in
        // The prediction keeps the speed of a finger that has since stopped.
        let stopped = drag.time.timeIntervalSince(movedAt) > 0.1
        let reach = stopped ? drag.translation : drag.predictedEndTranslation
        if reach.height < -Self.swipeDistance { dismiss() }
      }
  }
}

/// Dims a button as one picture while it is pressed. Unlike the plain style it keeps a button
/// that waits for the system's own prompt at full strength, as the mock does.
struct AccountButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .compositingGroup()
      .opacity(configuration.isPressed ? 0.85 : 1)
  }
}

struct AccountAction: View {
  static let minimumHeight: CGFloat = 52
  let title: LocalizedStringResource
  var filled = true
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let token = Tokens.Typography.body
    let scale = token.scale(at: textSize)
    let size = token.size * scale
    let face = filled ? "HiraginoSans-W6" : "HiraginoSans-W5"
    let font = UIFont(name: face, size: size)
    return Button(action: action) {
      label(size: size)
        .font(font.map { Font($0) } ?? .system(size: size, weight: filled ? .semibold : .medium))
        .tracking(size * 0.005)
        .lineHeight(.exact(points: token.lineHeight * scale))
        .multilineTextAlignment(.center)
        .evenLeading(token.font, size: size)
        .padding(.vertical, Tokens.Space.space3)
        .padding(.horizontal, Tokens.Space.space6)
        .frame(maxWidth: .infinity, minHeight: Self.minimumHeight)
        .foregroundStyle(filled ? Color.paper : Color.ink)
        .background(filled ? Color.ink : .clear, in: .capsule)
        .overlay {
          Capsule().strokeBorder(filled ? Color.clear : Color.rule, lineWidth: Tokens.Line.hairline)
        }
        .contentShape(.capsule)
    }
    .buttonStyle(AccountButtonStyle())
  }

  private func label(size: CGFloat) -> Text {
    let words = String(localized: title)
    let latin = words.prefix(while: \.isASCII)
    guard !latin.isEmpty else { return Text(title) }
    var copy = AttributedString(words)
    if let range = copy.range(of: String(latin)) {
      copy[range].font = .system(size: size, weight: filled ? .semibold : .medium)
    }
    return Text(copy)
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
  static func padding(_ usual: CGFloat, at safeTop: CGFloat) -> CGFloat {
    usual + max(0, RecordMealBandLayout.pageTop - safeTop)
  }
}
