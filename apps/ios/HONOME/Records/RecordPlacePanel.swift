import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Edits a single capture's place within the photo width, preserving text during display changes.
struct RecordPlacePanel: View {
  let flow: RecordFlow
  let layout: CameraLayout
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
    RecordPlaceSurface(
      layout: layout, expanded: typing, keyboardTop: keyboardTop, canPull: atTop,
      close: { flow.showingPlace = false }, travel: travel
    ) {
      ScrollView {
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
                tile(Text(.placeHome), icon: "house", place: .home) { choose(.home) }
                  .accessibilityIdentifier(
                    "record.place.home")
                if case .region(let region)? = flow.areaOption {
                  tile(Text(verbatim: region.label), icon: "mappin.circle", place: .region(region))
                  {
                    choose(.region(region))
                  }
                } else if flow.areaIsLocating {
                  tile(Text(.placeAreaLocating), icon: "mappin.circle", place: nil) {}.disabled(
                    true)
                } else {
                  tile(Text(.placeNone), icon: "mappin.circle", place: .noPlace) {
                    choose(.noPlace)
                  }
                }
              }
            }
          }
          if let offers { shopList(offers) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentOffset.y + $0.contentInsets.top <= 1
      } action: {
        _, value in
        atTop = value
      }
      .scrollDismissesKeyboard(.interactively)
      .buttonStyle(.plain)
      .frame(maxWidth: 480)
      .padding(.horizontal, Tokens.Layout.screenMargin)
    }
    .task { catalog = try? await flow.shopCatalog() }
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
              Text(verbatim: shop.name), icon: "storefront",
              selected: flow.projection?.preview?.place == .shop(id)
            ) { choose(.shop(id)) }
          }
        }
        if let new = offers.newName {
          row(Text(verbatim: new), icon: "plus", detail: .placeAddNote, action: complete)
            .accessibilityIdentifier("record.shop.add")
        }
      }
      .padding(.top, gap(query.isEmpty ? Tokens.Space.space6 : Tokens.Space.space2))
    }
  }

  /// Explains the loaded measurement and how the existing meal will be affected.
  @ViewBuilder
  private var explanation: some View {
    if flow.locationIsDenied {
      Text(flow.draft == nil ? .placeNotAllowed : .placeNoPosition)
        .textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
      Button(.placeOpenSettings) {
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
      }
      .textStyle(Tokens.Typography.subhead).fontWeight(.medium).foregroundStyle(.gold)
      .frame(minHeight: 44)
      .padding(.top, -gap(Tokens.Space.space4))
      .padding(.bottom, -gap(Tokens.Space.space2))
    } else if case .unavailable? = flow.locationState {
      Text(flow.draft == nil ? .placeNotFound : .placeNoPosition)
        .textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
    } else if case .located(_, nil)? = flow.locationState {
      Text(.placeUnnamed).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
    }
    if flow.intent.mode != .new, let join = flow.projection?.joinOption,
      let place = flow.projection?.meal?.place
    {
      let title = String(localized: join.earlier ? .mealEarlier : .mealNow)
      let lockedName: String? =
        switch place {
        case .decided(let decision, _) where decision.kind == .shop || decision.kind == .home:
          RecordWords.place(place).name
        default: nil
        }
      RecordPlaceEffect(meal: title, count: join.count, locked: lockedName)
    }
  }

  /// Completes with the exact match or newly allocated ID returned by the data layer.
  private func complete() {
    guard let place = offers?.complete(newID: RecordClock.id()) else { return }
    choose(place)
  }

  /// Commits the selection once the sheet has released its visible layout.
  private func choose(_ place: RecordPlace) {
    guard travel.acceptsAction else { return }
    travel.dismiss(reduced: reduced) { flow.selectPlace(place) }
  }

  /// Draws a place tile with the selection projected for this photo.
  private func tile(
    _ label: Text, icon: String, place: RecordPlace?, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      let shown = flow.projection?.preview?.place ?? .noPlace
      RecordPlaceTileLabel(name: label, icon: icon, selected: place == shown, waiting: place == nil)
    }
  }

  /// Draws a recorded shop or the confirmed new-name row.
  private func row(
    _ label: Text, icon: String, selected: Bool = false, detail: LocalizedStringResource? = nil,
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
      Image(systemName: "magnifyingglass").font(.system(size: 14))
        .frame(width: 18, height: 18).foregroundStyle(.inkSecondary)
      let field = TextField(
        "", text: $query, prompt: Text(.placeField).foregroundStyle(.inkSecondary))
      configure(field)
        .inputTextStyle(Tokens.Typography.body, at: textSize, showsPlaceholder: query.isEmpty)
        .submitLabel(.done)
        .onSubmit(perform)
        .accessibilityIdentifier("record.shop.search")
      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(.cameraCloseGlyph)
            .renderingMode(.template).resizable().frame(width: 16, height: 16)
            .foregroundStyle(.inkSecondary).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.leading, Tokens.Space.scaled(Tokens.Space.space4, at: textSize))
    .padding(.trailing, query.isEmpty ? Tokens.Space.space4 : 0)
    .frame(minHeight: 50)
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
    let cap = CGFloat(1.35)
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
      + JapaneseCounter.join(count, counter: String(localized: .placeWholeAfter))
  }
}

/// The photo-width sheet, shared by the recording editor and its fixed routes.
struct RecordPlaceSurface<Content: View>: View {
  let layout: CameraLayout
  var expanded = false
  var keyboardTop: CGFloat?
  var canPull = true
  var close: () -> Void = {}
  @State var travel = SheetTravel()
  @ViewBuilder let content: () -> Content
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    GeometryReader { screen in
      let cap = min(screen.size.height, keyboardTop ?? screen.size.height)
      let legacyStatusBar: CGFloat =
        layout.posture == .phone && layout.hidesStatusBar ? 20 : 0
      let top = max(legacyStatusBar, layout.closeCenter.y - 26) + 10
      let height = max(0, min(cap - top, screen.size.height * (expanded ? 1 : 0.66)))
      Color.clear.contentShape(.rect)
        .onTapGesture { travel.dismiss(reduced: reduced, close: close) }
      VStack(spacing: 0) {
        Capsule().fill(.inkPlaceholder.opacity(0.6)).frame(width: 36, height: 5)
          .padding(.top, Tokens.Space.scaled(Tokens.Space.space2, at: textSize))
          .frame(maxWidth: .infinity, alignment: .center)
          .frame(height: 28, alignment: .top)
          .contentShape(.rect)

        content()
        Spacer(minLength: 0)
      }
      .frame(width: layout.frame.width, height: height, alignment: .top)
      .clipped()
      .background(.paper, in: .rect(topLeadingRadius: 34, topTrailingRadius: 34))
      .position(x: layout.frame.midX, y: cap - height / 2)
      .modifier(
        SheetTravelEffect(
          travel: travel, distance: screen.size.height,
          canPull: canPull, close: close))
    }
  }
}
