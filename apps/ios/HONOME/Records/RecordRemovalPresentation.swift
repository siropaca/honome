import HONOMEDesign
import SwiftUI

struct RecordItemRemovalConfirmation {
  let inRoll: Bool
  let removesMealMemo: Bool

  var note: LocalizedStringResource {
    if removesMealMemo { return inRoll ? .mealRemoveMemoNoteInRoll : .mealRemoveMemoNote }
    return inRoll ? .mealRemoveNoteInRoll : .mealRemoveNote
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
      Text(title).textStyle(Tokens.Typography.subhead).fontWeight(.semibold)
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
    let photo: RecordMealPrint
    let inRoll: Bool
    var id: UUID { photo.id }
  }

  let prints: [Print]
  let close: () -> Void
  let remove: () -> Void
  @State private var travel = SheetTravel()
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var inRoll: Int { prints.filter(\.inRoll).count }
  private var mixed: Bool { inRoll > 0 && inRoll < prints.count }
  private var note: LocalizedStringResource {
    if inRoll == 0 { return .mealRemoveMealNoteNotInRoll }
    return mixed ? .mealRemoveMealNoteSomeInRoll : .mealRemoveMealNote
  }
  private var accept: String {
    if prints.count == 1 { return String(localized: .mealRemoveYes) }
    return prints.count.formatted() + String(localized: .mealRemoveMealYes)
  }

  var body: some View {
    RecordMealSurface(
      controlID: "record.removeMeal", close: close, footer: AnyView(buttons), travel: travel,
      dimsBook: true
    ) { width, posture in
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
                if mixed, !entry.inRoll {
                  Text(.mealRemoveMealPhotoGoes)
                    .textStyle(Tokens.Typography.caption)
                    .multilineTextAlignment(.center)
                }
              }
              .frame(width: edge)
            }
          }
          .padding(.trailing, Tokens.Layout.screenMargin)
        }
        .scrollIndicators(.hidden)
        .padding(.trailing, -Tokens.Layout.screenMargin)
        .accessibilityIdentifier("record.removeMeal.photos")
        VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
          Text(note)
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
        guard travel.acceptsAction else { return }
        travel.dismiss(reduced: reduced, close: remove)
      } label: {
        outline(Text(verbatim: accept), color: .shu)
      }
      .accessibilityIdentifier("record.removeMeal.confirm")
      if textSize >= .xxxLarge { cancel }
    }
    .buttonStyle(.plain)
  }

  private var cancel: some View {
    Button {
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
