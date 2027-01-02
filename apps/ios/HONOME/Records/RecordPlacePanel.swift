import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Chooses a place using values already loaded by the opening flow.
struct RecordPlacePanel: View {
  enum Selection: Equatable {
    case place(RecordPlace)
    case newShop(String)
  }

  struct State {
    struct Effect {
      let meal: String
      let count: Int
      let locked: String?

      init(meal: String, count: Int, locked: String?) {
        self.meal = meal
        self.count = count
        self.locked = locked
      }

      init(join: RecordJoinOption, place: RecordMealPlace) {
        let locked: String? =
          switch place {
          case .decided(let decision, _) where decision.kind == .shop || decision.kind == .home:
            RecordWords.place(place).name
          default: nil
          }
        self.init(
          meal: String(localized: join.earlier ? .mealEarlier : .mealNow),
          count: join.count, locked: locked)
      }
    }

    struct Offers {
      struct Shop: Identifiable {
        let id: UUID
        let name: String
      }

      let shops: [Shop]
      let exactMatch: UUID?
      let newName: String?

      var selection: Selection? {
        if let exactMatch { return .place(.shop(exactMatch)) }
        return newName.map(Selection.newShop)
      }

      /// Projects the account's shared search results without allocating a new shop ID.
      init(_ offers: RecordShopOffers) {
        self.init(
          shops: offers.shops.compactMap { shop in
            UUID(uuidString: shop.shopId).map { Shop(id: $0, name: shop.name) }
          }, exactMatch: offers.exactMatch, newName: offers.newName)
      }

      init(shops: [Shop], exactMatch: UUID? = nil, newName: String? = nil) {
        self.shops = shops
        self.exactMatch = exactMatch
        self.newName = newName
      }
    }

    var current: Selection = .place(.noPlace)
    var area: RecordPlace? = nil
    var locating = false
    var note: LocalizedStringResource? = nil
    var showsSettings = false
    var effect: Effect? = nil
    var initialQuery = ""
    var startsTyping = false
    var offers: (String) -> Offers? = { _ in nil }
  }

  let state: State
  var photoLayout: CameraLayout?
  var freezesCaret = false
  let close: () -> Void
  let select: (Selection) -> Void
  let openSettings: () -> Void
  var focusChanged: (Bool) -> Void = { _ in }
  @State private var query = ""
  @State private var keyboardTop: CGFloat?
  @State private var travel = SheetTravel()
  @FocusState private var typing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var atTop = true

  var body: some View {
    Group {
      if let photoLayout {
        PaperSheet(
          photo: .init(
            layout: photoLayout, expanded: typing, keyboardTop: keyboardTop, canPull: atTop),
          dimsBackdrop: false, close: close, travel: travel
        ) { _, _, _ in
          ScrollView {
            contents
          }
          .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top <= 1
          } action: {
            _, value in
            atTop = value
          }
          .scrollDismissesKeyboard(.interactively)
          .frame(maxWidth: Tokens.Layout.controlMaxWidth)
          .padding(.horizontal, Tokens.Layout.screenMargin)
        }
      } else {
        PaperSheet(fraction: 1, controlID: "write.place", close: close, travel: travel) { _, _, _ in
          contents
        }
      }
    }
    .task {
      query = state.initialQuery
      typing = state.startsTyping
    }
    .onChange(of: typing) { _, focused in focusChanged(focused) }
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

