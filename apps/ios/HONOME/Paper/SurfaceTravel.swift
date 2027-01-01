import HONOMEDesign
import SwiftUI
import os

enum RecordMotionView {
  static let fade = SurfaceMotion.fadeSeconds
}

/// Owns the transition independently of the sheet's content and measurements.
@MainActor @Observable
final class SheetTravel {
  var shown = false
  private(set) var finishedOpening = false
  var pulling: CGFloat = 0
  var isClosing = false
  private var recognizedPull: Bool?
  private var blockActionsUntil: TimeInterval = 0

  /// A control's release can be delivered after the drag's own end callback.
  var acceptsAction: Bool {
    shown && !isClosing && recognizedPull != true
      && ProcessInfo.processInfo.systemUptime >= blockActionsUntil
  }

  /// Starts offscreen and keeps the original sheet mounted through departure.
  func open(reduced: Bool) {
    guard !shown, !isClosing else { return }
    withAnimation(
      .easeOut(duration: reduced ? RecordMotionView.fade : Tokens.Motion.SheetMotion.openMs / 1000),
      completionCriteria: .removed
    ) {
      shown = true
    } completion: {
      if self.shown, !self.isClosing { self.finishedOpening = true }
    }
  }

  /// Continues from the dragged position and releases the sheet only after the animation.
  func dismiss(
    reduced: Bool, momentum: CGFloat = 0, distance: CGFloat = 1,
    alongside front: SheetTravel? = nil, close: @escaping () -> Void
  ) {
    guard !isClosing else { return }
    isClosing = true
    front?.isClosing = true
    let period = reduced ? RecordMotionView.fade : Tokens.Motion.SheetMotion.closeMs / 1000
    let initial = SurfaceMotion.departureControl(
      velocity: momentum, distance: max(1, distance - pulling), duration: period)
    let animation =
      reduced || momentum == 0
      ? Animation.easeOut(duration: period) : .timingCurve(0.2, initial, 0.55, 1, duration: period)
    withAnimation(animation, completionCriteria: .removed) {
      shown = false
      front?.shown = false
    } completion: {
      close()
    }
  }

  /// Recognizes a downward pull only when the scroll view was at its top at touch movement.
  func move(_ value: DragGesture.Value, canPull: Bool) {
    guard shown, !isClosing else { return }
    if recognizedPull == nil {
      recognizedPull = canPull && value.translation.height > abs(value.translation.width)
    }
    if recognizedPull == true {
      blockActionsUntil = ProcessInfo.processInfo.systemUptime + RecordMotionView.fade
      pulling = SurfaceMotion.downwardOffset(value.translation.height)
      #if INTERNAL && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-record-test-motion") {
          Logger(subsystem: "dev.honome", category: "motion")
            .notice(
              "sheet_finger=\(Double(value.translation.height)) sheet_offset=\(Double(self.pulling))"
            )
        }
      #endif
    }
  }

  /// UIKit starts tracking only at the top of the card's paper.
  func beginCardPull(atTop: Bool) {
    recognizedPull = atTop ? nil : false
    pulling = 0
  }

  func moveCardPull(_ translation: CGPoint) -> CGFloat {
    guard shown, !isClosing else { return 0 }
    if recognizedPull == nil, abs(translation.y) > Tokens.Motion.DishCardMotion.pullThreshold {
      recognizedPull = translation.y > abs(translation.x)
    }
    guard recognizedPull == true else { return 0 }
    pulling = SurfaceMotion.downwardOffset(translation.y)
    return pulling
  }

  /// Hands UIKit a dismissal decision so it can end editing or confirm changes first.
  func endCardPull(velocity: CGFloat, cancelled: Bool) -> Bool {
    let wasPulling = recognizedPull == true
    defer {
      recognizedPull = nil
      pulling = 0
    }
    if wasPulling {
      blockActionsUntil = ProcessInfo.processInfo.systemUptime + RecordMotionView.fade
    }
    return wasPulling && !cancelled
      && SurfaceMotion.dismisses(distance: pulling, velocity: velocity)
  }

  /// Either dismisses or eases the existing sheet back into place.
  func end(
    _ value: DragGesture.Value, reduced: Bool, distance: CGFloat, close: @escaping () -> Void
  ) {
    defer { recognizedPull = nil }
    guard recognizedPull == true, !isClosing else { return }
    blockActionsUntil = ProcessInfo.processInfo.systemUptime + RecordMotionView.fade
    if SurfaceMotion.dismisses(distance: pulling, velocity: value.velocity.height) {
      dismiss(reduced: reduced, momentum: value.velocity.height, distance: distance, close: close)
    } else {
      withAnimation(.smooth(duration: Tokens.Motion.SheetMotion.closeMs / 1000)) {
        pulling = 0
      }
    }
  }
}

/// Applies motion outside the measured content, in the window's coordinate space.
struct SheetTravelEffect: ViewModifier {
  let travel: SheetTravel
  let distance: CGFloat
  var horizontal = false
  var canPull = true
  var pullArea: CGRect?
  let close: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @GestureState private var dragging = false

  func body(content: Content) -> some View {
    let offset = horizontal ? min(distance, 64) : distance
    content
      .offset(
        x: reduced || !horizontal || travel.shown ? 0 : offset,
        y: reduced || horizontal ? 0 : travel.shown ? travel.pulling : max(distance, travel.pulling)
      )
      .opacity(reduced || horizontal ? (travel.shown ? 1 : 0) : 1)
      .allowsHitTesting(travel.shown && !travel.isClosing)
      .simultaneousGesture(
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
          .updating($dragging) { _, dragging, _ in dragging = true }
          .onChanged { value in
            if !horizontal {
              travel.move(
                value, canPull: canPull && (pullArea?.contains(value.startLocation) ?? true))
            }
          }
          .onEnded { value in travel.end(value, reduced: reduced, distance: distance, close: close)
          }
      )
      .onChange(of: dragging) {
        if !dragging { travel.cancelIfNeeded() }
      }
      .task {
        guard !Task.isCancelled else { return }
        travel.open(reduced: reduced)
      }
  }
}

extension SheetTravel {
  /// Restores a pull interrupted by an operating-system gesture.
  fileprivate func cancelIfNeeded() {
    guard recognizedPull != nil, !isClosing else { return }
    Task { @MainActor in
      guard recognizedPull != nil, !isClosing else { return }
      if recognizedPull == true {
        blockActionsUntil = ProcessInfo.processInfo.systemUptime + RecordMotionView.fade
      }
      recognizedPull = nil
      withAnimation(.smooth(duration: Tokens.Motion.SheetMotion.closeMs / 1000)) { pulling = 0 }
    }
  }
}

/// Keeps the dimming layer independent of the scroll view and print grid.
struct SheetDimmer: View {
  let travel: SheetTravel
  let opacity: Double

  var body: some View {
    Rectangle().fill(.black.opacity(travel.shown ? opacity : 0))
  }
}
