import CoreText
import HONOMEDesign
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct DaysMonthScale {
  struct Mark: Equatable {
    let day: DaysDate
    let slot: Int
  }

  let marks: [Mark]

  init(_ dates: [DaysDate]) {
    var marks: [Mark] = []
    var previous = ""
    var slot = 0
    for day in dates where day.month != previous {
      if !previous.isEmpty, previous.prefix(4) != day.month.prefix(4) { slot += 1 }
      marks.append(.init(day: day, slot: slot))
      previous = day.month
      slot += 1
    }
    self.marks = marks
  }

  func nearest(to value: CGFloat, keeping selected: Int) -> Int {
    guard !marks.isEmpty else { return 0 }
    var nearest = min(selected, marks.count - 1)
    for (index, mark) in marks.enumerated()
    where abs(CGFloat(mark.slot) - value) < abs(CGFloat(marks[nearest].slot) - value) {
      nearest = index
    }
    return nearest
  }
}

/// A passive drawing. The recognizer belongs to the page so taps and pans can pass underneath.
struct DaysMonthSlip: View {
  let month: String
  let held: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize

  private var heldNumberFont: Font {
    let token = Tokens.DaysText.monthHeld
    let size = token.size * token.scale(at: textSize)
    BundledFonts.register()
    guard let name = token.font.fontName, let font = UIFont(name: name, size: size) else {
      return token.font.font(size: size)
    }
    // Cormorant defaults to old-style digits, which would descend into the gold rule.
    let descriptor = font.fontDescriptor.addingAttributes([
      .featureSettings: [
        [
          UIFontDescriptor.FeatureKey.type: kNumberCaseType,
          UIFontDescriptor.FeatureKey.selector: kUpperCaseNumbersSelector,
        ]
      ]
    ])
    return Font(UIFont(descriptor: descriptor, size: size))
  }

  var body: some View {
    let words = month.split(separator: "-")
    let year = String(words.first ?? "")
    let number = words.last.flatMap { Int($0) }.map(String.init) ?? ""
    let expanded = held && !reduced
    Rectangle().fill(.gold)
      .frame(width: Tokens.MonthThumb.line, height: Tokens.MonthThumb.lineWeight)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
      .background {
        if expanded {
          let padding = Tokens.MonthThumb.textGap + Tokens.MonthThumb.slip
          let above = Tokens.DaysText.monthHeld.size + padding
          let below = Tokens.Typography.caption2.size + padding
          RoundedRectangle(cornerRadius: Tokens.MonthThumb.slipRadius)
            .fill(.paper)
            .frame(height: above + below)
            .offset(y: (below - above) / 2)
        }
      }
      .overlay(alignment: .leading) {
        HStack(alignment: .firstTextBaseline, spacing: expanded ? Tokens.MonthThumb.textGap : 0) {
          if expanded {
            let name = Tokens.Typography.name
            Text(verbatim: number).font(heldNumberFont)
            Text(.mealMonth).font(
              name.font.font(size: name.size * name.scale(at: textSize, placeCap: 1)))
          } else {
            Text(verbatim: number)
              .textStyle(Tokens.Typography.name, placeCap: Tokens.MonthThumb.maxScale, leading: 1)
            Text(.mealMonth)
              .textStyle(Tokens.Typography.name, placeCap: Tokens.MonthThumb.maxScale, leading: 1)
          }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("days.month")
        .padding(.horizontal, Tokens.MonthThumb.slip)
        .background {
          if !expanded { slipPaper }
        }
        .alignmentGuide(VerticalAlignment.center) { $0[.bottom] + Tokens.MonthThumb.textGap }
      }
      .overlay(alignment: .leading) {
        HStack(spacing: 0) {
          Text(verbatim: year)
          Text(.daysMonthYear)
        }
        .textStyle(
          Tokens.Typography.caption2, placeCap: expanded ? 1 : Tokens.MonthThumb.maxScale,
          leading: 1
        )
        .foregroundStyle(.inkSecondary)
        .fixedSize()
        .padding(.horizontal, Tokens.MonthThumb.slip)
        .background {
          if !expanded { slipPaper }
        }
        .alignmentGuide(VerticalAlignment.center) { $0[.top] - Tokens.MonthThumb.textGap }
      }
      .foregroundStyle(.ink)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("days.monthThumb")
  }

  private var slipPaper: some View {
    RoundedRectangle(cornerRadius: Tokens.MonthThumb.slipRadius).fill(.paper)
  }
}

struct DaysMonthTicks: View {
  let marks: [DaysMonthScale.Mark]
  let step: CGFloat
  let offset: CGFloat

  var body: some View {
    Canvas { context, size in
      for mark in marks {
        let y = CGFloat(mark.slot) * step - offset
        guard y >= 0 && y <= size.height else { continue }
        let tick = CGRect(
          x: size.width - Tokens.MonthThumb.tick, y: y,
          width: Tokens.MonthThumb.tick, height: Tokens.MonthThumb.tickWeight)
        context.fill(
          Path(
            tick.insetBy(
              dx: -Tokens.MonthThumb.tickEdge,
              dy: -Tokens.MonthThumb.tickEdge)), with: .color(.paper))
        context.fill(Path(tick), with: .color(.inkSecondary))
      }
    }
    .accessibilityIdentifier("days.monthScale")
  }
}

/// Makes one ownership decision from the first six points. Native scroll views wait for it.
final class DaysThumbGesture: UIGestureRecognizer {
  var canBegin: (CGPoint) -> Bool = { _ in false }
  var stoppedMomentum: () -> Bool = { false }
  var held: (CGPoint) -> Void = { _ in }
  var moved: (CGPoint) -> Void = { _ in }
  var released: () -> Void = {}
  var missedTap: (CGPoint) -> Void = { _ in }

  private var origin: CGPoint?
  private var time: TimeInterval = 0
  private var momentum = false

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    guard origin == nil, touches.count == 1, let touch = touches.first,
      let view, canBegin(touch.location(in: view))
    else {
      finish(cancelled: true)
      return
    }
    origin = touch.location(in: view)
    time = touch.timestamp
    momentum = stoppedMomentum()
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    guard let origin, let touch = touches.first, let view else { return }
    let point = touch.location(in: view)
    if state == .possible {
      let dx = abs(point.x - origin.x)
      let dy = abs(point.y - origin.y)
      guard max(dx, dy) >= 6 else { return }
      let velocity = dy / max(touch.timestamp - time, 1 / 120)
      guard dy > dx, velocity < 900 else {
        state = .failed
        return
      }
      state = .began
      held(origin)
    }
    guard state == .began || state == .changed else { return }
    state = .changed
    moved(point)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    if state == .possible, let origin, momentum {
      state = .recognized
      missedTap(origin)
    } else {
      finish(cancelled: false)
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
    finish(cancelled: true)
  }

  private func finish(cancelled: Bool) {
    switch state {
    case .began, .changed:
      state = cancelled ? .cancelled : .ended
      released()
    case .possible: state = .failed
    default: break
    }
  }

  override func reset() {
    origin = nil
    momentum = false
    super.reset()
  }
}
