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
                value: RecordWords.stripCaption(current: true, when: example.time))
              RecordStripName(text: Text(verbatim: example.place))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .opacity(Tokens.Opacity.exampleRecord)
          .padding(.leading, Tokens.Layout.CapsuleInset.regular)
          .padding(.trailing, Self.gap + plus + Self.trailing)
          .allowsHitTesting(false)
        } else if let records {
          RecordBandContents(
            model: records, records: records.snapshot, openMeal: openMeal,
            leading: Tokens.Layout.CapsuleInset.regular, trailing: Self.gap + plus + Self.trailing,
            historyLoading: historyLoading,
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

  /// Keeps only this accessory’s active question surface registered.
  private func updateQuestionSurface(_ surface: RecordBandModel.QuestionSurface) {
    if registeredModel !== records {
      registeredModel?.setQuestionSurface(nil, id: questionSurfaceID, worker: questionWorker)
      registeredModel = records
    }
    records?.setQuestionSurface(surface, id: questionSurfaceID, worker: questionWorker)
  }

  /// Opens the account worker used by the accessory’s question.
  private func questionWorker() async -> RecordSync? { await account?.openRecordSync() }
}

#Preview("The strip", traits: .sizeThatFitsLayout) {
  NowStrip()
    .frame(width: 360, height: 48)
    .background(.paper)
}
