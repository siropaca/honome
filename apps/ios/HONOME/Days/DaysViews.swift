import HONOMEDesign
import SwiftUI

struct DaysDateLabel: View {
  let title: String

  var body: some View {
    Text(verbatim: title)
      .textStyle(Tokens.DaysText.date)
      .foregroundStyle(.inkSecondary)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityIdentifier("days.date")
  }
}

struct DaysSettingsButton: View {
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      Image(systemName: "gearshape")
        .font(.system(size: 15))
        .foregroundStyle(.ink)
        .frame(width: 44, height: 44)
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .glassEffect(.regular.interactive(), in: .circle)
    .accessibilityIdentifier("settings.open")
  }
}

struct DaysHeader: View {
  let settings: (() -> Void)?

  var body: some View {
    HStack {
      Image(.logoWordmark)
        .resizable()
        .scaledToFit()
        .foregroundStyle(.gold)
        .frame(height: Tokens.Layout.wordmarkHeight)
      Spacer()
      if let settings {
        DaysSettingsButton(open: settings)
      }
    }
    .padding(.horizontal, Tokens.Layout.screenMargin)
  }
}

@Observable
final class DaysTimeVisibility {
  var cover: CGRect?
}

struct DaysPlaceLine: View {
  let meal: DaysMeal
  let example: Bool
  let timeVisibility: DaysTimeVisibility
  let open: () -> Void
  @State private var timeFrame: CGRect = .zero

  var body: some View {
    Group {
      if example {
        words
      } else {
        Button(action: open) { words }
          .buttonStyle(.plain)
          .accessibilityIdentifier("days.meal")
      }
    }
    .padding(.horizontal, Tokens.Layout.screenMargin)
  }

  private var words: some View {
    HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.space2) {
      Text(verbatim: meal.place)
        .textStyle(Tokens.DaysText.place)
        .foregroundStyle(meal.placeKind == .none ? .inkPlaceholder : .ink)
        .lineLimit(1)
      if !example {
        Text(verbatim: meal.time)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .fixedSize()
          .accessibilityIdentifier("days.time")
          .opacity(timeVisibility.cover?.intersects(timeFrame) == true ? 0 : 1)
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
          } action: {
            timeFrame = $0
          }
      }
      Spacer(minLength: 0)
    }
    .contentShape(.rect)
  }
}

struct DaysWaitingPhoto: View {
  var body: some View {
    Rectangle()
      .fill(.surface)
      .overlay {
        GeometryReader { geometry in
          let edge = min(geometry.size.width, geometry.size.height) / 4
          Image(.logoSymbol)
            .resizable()
            .scaledToFit()
            .foregroundStyle(.inkPlaceholder)
            .opacity(0.35)
            .frame(width: edge, height: edge)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .accessibilityIdentifier("days.waitingPhoto")
  }
}

struct DaysLoadingRows: View {
  let edge: CGFloat

  var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space5) {
      ForEach(Array([1, 3, 2].enumerated()), id: \.offset) { index, count in
        VStack(alignment: .leading, spacing: Tokens.DaysLayout.dateGap) {
          if index < 2 {
            placeholder(width: edge * 1.2, height: Tokens.Space.space3)
          }
          placeholder(width: edge * 1.5, height: Tokens.Space.space4)
          HStack(spacing: Tokens.Layout.printGap) {
            ForEach(0..<count, id: \.self) { _ in
              DaysWaitingPhoto()
                .frame(width: edge, height: edge)
                .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
            }
          }
        }
      }
    }
    .padding(.horizontal, Tokens.Layout.screenMargin)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func placeholder(width: CGFloat, height: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
      .fill(.surface)
      .frame(width: width, height: height)
  }
}

struct DaysStartNote: View {
  @ScaledMetric(relativeTo: .body) private var scale = 1.0

  var body: some View {
    GeometryReader { geometry in
      let width = min(196 * scale, max(0, geometry.size.width - 136))
      Image(.daysStartHere)
        .resizable()
        .scaledToFit()
        .foregroundStyle(.ink)
        .frame(width: width, alignment: .trailing)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 114)
        .padding(.bottom, 39)
      Canvas { context, size in
        var line = Path()
        line.move(to: CGPoint(x: 11.2, y: 13.4))
        line.addCurve(
          to: CGPoint(x: 49.4, y: 29.8), control1: CGPoint(x: 23.3, y: 13.5),
          control2: CGPoint(x: 39.3, y: 21.2))
        line.addCurve(
          to: CGPoint(x: 52.4, y: 42), control1: CGPoint(x: 54.4, y: 34),
          control2: CGPoint(x: 56.8, y: 39.8))
        line.addCurve(
          to: CGPoint(x: 44.7, y: 37.4), control1: CGPoint(x: 48.5, y: 44),
          control2: CGPoint(x: 43.9, y: 41.7))
        line.addCurve(
          to: CGPoint(x: 49.4, y: 29.8), control1: CGPoint(x: 45.2, y: 34.5),
          control2: CGPoint(x: 47, y: 31.9))
        line.addCurve(
          to: CGPoint(x: 69.5, y: 30), control1: CGPoint(x: 54.9, y: 25),
          control2: CGPoint(x: 63.6, y: 26.2))
        line.addCurve(
          to: CGPoint(x: 84, y: 68), control1: CGPoint(x: 78.9, y: 36.1),
          control2: CGPoint(x: 84.2, y: 48.6))
        line.move(to: CGPoint(x: 77.3, y: 61.8))
        line.addQuadCurve(to: CGPoint(x: 84, y: 68), control: CGPoint(x: 81.5, y: 64.8))
        line.addQuadCurve(to: CGPoint(x: 89.5, y: 61.1), control: CGPoint(x: 87.5, y: 62.7))
        let shifted = line.offsetBy(dx: size.width - 124, dy: size.height - 74)
        context.stroke(
          shifted, with: .color(.ink),
          style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
      }
    }
    .frame(height: 145)
    .background {
      LinearGradient(
        colors: [.paper.opacity(0), .paper, .paper], startPoint: .top, endPoint: .bottom)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityIdentifier("days.startHere")
    .allowsHitTesting(false)
  }
}
