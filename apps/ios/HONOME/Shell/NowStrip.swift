import HONOMEAccount
import HONOMEDesign
import HONOMEShell
import HONOMEStore
import SwiftUI

/// いまの食事の帯, before the first record (docs/ux/recording.md "いまの食事の帯"): the words that
/// point to the gold ＋, and the ＋. The OS sets the strip's height, which differs by device and
/// placement, so the ＋ takes its size from the height it is given, and the words grow with the
/// text size only up to `Tokens.Typography.stripTextCap`, set tight to fit two lines.
struct NowStrip: View {
  var records: RecordBandModel?
  var openMeal: ((RecordSnapshot) -> Void)?
  var removed = false
  var historyLoading = false
  var example: DaysMeal?
  /// The sheet, card and camera are owned by the tab shell.
  var questionUncovered: Bool?
  @Environment(\.scenePhase) private var phase
  @Environment(\.recordQuestionAccount) private var account
  @State private var questionSurfaceID = UUID()
  @State private var registeredModel: RecordBandModel?

  private struct QuestionObservationKey: Equatable {
    let model: ObjectIdentifier?
    let surface: RecordBandModel.QuestionSurface
  }

  private var questionObservation: QuestionObservationKey {
    let ready =
      account?.recordsCanSync == true && records?.snapshot != nil
      && records?.receivingInitialRecords == false && !historyLoading
    return .init(
      model: records.map(ObjectIdentifier.init),
      surface: .init(
        entry: ready && phase == .active ? account?.recordBandForeground.entry : nil,
        online: account?.recordsOnline == true,
        uncovered: questionUncovered == true && records?.notice == nil && records?.toast == nil
          && account?.signInToast == nil,
        previousMealID: records?.snapshot?.band == .previous ? records?.snapshot?.meal?.id : nil))
  }
  /// The line height of the words as a ratio of their size: the running-text leading of the
  /// token would not let two lines fit (the spec mock's `stripLeading`).
  private static let leading: CGFloat = 1.3
  /// The gap between the words and the ＋.
  private static let gap: CGFloat = 10
  /// The space between the ＋ and the strip's right end: half of what the ＋ is shorter than
  /// the strip (AddButton.inset).
  private static let trailing: CGFloat = AddButton.inset / 2

