import HONOMEDesign
import SwiftUI

/// The same five choices appear in the card and the panel.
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

  /// Measures the heading and both rows at the chosen text size.
  static func height(at size: DynamicTypeSize) -> CGFloat {
    let scale = Tokens.Typography.nameSmall.scale(at: size)
    return Style.headHeight + 2 * (Style.heightBase + Style.heightScale * scale).rounded()
      + Style.rowGap
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        if let question {
          if let about = question.about, scale <= Style.largeWordScale {
            Text(verbatim: about).lineLimit(1).truncationMode(.tail)
          }
          Text(scale > Style.largeWordScale ? .dishFeelingAsk : question.phrase)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        } else {
          Text(.dishFeeling)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
        }
        Spacer(minLength: 0)
      }
      .textStyle(Tokens.Typography.subhead)
      .foregroundStyle(.ink)
      .frame(height: Style.headHeight)
      VStack(spacing: Style.rowGap) {
        row([.love, .like, .okay])
        row([.notForMe, .declined])
      }
    }
  }

  /// Divides the available width evenly among the row's choices.
  private func row(_ values: [DishFeeling]) -> some View {
    GeometryReader { geometry in
      let gap = scale > Style.largeWordScale ? Style.tightGap : Style.gap
      let width = max(
        0, (geometry.size.width - gap * CGFloat(values.count - 1)) / CGFloat(values.count))
      HStack(spacing: gap) {
        ForEach(values, id: \.self) { value in
          stamp(value).frame(width: width)
        }
      }
    }
    .frame(height: (Style.heightBase + Style.heightScale * scale).rounded())
  }

  /// Keeps the shared seal geometry while showing the selected value.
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

private struct FeelingPressStyle: ButtonStyle {
  let began: () -> Void

  /// Uses the shared press feedback and records the start of the press.
  func makeBody(configuration: Configuration) -> some View {
    PressStyle.words.makeBody(configuration: configuration)
      .onChange(of: configuration.isPressed) { _, down in
        if down { began() }
      }
  }
}
