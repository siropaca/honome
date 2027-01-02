import HONOMEDesign
import SwiftUI

/// A shared top notice that follows an upward swipe and pauses its timeout during a touch.
struct TopToast: View {
  /// Let go with the finger heading this far up, the toast closes.
  private static let swipeDistance: CGFloat = 24
  let notice: AppNotice
  var ground: GlassPanel.Ground?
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
    let target = Tokens.Touch.touchLeast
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
    .modifier(GlassPanel(ground: ground ?? (notice.ground == .photo ? .photoNotice : .page)))
    .overlay(alignment: .topTrailing) {
      Button(action: dismiss) {
        HonomeIcon(.close, size: .row)
          .foregroundStyle(.inkSecondary)
          .frame(width: target, height: target)
          .contentShape(.rect)
      }
      .buttonStyle(PressStyle.words)
      .accessibilityIdentifier("account.toast.close")
      .padding(.top, inset + (firstLine - target) / 2)
      .padding(.trailing, Tokens.Space.space1)
    }
    .contentShape(.rect(cornerRadius: Tokens.Radius.radiusPanel))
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
      withAnimation(reduceMotion ? nil : Self.animation) { lift = 0 }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("account.toast")
  }

  /// The same timing for an arrival, a dismissal, and a released swipe.
  static var animation: Animation { .easeOut(duration: SurfaceMotion.fadeSeconds) }

  /// Slides in from just above the destination, or fades with Reduce Motion.
  static func transition(reduced: Bool) -> AnyTransition {
    reduced ? .opacity : .offset(y: -Tokens.Space.space2).combined(with: .opacity)
  }

  /// Ends button, gesture and timer dismissals with the same transition.
  private func dismiss() {
    guard !closing else { return }
    closing = true
    withAnimation(Self.animation) { close() }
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
