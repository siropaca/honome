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
          let token = Tokens.Typography.footnote
          JapaneseCounter.display(
            String(localized: title) + " "
              + JapaneseCounter.join(count, counter: String(localized: .mealDishOrder)),
            pointSize: token.size * token.scale(at: textSize, placeCap: 1.35))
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
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(spacing: 0) {
      if fresh {
        let token = Tokens.Typography.name
        JapaneseCounter.display(
          String(localized: .cameraFirst),
          pointSize: token.size * token.scale(at: textSize, placeCap: 1.35),
          compactInlineNumber: true
        )
        .textStyle(token, placeCap: 1.35)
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
    .recordGlass(tint: .surface)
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
        .textStyle(Tokens.Typography.subhead)
        .fontWeight(.medium)
        .foregroundStyle(.gold)
        .frame(minHeight: 44)
    }
  }
}

/// Uses the name step with the bold Mincho face used in the strip.
struct RecordStripName: View {
  let text: Text
  var muted = false
  var body: some View {
    text.textStyle(
      Tokens.Typography.name, placeCap: Tokens.Typography.stripTextCap,
      leading: 1.22, face: .minchoBold
    )
    .foregroundStyle(muted ? Color.inkPlaceholder : .ink)
    .lineLimit(1)
  }
}

/// The two place tiles share a border, a check, and the same icon and type positions.
struct RecordPlaceTileLabel: View {
  let name: Text
  let icon: String
  let selected: Bool
  var waiting = false
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let stacked = textSize.isAccessibilitySize
    let gap = Tokens.Space.scaled(Tokens.Space.space3, at: textSize)
    let inset = Tokens.Space.scaled(Tokens.Space.space4, at: textSize)
    Group {
      if stacked {
        HStack(spacing: gap) {
          mark
          title.frame(maxWidth: .infinity, alignment: .leading)
          if selected { RecordPlaceGlyph(kind: .check, size: 18) }
        }
        .padding(.vertical, Tokens.Space.space1)
        .frame(minHeight: 52)
      } else {
        VStack(alignment: .leading, spacing: gap) {
          HStack {
            mark
            Spacer(minLength: 0)
            if selected { RecordPlaceGlyph(kind: .check, size: 18) }
          }
          title
        }
        .padding(.vertical, inset)
        .frame(minHeight: 84)
      }
    }
    .padding(.horizontal, inset)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(
      RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
        .strokeBorder(selected ? Color.ink : .rule, lineWidth: Tokens.Line.hairline)
    )
    .contentShape(.rect)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var mark: some View {
    Group {
      if icon == "mappin.circle" {
        RecordPin().stroke(style: .init(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
          .frame(width: 22, height: 22)
      } else {
        RecordPlaceGlyph(kind: .home, size: 22)
      }
    }
    .foregroundStyle(selected ? Color.ink : .inkSecondary)
  }

  private var title: some View {
    name.textStyle(Tokens.Typography.name).lineLimit(1)
      .foregroundStyle(waiting ? Color.inkSecondary : .ink)
  }
}

/// Rows share the mock’s shop icon, checked state, secondary line and separator.
struct RecordShopRow: View {
  let name: Text
  let icon: String
  var selected = false
  var detail: LocalizedStringResource? = nil
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    HStack(spacing: Tokens.Space.scaled(Tokens.Space.space3, at: textSize)) {
      RecordPlaceGlyph(kind: icon == "plus" ? .plus : .shop, size: 20)
        .foregroundStyle(.inkSecondary)
      VStack(alignment: .leading, spacing: 0) {
        name.textStyle(Tokens.Typography.name)
        if let detail {
          Text(detail).textStyle(Tokens.Typography.caption).foregroundStyle(.inkSecondary)
        }
      }
      Spacer()
      if selected { RecordPlaceGlyph(kind: .check, size: 18) }
    }
    .padding(.vertical, Tokens.Space.scaled(Tokens.Space.space2, at: textSize))
    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
    .contentShape(.rect)
    .overlay(alignment: .bottom) { Rectangle().fill(.rule).frame(height: Tokens.Line.hairline) }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

/// Draws the shared 24-unit house, shop, check and plus outlines at the mock's sizes.
struct RecordPlaceGlyph: View {
  let kind: PlaceGlyphShape.Kind
  let size: CGFloat

  var body: some View {
    PlaceGlyphShape(kind: kind)
      .stroke(
        style: StrokeStyle(
          lineWidth: (kind == .shop || kind == .home ? 1.5 : 1.8) * size / 24, lineCap: .round,
          lineJoin: .round)
      )
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

nonisolated struct PlaceGlyphShape: Shape {
  enum Kind { case home, shop, check, plus }
  let kind: Kind

  /// Builds the vector lines from the shared design icon coordinates.
  func path(in rect: CGRect) -> Path {
    var path = Path()
    switch kind {
    case .home:
      path.addLines([.init(x: 4.5, y: 11), .init(x: 12, y: 4.5), .init(x: 19.5, y: 11)])
      path.addLines([
        .init(x: 6.5, y: 9.5), .init(x: 6.5, y: 19.5), .init(x: 17.5, y: 19.5),
        .init(x: 17.5, y: 9.5),
      ])
      addDoor(to: &path, floor: 19.5)
    case .shop:
      path.addLines([.init(x: 5, y: 4.5), .init(x: 19, y: 4.5), .init(x: 20.5, y: 9)])
      for center in [18.375, 14.125, 9.875, 5.625] {
        path.addArc(
          center: .init(x: center, y: 9), radius: 2.125,
          startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
      }
      path.closeSubpath()
      path.addLines([
        .init(x: 5, y: 11.5), .init(x: 5, y: 20.5), .init(x: 19, y: 20.5),
        .init(x: 19, y: 11.5),
      ])
      addDoor(to: &path, floor: 20.5)
    case .check:
      path.addLines([.init(x: 5, y: 12.5), .init(x: 9.5, y: 17), .init(x: 19, y: 7.5)])
    case .plus:
      path.addLines([.init(x: 12, y: 5), .init(x: 12, y: 19)])
      path.addLines([.init(x: 5, y: 12), .init(x: 19, y: 12)])
    }
    return path.applying(.init(scaleX: rect.width / 24, y: rect.height / 24))
  }

  /// Adds the five-unit doorway to a house or storefront.
  private func addDoor(to path: inout Path, floor: CGFloat) {
    path.addLines([
      .init(x: 10, y: floor), .init(x: 10, y: floor - 5),
      .init(x: 14, y: floor - 5), .init(x: 14, y: floor),
    ])
  }
}

/// Draws the mock's three filled dots on the same grid as the other camera controls.
struct RecordMoreGlyph: View {
  var body: some View {
    HStack(spacing: (6 - 3.2) * 20 / 24) {
      ForEach(0..<3) { _ in Circle().frame(width: 3.2 * 20 / 24, height: 3.2 * 20 / 24) }
    }
    .frame(width: 44, height: 44)
    .recordGlass()
  }
}
