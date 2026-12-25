import HONOMEDesign
import SwiftUI

/// The finder’s two choices, driven by the projected meal rather than the last button pressed.
struct RecordMealControl: View {
  let title: LocalizedStringResource
  let count: Int?
  let joins: Bool
  let select: (Bool) -> Void

  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    if let count {
      HStack(spacing: 0) {
        side(title, count: count, selected: joins, new: false)
        side(.mealFresh, selected: !joins, new: true)
      }
      .padding(4)
      .recordGlass(radius: 22)
    } else {
      Text(.mealFresh)
        .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
        .fontWeight(.semibold)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .recordGlass(radius: 22)
    }
  }

  /// Shows the ordinal as one text run and keeps it readable when large type hides it.
  private func side(
    _ title: LocalizedStringResource, count: Int? = nil, selected: Bool, new: Bool
  ) -> some View {
    Button {
      select(new)
    } label: {
      Group {
        if let count, textSize <= .large {
          Text("\(Text(title)) \(count)\(Text(.mealDishOrder))")
        } else {
          Text(title)
        }
      }
      .lineLimit(1)
      .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
      .fontWeight(selected ? .bold : .medium)
      .foregroundStyle(selected ? Color.ink : .inkSecondary)
      .padding(.horizontal, 11)
      .frame(height: 36)
      .background(.ink.opacity(selected ? 0.24 : 0), in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(title))
    .accessibilityValue(count.map { Text("\($0)\(Text(.mealDishOrder))") } ?? Text(verbatim: ""))
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier(new ? "record.meal.new" : "record.meal.join")
  }
}

/// The existing place, a muted empty place, or an active measurement.
struct RecordPlaceLabel: View {
  let name: String
  let locating: Bool
  let empty: Bool
  var staticFixture = false

  var body: some View {
    HStack(spacing: 7) {
      if locating {
        RecordSpinner(staticFixture: staticFixture)
      } else {
        RecordPin().stroke(style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
          .frame(width: 18, height: 18)
          .foregroundStyle(.gold)
      }
      Text(verbatim: name)
        .lineLimit(1)
        .textStyle(locating ? Tokens.Typography.subhead : Tokens.Typography.name, placeCap: 1.35)
        .foregroundStyle(locating || empty ? Color.inkSecondary : .ink)
      Image(systemName: "chevron.down").font(.system(size: 12, weight: .medium))
    }
    .padding(.horizontal, 16)
    .frame(height: 44)
    .recordGlass(radius: 22)
  }
}

/// Draws the 24-unit pin outline and center from the shared icon grid.
private nonisolated struct RecordPin: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: 12, y: 21))
    path.addQuadCurve(to: CGPoint(x: 6, y: 10.5), control: CGPoint(x: 6, y: 15.4))
    path.addArc(
      center: CGPoint(x: 12, y: 10.5), radius: 6,
      startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
    path.addQuadCurve(to: CGPoint(x: 12, y: 21), control: CGPoint(x: 18, y: 15.4))
    path.closeSubpath()
    path.addEllipse(in: CGRect(x: 9.8, y: 8.3, width: 4.4, height: 4.4))
    return path.applying(.init(scaleX: rect.width / 24, y: rect.height / 24))
  }
}

/// Renders the eight-spoke wheel, freezing its phase for reduced motion and fixed routes.
struct RecordSpinner: View {
  var staticFixture = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let paused = staticFixture || reduceMotion
    TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { clock in
      let phase =
        paused ? 0 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
      ZStack {
        ForEach(0..<8) { index in
          Capsule().fill(.inkSecondary)
            .frame(width: 2, height: 16 * 0.28)
            .offset(y: -(16 - 16 * 0.28) / 2)
            .rotationEffect(.degrees(Double(index) * 45))
            .opacity(1 - Double(index) / 8 * 0.75)
        }
      }
      .rotationEffect(.degrees(phase * 360))
    }
    .frame(width: 16, height: 16)
    .accessibilityHidden(true)
  }
}

