import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Edits a record’s place on the photo or paper surface.
struct RecordPlacePanel: View {
  enum Selection {
    case place(RecordPlace)
    case newShop(String)
  }

  struct State {
    var selected: RecordPlace?
    var area: RecordPlace?
    var locating = false
    var note: LocalizedStringResource?
    var settings = false
    var effect: Effect?
    var focusShop = false
    var focusChanged: (Bool) -> Void = { _ in }
    let catalog: () async throws -> RecordShopCatalog

    struct Effect {
      let meal: String
      let count: Int
      let locked: String?

      init(join: RecordJoinOption, place: RecordMealPlace) {
        meal = String(localized: join.earlier ? .mealEarlier : .mealNow)
        count = join.count
        switch place {
        case .decided(let decision, _) where decision.kind == .shop || decision.kind == .home:
          locked = RecordWords.place(place).name
        default: locked = nil
        }
      }
    }
  }

  let state: State
  var layout: CameraLayout?
  var freezesCaret = false
  let close: () -> Void
  let select: (Selection) -> Void
  let openSettings: () -> Void
  @State private var query = ""
  @State private var catalog: RecordShopCatalog?
  private var offers: RecordShopOffers? { catalog?.offers(query: query) }
  @State private var keyboardTop: CGFloat?
  @State private var travel = SheetTravel()
  @FocusState private var typing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize

  @State private var atTop = true

  var body: some View {
    Group {
      if let layout {
        PaperSheet(
          photo: .init(layout: layout, expanded: typing, keyboardTop: keyboardTop, canPull: atTop),
          dimsBackdrop: false, close: close, travel: travel
        ) { _, _, _ in
          ScrollView { choices }
            .onScrollGeometryChange(for: Bool.self) {
              $0.contentOffset.y + $0.contentInsets.top <= 1
            } action: { _, value in
              atTop = value
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: Tokens.Layout.controlMaxWidth)
            .padding(.horizontal, Tokens.Layout.screenMargin)
        }
      } else {
        PaperSheet(controlID: "record.place", close: close, travel: travel) { _, _, _ in
          choices
        }
      }
    }
    .onAppear { if state.focusShop { typing = true } }
    .onChange(of: typing) { _, focused in state.focusChanged(focused) }
    .task(id: state.locating) { catalog = try? await state.catalog() }
    .onReceive(
      NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
        .receive(on: RunLoop.main)
    ) { event in
      keyboardTop = (event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification).receive(
        on: RunLoop.main)
    ) { _ in
      keyboardTop = nil
    }
  }