  var body: some View {
    let observation = questionObservation
    GeometryReader { strip in
      let plus = max(strip.size.height - AddButton.inset, 0)
      Group {
        if let example, records?.snapshot?.meal == nil {
          HStack(spacing: Self.gap) {
            if let photo = example.dishes.first?.photo,
              let pixels = DaysExample.image(photo, print: true)?.cgImage
            {
              RecordStripPrint(pixels: pixels, overlaps: false)
            }
            VStack(alignment: .leading, spacing: 0) {
              RecordStripCaption(
                value: RecordWords.stripCaption(current: true, clock: example.time))
              RecordStripName(text: Text(verbatim: example.place))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .opacity(0.3)
          .padding(.leading, Tokens.Layout.CapsuleInset.regular)
          .padding(.trailing, Self.gap + plus + Self.trailing)
          .allowsHitTesting(false)
        } else if let records {
          RecordBandContents(
            model: records, records: records.snapshot, openMeal: openMeal,
            leading: Tokens.Layout.CapsuleInset.regular, trailing: Self.gap + plus + Self.trailing,
            removed: removed, historyLoading: historyLoading,
            asks: records.showsQuestion(
              in: observation.surface.entry, uncovered: observation.surface.uncovered),
            canPresentMeal: { [generation = account?.generation] in
              account?.generation == generation
            }
          )
        } else {
          Text(.stripEmpty)
            .textStyle(
              Tokens.Typography.footnote, placeCap: Tokens.Typography.stripTextCap,
              leading: Self.leading
            )
            .foregroundStyle(.inkSecondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Tokens.Layout.CapsuleInset.regular)
            .padding(.trailing, Self.gap + plus + Self.trailing)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .overlay(alignment: .trailing) {
        AddButton(stripHeight: strip.size.height, shoot: records?.startCamera)
          .padding(.trailing, Self.trailing)
      }

    }
    .onAppear { updateQuestionSurface(observation.surface) }
    .onChange(of: observation) { _, next in updateQuestionSurface(next.surface) }
    .onDisappear {
      registeredModel?.setQuestionSurface(nil, id: questionSurfaceID, worker: questionWorker)
      registeredModel = nil
    }
    #if INTERNAL && targetEnvironment(simulator)
      .overlay(alignment: .leading) { RecordViewIdentityProbe(name: "tests.record.bandIdentity") }
    #endif
  }

  private func updateQuestionSurface(_ surface: RecordBandModel.QuestionSurface) {
    if registeredModel !== records {
      registeredModel?.setQuestionSurface(nil, id: questionSurfaceID, worker: questionWorker)
      registeredModel = records
    }
    records?.setQuestionSurface(surface, id: questionSurfaceID, worker: questionWorker)
  }

  private func questionWorker() async -> RecordSync? { await account?.openRecordSync() }
}

/// The gold ＋, where every record starts (docs/ux/recording.md). It opens the ways to record
/// from 段 2; until then it does nothing when pressed, and gives no touch feedback either, since
/// nothing moves. The button shows its name in the large content
/// viewer at the largest text sizes, since its size does not grow with the text.
/// It is drawn as the spec mock draws it (apps/spec/src/shell/Strip.tsx): a gold circle with a
/// thin light line just inside its edge, casting a shadow of ink.
struct StripAddCenter: PreferenceKey {
  static let defaultValue: CGPoint? = nil

  static func reduce(value: inout CGPoint?, nextValue: () -> CGPoint?) {
    if let next = nextValue() { value = next }
  }
}

struct AddButton: View {
  /// How much shorter the ＋ is than the strip, keeping half of it to the strip's edge.
  static let inset: CGFloat = 12
  /// The least size of the place that takes a press (HIG: 44pt).
  static let minTarget: CGFloat = 44
  /// The size of the plus's box against the button (the spec mock's 0.52).
  private static let plusRatio: CGFloat = 0.52
  /// How much of its box the spec mock's plus spans: from 5 to 19 of the 24 grid, with round
  /// caps of half its 1.8 line on each end (packages/design icons.ts `plus`).
  private static let mockPlusSpan: CGFloat = (14 + 1.8) / 24
  /// How wide SF Symbols draws `plus` against its point size, at the Light weight (measured
  /// with Xcode 27.3: 15pt wide at 19pt, 78pt at 100pt). The plus is set at the point size that
  /// draws it as wide as the mock draws it; at the mock's own size it would be a quarter wider.
  private static let symbolPlusSpan: CGFloat = 0.78
  /// The line inside the edge (the spec mock's `inset 0 0 0 0.75px rgba(255,255,255,0.3)`).
  private static let edgeWidth: CGFloat = 0.75
  private static let edgeOpacity: Double = 0.3
  /// The shadow (the spec mock's `0 6px 16px`, ink at 0.22): SwiftUI's radius is half of the
  /// CSS blur.
  private static let shadowRadius: CGFloat = 8
  private static let shadowDrop: CGFloat = 6
  private static let shadowOpacity: Double = 0.22

  /// The height the OS gives the strip the ＋ sits in.
  let stripHeight: CGFloat
  var shoot: (() -> Void)?

  @Environment(\.self) private var environment

  private var size: CGFloat { max(stripHeight - Self.inset, 0) }

  /// The ink of the light paper, in either appearance: the shadow is the dark a sheet casts,
  /// which the spec mock keeps the same on dark paper (whose ink is light).
  private var shadowInk: Color {
    var light = environment
    light.colorScheme = .light
    return Color(Color.ink.resolve(in: light)).opacity(Self.shadowOpacity)
  }

  var body: some View {
    Group {
      if let shoot {
        Menu {
          Button(action: shoot) { Label(.recordShoot, systemImage: "camera") }
            .accessibilityIdentifier("record.shoot")
        } label: {
          control
        }
        .buttonStyle(.plain)
      } else {
        Button {
        } label: {
          control
        }
        .buttonStyle(StillButtonStyle())
      }
    }
    .background {
      GeometryReader { geometry in
        let frame = geometry.frame(in: .global)
        Color.clear.preference(
          key: StripAddCenter.self,
          value: CGPoint(
            x: frame.midX, y: frame.minY - Tokens.Space.space1))
      }
    }
    .accessibilityIdentifier("record.add")
    .accessibilityShowsLargeContentViewer {
      Image(systemName: "plus")
      Text(.stripAdd)
    }
  }

  /// The same circle is used for the live menu and the account-stage fixture.
  private var control: some View {
    plus
      .frame(width: size, height: size)
      .background {
        Circle().fill(.gold).shadow(color: shadowInk, radius: Self.shadowRadius, y: Self.shadowDrop)
      }
      .overlay {
        Circle().strokeBorder(.white.opacity(Self.edgeOpacity), lineWidth: Self.edgeWidth)
      }
      .contentShape(.circle.inset(by: -max(Self.minTarget - size, 0) / 2))
  }

  /// The point size of the plus, drawing it as wide as the spec mock's.
  private var plusPointSize: CGFloat {
    ((size * Self.plusRatio).rounded() * Self.mockPlusSpan / Self.symbolPlusSpan).rounded()
  }

  /// The plus, in the Light weight of the symbols outside the tab bar (docs/design/tokens.md
  /// "アイコン (記号)").
  private var plus: some View {
    Image(systemName: "plus")
      .font(.system(size: plusPointSize, weight: .light))
      .foregroundStyle(.onGold)
  }
}

/// A button that does not change when pressed: for a button that does nothing yet.
struct StillButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}

#Preview("The strip", traits: .sizeThatFitsLayout) {
  NowStrip()
    .frame(width: 360, height: 48)
    .background(.paper)
}
