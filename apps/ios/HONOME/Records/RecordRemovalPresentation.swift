import HONOMEDesign
import SwiftUI

struct RecordMealMenuAnchor: Equatable {
  let frame: CGRect
  var onRail = false
}

struct RecordMealMenuButton: View {
  let open: () -> Void

  var body: some View {
    RoundGlassButton(icon: .more, action: open)
      .accessibilityIdentifier("days.review.mealMore")
  }
}

/// Confirms exactly the prints supplied by the caller, in newest capture order.
struct RecordRemoveMealSheet: View {
  struct Print: Identifiable {
    struct ID: Hashable {
      let item: UUID?
      let photo: UUID
    }
    let photo: RecordMealPrint
    let inRoll: Bool
    var sourceItemID: UUID?
    var id: ID { .init(item: sourceItemID, photo: photo.id) }
  }

  let prints: [Print]
  var itemCount: Int?
  var canRemove = true
  var committing = false
  let close: () -> Void
  let remove: (@escaping () async -> Void) -> Void
  @State private var travel = SheetTravel()
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var photos: [Print] { prints.filter { !$0.photo.photoAbsent } }
  private var inRoll: Int { photos.filter(\.inRoll).count }
  private var mixed: Bool { inRoll > 0 && inRoll < photos.count }
  private var note: LocalizedStringResource {
    if photos.isEmpty { return .mealRemoveMealNote }
    if inRoll == 0 { return .mealRemoveMealNoteNotInRoll }
    return mixed ? .mealRemoveMealNoteSomeInRoll : .mealRemoveMealNote
  }
  private var accept: String {
    let count = itemCount ?? prints.count
    if count == 1 { return String(localized: .mealRemoveYes) }
    return RecordWords.count(count, .mealRemoveMealYes)
  }

  var body: some View {
    PaperSheet(
      controlID: "record.removeMeal", close: close, footer: AnyView(buttons), travel: travel,
      dimsBook: true, contentBleeds: true, canDismiss: !committing
    ) { width, posture, gutter in
      VStack(alignment: .leading, spacing: space(Tokens.Space.space4)) {
        Text(.mealRemoveMealAsk)
          .textStyle(Tokens.Typography.title)
          .accessibilityIdentifier("record.removeMeal.title")
        ScrollView(.horizontal) {
          let gap = Tokens.Layout.printGap
          let columns: CGFloat = posture == .innerUpright ? 4 : 3
          let edge = max(
            1, (width - (columns - 1) * gap - Tokens.DaysLayout.printReserve) / columns)
          HStack(alignment: .top, spacing: gap) {
            ForEach(prints) { entry in
              VStack(spacing: space(Tokens.Space.space1)) {
                RecordMealImage(print: entry.photo, pixels: 512)
                  .frame(width: edge, height: edge)
                  .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
                if mixed, !entry.photo.photoAbsent, !entry.inRoll {
                  Text(.mealRemoveMealPhotoGoes)
                    .textStyle(Tokens.Typography.caption)
                    .multilineTextAlignment(.center)
                }
              }
              .frame(width: edge)
            }
          }
          .padding(.trailing, gutter)
        }
        .scrollIndicators(.hidden)
        .padding(.trailing, -gutter)
        .accessibilityIdentifier("record.removeMeal.photos")
        VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
          Text(canRemove ? note : .mealChangedNote)
          if inRoll > 0 { Text(.mealRemoveMealInRoll) }
        }
        .textStyle(Tokens.Typography.subhead)
        .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(.ink)
    }
  }

  private var buttons: some View {
    let layout =
      textSize >= .xxxLarge
      ? AnyLayout(VStackLayout(spacing: space(Tokens.Layout.buttonStackGap)))
      : AnyLayout(HStackLayout(spacing: space(Tokens.Layout.buttonStackGap)))
    return layout {
      if textSize < .xxxLarge { cancel }
      let token = Tokens.Typography.body
      WideButton(
        title: JapaneseCounter.display(accept, pointSize: token.size * token.scale(at: textSize)),
        kind: .destructive, tight: true
      ) {
        guard travel.acceptsAction, !committing else { return }
        remove {
          await withCheckedContinuation { continuation in
            guard !travel.isClosing else {
              continuation.resume()
              return
            }
            travel.dismiss(reduced: reduced) { continuation.resume() }
          }
        }
      }
      .disabled(!canRemove)
      .accessibilityIdentifier("record.removeMeal.confirm")
      if textSize >= .xxxLarge { cancel }
    }
    .allowsHitTesting(!committing)
  }

  private var cancel: some View {
    WideButton(title: Text(.mealRemoveNo), kind: .quiet, tight: true) {
      guard travel.acceptsAction, !committing else { return }
      travel.dismiss(reduced: reduced, close: close)
    }
    .accessibilityIdentifier("record.removeMeal.cancel")
  }

  /// Grows the confirmation’s insets with its words.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