/// The location explanation shown before the first photo and system question.
struct RecordFirstShot: View {
  let fresh: Bool

  var body: some View {
    VStack(spacing: 0) {
      if fresh {
        Text(.cameraFirst).textStyle(Tokens.Typography.name, placeCap: 1.35)
      }
      Text(.cameraFirstNote)
        .textStyle(Tokens.Typography.caption, placeCap: 1.35)
        .fixedSize(horizontal: false, vertical: true)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .recordGlass(radius: 20)
  }
}

/// A preview notice with a secondary line or an action beside the message.
struct RecordPhotoNotice: View {
  let title: LocalizedStringResource
  var detail: String? = nil
  var action: LocalizedStringResource? = nil
  var perform: () -> Void = {}

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: Tokens.Space.space3) {
        lines
        actionButton
      }
      .fixedSize(horizontal: true, vertical: false)
      VStack(spacing: 0) {
        lines
        actionButton
      }
    }
    .padding(.horizontal, Tokens.Space.space4)
    .frame(minHeight: 40)
    .recordGlass(radius: 22)
  }

  private var lines: some View {
    VStack(spacing: 0) {
      Text(title)
      if let detail { Text(verbatim: detail).foregroundStyle(.inkSecondary) }
    }
    .textStyle(Tokens.Typography.footnote)
    .multilineTextAlignment(.center)
    .padding(.vertical, Tokens.Space.space2)
  }

  @ViewBuilder private var actionButton: some View {
    if let action {
      Button(action, action: perform)
        .buttonStyle(.plain)
        .textStyle(Tokens.Typography.footnote)
        .fontWeight(.semibold)
        .foregroundStyle(.gold)
        .frame(minHeight: 44)
    }
  }
}

/// Uses the name step with the bold Mincho face used in the strip.
struct RecordStripName: View {
  let text: Text
  var muted = false
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let token = Tokens.Typography.name
    let points = token.size * token.scale(at: size, placeCap: Tokens.Typography.stripTextCap)
    text.font(FontRole.minchoBold.font(size: points))
      .lineHeight(.exact(points: points * 1.22))
      .foregroundStyle(muted ? Color.inkPlaceholder : .ink)
      .lineLimit(1)
  }
}

/// The two place tiles share a border, a check, and the same icon and type positions.
struct RecordPlaceTileLabel: View {
  let name: Text
  let icon: String
  let selected: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Group {
          if icon == "mappin.circle" {
            RecordPin().stroke(style: .init(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
              .frame(width: 22, height: 22)
          } else {
            Image(systemName: icon).font(.system(size: 20))
          }
        }
        .foregroundStyle(selected ? Color.ink : .inkSecondary)
        Spacer()
        if selected { Image(systemName: "checkmark").font(.system(size: 16)) }
      }
      Spacer(minLength: 8)
      name.textStyle(Tokens.Typography.name, placeCap: 1.35).lineLimit(1)
    }
    .padding(Tokens.Space.space4)
    .frame(maxWidth: .infinity).frame(height: 84)
    .overlay(
      RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
        .strokeBorder(selected ? Color.ink : .rule, lineWidth: 0.5)
    )
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// Rows share the mock’s shop icon, checked state, secondary line and separator.
struct RecordShopRow: View {
  let name: Text
  let icon: String
  var selected = false
  var detail: LocalizedStringResource? = nil

  var body: some View {
    HStack(spacing: Tokens.Space.space3) {
      Image(systemName: icon).font(.system(size: 18)).foregroundStyle(.inkSecondary)
      VStack(alignment: .leading, spacing: 0) {
        name.textStyle(Tokens.Typography.name)
        if let detail {
          Text(detail).textStyle(Tokens.Typography.caption).foregroundStyle(.inkSecondary)
        }
      }
      Spacer()
      if selected { Image(systemName: "checkmark").font(.system(size: 16)) }
    }
    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
    .contentShape(.rect)
    .overlay(alignment: .bottom) { Rectangle().fill(.rule).frame(height: 0.5) }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
