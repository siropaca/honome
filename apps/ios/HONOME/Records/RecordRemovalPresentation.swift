import HONOMEDesign
import SwiftUI

struct RecordMealMenuAnchor: Equatable {
  let frame: CGRect
  var onRail = false
}

struct RecordMealMenuButton: View {
  let open: () -> Void

  var body: some View {
    Button(action: open) { RecordMealMenuGlyph() }
      .buttonStyle(.plain)
      .accessibilityIdentifier("days.review.mealMore")
  }
}

struct RecordMealMenuGlyph: View {
  var body: some View {
    // The ink and the glass of the back button it stands across from, and of the date between them.
    RecordMealDots(color: .ink)
      .frame(width: RecordMealBandLayout.closeSize, height: RecordMealBandLayout.closeSize)
      .contentShape(.circle)
      .glassEffect(.regular.interactive(), in: .circle)
  }
}

/// Places the same menu beside either the page's button or the Duo's rail button.
struct RecordMealRemovalPopover: View {
  let heading: String
  let anchor: RecordMealMenuAnchor?
  let close: () -> Void
  let remove: () -> Void

  var body: some View {
    GeometryReader { geometry in
      let global = geometry.frame(in: .global)
      let frame = anchor?.frame.offsetBy(dx: -global.minX, dy: -global.minY)
      let right =
        frame.map {
          anchor?.onRail == true
            ? $0.minX - Tokens.Space.space2 - Tokens.Layout.screenMargin : $0.maxX
        }
        ?? geometry.size.width - Tokens.Layout.screenMargin
      let top = frame?.maxY ?? geometry.safeAreaInsets.top + 54
      ZStack(alignment: .topTrailing) {
        Color.clear.contentShape(.rect).onTapGesture(perform: close)
        RecordRemovalMenu(heading: heading, remove: remove, wholeMeal: true)
          .frame(width: min(264, max(0, right - Tokens.Layout.screenMargin)))
          .padding(.top, max(0, top + 4))
          .padding(.trailing, max(0, geometry.size.width - right))
      }
      .onChange(of: geometry.size) { close() }
    }
  }
}

/// The same menu rows are used below the meal and dish buttons.
struct RecordRemovalMenu: View {
  var heading: String?
  var edit: (() -> Void)?
  let remove: () -> Void
  var wholeMeal = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let heading {
        Text(verbatim: heading)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
          .lineLimit(1)
          .padding(.horizontal, Tokens.Space.space4)
          .padding(.top, Tokens.Space.space2)
      }
      if let edit {
        Button(action: edit) { row(.dishEdit, icon: "pencil", color: .ink) }
          .accessibilityIdentifier("record.dish.edit")
      }
      Button(role: .destructive, action: remove) {
        row(wholeMeal ? .mealRemoveMeal : .mealRemove, icon: "nosign", color: .shu)
      }
      .accessibilityIdentifier(wholeMeal ? "record.removeMeal.open" : "record.meal.remove")
    }
    .buttonStyle(.plain)
    .padding(.vertical, Tokens.Space.space2)
    .background(.regularMaterial, in: .rect(cornerRadius: 24))
    .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.rule.opacity(0.55)) }
    .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
  }

  private func row(_ title: LocalizedStringResource, icon: String, color: Color) -> some View {
    HStack(spacing: Tokens.Space.space3) {
      Image(systemName: icon).frame(width: 18)
      Text(title).textStyle(Tokens.Typography.body)
    }
    .foregroundStyle(color)
    .padding(.horizontal, Tokens.Space.space4)
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .contentShape(.rect)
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
    RecordMealSurface(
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
      Button(role: .destructive) {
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
      } label: {
        let token = Tokens.Typography.body
        outline(
          JapaneseCounter.display(accept, pointSize: token.size * token.scale(at: textSize)),
          color: .shu)
      }
      .disabled(!canRemove)
      .accessibilityIdentifier("record.removeMeal.confirm")
      if textSize >= .xxxLarge { cancel }
    }
    .buttonStyle(.plain)
    .allowsHitTesting(!committing)
  }

  private var cancel: some View {
    Button {
      guard travel.acceptsAction, !committing else { return }
      travel.dismiss(reduced: reduced, close: close)
    } label: {
      outline(Text(.mealRemoveNo), color: .ink)
    }
    .accessibilityIdentifier("record.removeMeal.cancel")
  }

  private func outline(_ title: Text, color: Color) -> some View {
    title.textStyle(Tokens.Typography.body)
      .fontWeight(.semibold)
      .multilineTextAlignment(.center)
      .foregroundStyle(color)
      .padding(.vertical, space(Tokens.Space.space3))
      .padding(.horizontal, space(Tokens.Space.space4))
      .frame(maxWidth: .infinity, minHeight: 52)
      .overlay { Capsule().strokeBorder(color == .shu ? color : Color.rule) }
      .contentShape(.capsule)
  }

  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