  private var choices: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: gap(Tokens.Space.space4)) {
        if query.isEmpty { explanation }
        RecordShopField(query: $query, perform: complete) { field in field.focused($typing) }
        if query.isEmpty {
          let columns: AnyLayout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Tokens.Space.space2))
            : AnyLayout(HStackLayout(spacing: gap(Tokens.Space.space3)))
          columns {
            tile(Text(.placeHome), icon: .home, place: .home) { choose(.place(.home)) }
              .accessibilityIdentifier("record.place.home")
            if case .region(let region)? = state.area {
              tile(Text(verbatim: region.label), icon: .pin, place: .region(region)) {
                choose(.place(.region(region)))
              }
            } else if state.locating {
              tile(Text(.placeAreaLocating), icon: .pin, place: nil) {}.disabled(true)
            } else {
              tile(Text(.placeNone), icon: .pin, place: .noPlace) { choose(.place(.noPlace)) }
            }
          }
        }
      }
      if let offers { shopList(offers) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .buttonStyle(PressStyle.words)
  }

  /// Scales the same spacing steps used by the place sheet in the mock.
  private func gap(_ space: CGFloat) -> CGFloat {
    Tokens.Space.scaled(space, at: textSize)
  }

  /// Keeps list rows and their dividing lines together below the recorded-shop heading.
  @ViewBuilder
  private func shopList(_ offers: RecordShopOffers) -> some View {
    if !offers.shops.isEmpty || offers.newName != nil {
      VStack(alignment: .leading, spacing: 0) {
        if !offers.shops.isEmpty {
          Text(query.isEmpty ? .placeRecorded : .placeResults)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
        }
        ForEach(offers.shops, id: \.shopId) { shop in
          if let id = UUID(uuidString: shop.shopId) {
            row(
              Text(verbatim: shop.name), icon: .shop,
              selected: state.selected == .shop(id)
            ) { choose(.place(.shop(id))) }
          }
        }
        if let new = offers.newName {
          row(Text(verbatim: new), icon: .plus, detail: .placeAddNote, action: complete)
            .accessibilityIdentifier("record.shop.add")
        }
      }
      .padding(.top, gap(query.isEmpty ? Tokens.Space.space6 : Tokens.Space.space2))
    }
  }

  /// Explains the loaded measurement and how the existing meal will be affected.
  @ViewBuilder
  private var explanation: some View {
    if let note = state.note {
      Text(note).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
    }
    if state.settings {
      InkTextButton(title: Text(.placeOpenSettings), action: openSettings)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, -gap(Tokens.Space.space4))
        .padding(.bottom, -gap(Tokens.Space.space2))
    }
    if let effect = state.effect {
      RecordPlaceEffect(meal: effect.meal, count: effect.count, locked: effect.locked)
    }
  }

  /// Leaves allocation of a new shop to the caller’s save path.
  private func complete() {
    if let id = offers?.exactMatch {
      choose(.place(.shop(id)))
    } else if let name = offers?.newName {
      choose(.newShop(name))
    }
  }

  private func choose(_ selection: Selection) {
    guard travel.acceptsAction else { return }
    travel.dismiss(reduced: reduced || freezesCaret) { select(selection) }
  }

  /// Draws a place tile with the selection projected for this photo.
  private func tile(
    _ label: Text, icon: HonomeIconName, place: RecordPlace?, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      let shown = state.selected ?? .noPlace
      RecordPlaceTileLabel(name: label, icon: icon, selected: place == shown, waiting: place == nil)
    }
  }

  /// Draws a recorded shop or the confirmed new-name row.
  private func row(
    _ label: Text, icon: HonomeIconName, selected: Bool = false,
    detail: LocalizedStringResource? = nil,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      RecordShopRow(name: label, icon: icon, selected: selected, detail: detail)
    }
  }

}

/// Shares the shop input, look-up icon and clear action between live and fixed routes.
struct RecordShopField<Field: View>: View {
  @Binding var query: String
  var perform: () -> Void = {}
  @ViewBuilder let configure: (TextField<Text>) -> Field
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    HStack(spacing: Tokens.Space.scaled(Tokens.Space.space2, at: textSize)) {
      HonomeIcon(.search, size: .row)
        .frame(width: Tokens.Symbol.row, height: Tokens.Symbol.row)
        .foregroundStyle(.inkSecondary)
      let field = TextField(
        "", text: $query, prompt: Text(.placeField).foregroundStyle(.inkPlaceholder))
      configure(field)
        .inputTextStyle(Tokens.Typography.body, at: textSize, showsPlaceholder: query.isEmpty)
        .submitLabel(.done)
        .onSubmit(perform)
        .accessibilityIdentifier("record.shop.search")
      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          HonomeIcon(.close, size: .notice)
            .foregroundStyle(.inkSecondary)
            .frame(width: Tokens.Touch.touchLeast, height: Tokens.Touch.touchLeast)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.leading, Tokens.Space.scaled(Tokens.Space.space4, at: textSize))
    .padding(.trailing, query.isEmpty ? Tokens.Space.space4 : 0)
    .frame(minHeight: Tokens.Touch.searchFieldHeight)
    .background(.surface, in: .rect(cornerRadius: Tokens.Radius.radiusField))
  }
}

/// Describes the selection using the meal already drawn on screen.
struct RecordPlaceEffect: View {
  let meal: String
  let count: Int
  let locked: String?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let token = Tokens.Typography.footnote
    let cap = Tokens.Typography.compactControlTextCap
    JapaneseCounter.display(words, pointSize: token.size * token.scale(at: textSize, placeCap: cap))
      .textStyle(token, placeCap: cap)
      .foregroundStyle(.inkSecondary)
  }

  private var words: String {
    if let locked {
      return meal + String(localized: .placeLadderBefore) + locked
        + String(localized: .placeLadderAfter)
    }
    return String(localized: .placeWholeBefore) + meal + String(localized: .placeWholeOf)
      + RecordWords.count(count, .placeWholeAfter)
  }
}
