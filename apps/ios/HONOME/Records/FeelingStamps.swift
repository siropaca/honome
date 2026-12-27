import HONOMEDesign
import SwiftUI

/// The same four seals appear in the card and the panel.
struct FeelingStamps: View {
  struct Question {
    var about: String?
    let phrase: LocalizedStringResource
  }

  let feeling: DishFeeling?
  let question: Question?
  var pressBegan: (DishFeeling?) -> Void = { _ in }
  let choose: (DishFeeling?) -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  typealias Style = Tokens.FeelingStamp
  private var scale: CGFloat { Tokens.Typography.nameSmall.scale(at: textSize) }

  static func height(at size: DynamicTypeSize) -> CGFloat {
    Style.headHeight
      + (Style.heightBase + Style.heightScale * Tokens.Typography.nameSmall.scale(at: size))
      .rounded()
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        if let question {
          if let about = question.about {
            Text(verbatim: about).lineLimit(1).truncationMode(.tail)
          }
          Text(question.phrase).lineLimit(1).fixedSize(horizontal: true, vertical: false)
        } else {
          Text(.dishFeeling)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
        }
        Spacer(minLength: 0)
        if feeling != nil, question == nil {
          Button {
            choose(nil)
          } label: {
            Text(.dishFeelingClear)
              .textStyle(Tokens.Typography.subhead)
              .foregroundStyle(.shu)
              .frame(minHeight: Style.headHeight)
              .contentShape(.rect)
          }
          .buttonStyle(FeelingPressStyle { pressBegan(nil) })
          .accessibilityIdentifier("record.feeling.clear")
        }
      }
      .textStyle(Tokens.Typography.subhead)
      .foregroundStyle(.ink)
      .frame(height: Style.headHeight)
      FeelingStampLayout(gap: scale > Style.largeWordScale ? Style.tightGap : Style.gap) {
        ForEach(DishFeeling.allCases, id: \.self) { value in
          stamp(value)
        }
      }
      .frame(height: (Style.heightBase + Style.heightScale * scale).rounded())
    }
  }

  private func stamp(_ value: DishFeeling) -> some View {
    let selected = feeling == value
    let outer = RoundedRectangle(cornerRadius: Style.radius)
    return Button {
      choose(value)
    } label: {
      Text(value.label)
        .textStyle(Tokens.Typography.nameSmall)
        .foregroundStyle(selected ? Color.paper : .ink)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, Style.innerInset + Style.innerStroke)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(selected ? Color.ink : .clear, in: outer)
        .overlay {
          outer.strokeBorder(
            .ink.opacity(selected ? 1 : Style.outerInk), lineWidth: Style.outerStroke)
        }
        .overlay {
          RoundedRectangle(cornerRadius: Style.radius - Style.innerRadiusInset)
            .strokeBorder(
              selected ? Color.paper : .ink.opacity(Style.innerInk),
              lineWidth: selected ? Style.innerStroke.rounded(.up) : Style.innerStroke
            )
            .padding(Style.innerInset)
        }
        .contentShape(.rect)
    }
    .buttonStyle(FeelingPressStyle { pressBegan(value) })
    .accessibilityIdentifier("record.feeling.\(value.rawValue)")
  }
}

/// Gives each seal its word's width plus the same share of the remaining space.
private struct FeelingStampLayout: Layout {
  let gap: CGFloat

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) -> CGSize {
    let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
    return CGSize(
      width: proposal.width ?? ideal.reduce(0) { $0 + $1.width } + gaps(subviews.count),
      height: proposal.height ?? ideal.map(\.height).max() ?? 0)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
    let total = ideal.reduce(0, +)
    let available = max(0, bounds.width - gaps(ideal.count))
    let share = max(0, available - total) / CGFloat(max(1, ideal.count))
    let ratio = total > 0 ? min(1, available / total) : 1
    var x = bounds.minX
    for (subview, width) in zip(subviews, ideal) {
      let actual = width * ratio + share
      subview.place(
        at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
        proposal: ProposedViewSize(width: actual, height: bounds.height))
      x += actual + gap
    }
  }

  private func gaps(_ count: Int) -> CGFloat { CGFloat(max(0, count - 1)) * gap }
}

private struct FeelingPressStyle: ButtonStyle {
  let began: () -> Void

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.6 : 1)
      .onChange(of: configuration.isPressed) { _, down in
        if down { began() }
      }
  }
}