  private var contents: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: gap(Tokens.Space.space4)) {
        if query.isEmpty { explanation }
        RecordShopField(query: $query, perform: complete) { field in
          field.focused($typing)
            .tint(freezesCaret ? .clear : nil)  // check-literals: allow fixture caret
        }
        if query.isEmpty {
          let columns: AnyLayout =
            textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Tokens.Space.space2))
            : AnyLayout(HStackLayout(spacing: gap(Tokens.Space.space3)))
          columns {
            tile(Text(.placeHome), icon: .home, place: .home)
              .accessibilityIdentifier("record.place.home")
            if case .region(let region)? = state.area {
              tile(Text(verbatim: region.label), icon: .pin, place: .region(region))
            } else if state.locating {
              tile(Text(.placeAreaLocating), icon: .pin, place: nil).disabled(true)
            } else {
              tile(Text(.placeNone), icon: .pin, place: .noPlace)
            }
          }
        }
      }
      if let offers = state.offers(query) { shopList(offers) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .buttonStyle(PressStyle.words)
  }

  private func gap(_ space: CGFloat) -> CGFloat {
    Tokens.Space.scaled(space, at: textSize)
  }

  @ViewBuilder private func shopList(_ offers: State.Offers) -> some View {
    if !offers.shops.isEmpty || offers.newName != nil {
      VStack(alignment: .leading, spacing: 0) {
        if !offers.shops.isEmpty {
          Text(query.isEmpty ? .placeRecorded : .placeResults)
            .textStyle(Tokens.Typography.footnote)
            .foregroundStyle(.inkSecondary)
        }
        ForEach(offers.shops) { shop in
          let selection = Selection.place(.shop(shop.id))
          Button {
            choose(selection)
          } label: {
            RecordShopRow(
              name: Text(verbatim: shop.name), icon: .shop,
              selected: state.current == selection)
          }
        }
        if let new = offers.newName {
          Button(action: complete) {
            RecordShopRow(name: Text(verbatim: new), icon: .plus, detail: .placeAddNote)
          }
          .accessibilityIdentifier("record.shop.add")
        }
      }
      .padding(.top, gap(query.isEmpty ? Tokens.Space.space6 : Tokens.Space.space2))
    }
  }

  @ViewBuilder private var explanation: some View {
    if let note = state.note {
      Text(note)
        .textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
    }
    if state.showsSettings {
      InkTextButton(title: Text(.placeOpenSettings), action: openSettings)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, -gap(Tokens.Space.space4))
        .padding(.bottom, -gap(Tokens.Space.space2))
    }
    if let effect = state.effect {
      RecordPlaceEffect(meal: effect.meal, count: effect.count, locked: effect.locked)
    }
  }

  private func complete() {
    if let selection = state.offers(query)?.selection { choose(selection) }
  }

  private func choose(_ selection: Selection) {
    guard travel.acceptsAction else { return }
    travel.dismiss(reduced: reduced || freezesCaret) { select(selection) }
  }

  private func tile(_ label: Text, icon: HonomeIconName, place: RecordPlace?) -> some View {
    Button {
      if let place { choose(.place(place)) }
    } label: {
      RecordPlaceTileLabel(
        name: label, icon: icon, selected: place.map(Selection.place) == state.current,
        waiting: place == nil)
    }
  }
}

/// Adapts the camera's captured place and loaded catalog to the shared picker.
struct RecordCameraPlacePanel: View {
  let flow: RecordFlow
  let layout: CameraLayout
  @State private var catalog: RecordShopCatalog?

  var body: some View {
    RecordPlacePanel(
      state: .init(
        current: .place(flow.projection?.preview?.place ?? .noPlace),
        area: flow.areaOption, locating: flow.areaIsLocating, note: note,
        showsSettings: flow.locationIsDenied, effect: effect,
        offers: { query in catalog.map { .init($0.offers(query: query)) } }),
      photoLayout: layout, close: { flow.showingPlace = false }, select: select,
      openSettings: CLLocationPermission.openSettings
    )
    .task(id: flow.areaIsLocating) {
      let updated = try? await flow.shopCatalog()
      guard !Task.isCancelled else { return }
      catalog = updated
    }
  }

  private var note: LocalizedStringResource? {
    if flow.locationIsDenied { return flow.draft == nil ? .placeNotAllowed : .placeNoPosition }
    if case .unavailable? = flow.locationState {
      return flow.draft == nil ? .placeNotFound : .placeNoPosition
    }
    if case .located(_, nil)? = flow.locationState { return .placeUnnamed }
    return nil
  }

  private var effect: RecordPlacePanel.State.Effect? {
    guard flow.intent.mode != .new, let join = flow.projection?.joinOption,
      let place = flow.projection?.meal?.place
    else { return nil }
    return .init(join: join, place: place)
  }

  private func select(_ selection: RecordPlacePanel.Selection) {
    switch selection {
    case .place(let place): flow.selectPlace(place)
    case .newShop(let name): flow.selectPlace(.newShop(id: RecordClock.id(), name: name))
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
