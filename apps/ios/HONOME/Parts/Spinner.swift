import SwiftUI

/// Renders the eight-spoke wheel, freezing its phase for reduced motion and fixed routes.
struct Spinner: View {
  var staticFixture = false
  var tint: Color = .inkSecondary
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let paused = staticFixture || reduceMotion
    TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { clock in
      let phase =
        paused ? 0 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
      ZStack {
        ForEach(0..<8) { index in
          Capsule().fill(tint)
            .frame(width: 2, height: 16 * 0.28)
            .offset(y: -(16 - 16 * 0.28) / 2)
            .rotationEffect(.degrees(Double(index) * 45))
            .opacity(1 - Double(index) / 8 * 0.75)
        }
      }
      .rotationEffect(.degrees(phase * 360))
    }
    .frame(width: 16, height: 16)
  }
}

/// Keeps the current recording screens on the same spinner during migration.
typealias RecordSpinner = Spinner
