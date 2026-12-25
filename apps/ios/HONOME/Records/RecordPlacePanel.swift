import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Edits a single capture's place within the photo width, preserving text during display changes.
struct RecordPlacePanel: View {
  let flow: RecordFlow
  let layout: CameraLayout
  @State private var query = ""
  @State private var offers: RecordShopOffers?
  @State private var keyboardTop: CGFloat?
  @FocusState private var typing: Bool

  var body: some View {
    RecordPlaceSurface(
      layout: layout, expanded: typing, keyboardTop: keyboardTop,
      close: { flow.showingPlace = false }
    ) {
      VStack(alignment: .leading, spacing: 12) {
        if query.isEmpty { explanation }
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").foregroundStyle(.inkSecondary)
          TextField(.placeField, text: $query)
            .focused($typing)
            .textStyle(Tokens.Typography.body, placeCap: 1.35)
            .submitLabel(.done)
            .onSubmit(complete)
            .accessibilityIdentifier("record.shop.search")
          if !query.isEmpty {
            Button {
              query = ""
            } label: {
              Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(.placeClear))
          }
        }
        .padding(.horizontal, 16).frame(minHeight: 50)
        .background(.surface, in: .rect(cornerRadius: Tokens.Radius.radiusField))
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if query.isEmpty {
              HStack(spacing: 12) {
                tile(.placeHome, icon: "house") { flow.selectPlace(.home) }.accessibilityIdentifier(
                  "record.place.home")
                if case .region(let region)? = flow.areaOption {
                  tile(Text(verbatim: region.label), icon: "location") {
                    flow.selectPlace(.region(region))
                  }
                } else if flow.projection?.previewLocating == true {
                  tile(.placeAreaLocating, icon: "location") {}.disabled(true)
                } else {
                  tile(.placeNone, icon: "location.slash") { flow.selectPlace(.none) }
                }
              }
            }
            if let offers, !offers.shops.isEmpty || offers.newName != nil {
              Text(query.isEmpty ? .placeRecorded : .placeResults).textStyle(
                Tokens.Typography.footnote)
              ForEach(offers.shops, id: \.shopId) { shop in
                if let id = UUID(uuidString: shop.shopId) {
                  row(Text(verbatim: shop.name), icon: "clock") { flow.selectPlace(.shop(id)) }
                }
              }
              if let new = offers.newName {
                row(
                  Text("\(Text(verbatim: new)) \(Text(.placeAddNote))"), icon: "plus",
                  action: complete
                )
                .accessibilityIdentifier("record.shop.add")
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
      }
      .buttonStyle(.plain)
      .frame(maxWidth: 480)
      .padding(.horizontal, Tokens.Layout.screenMargin)
    }
    .task(id: query) {
      let current = query
      offers = nil
      guard let result = try? await flow.shopOffers(current), !Task.isCancelled else { return }
      offers = result
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
    ) { event in
      keyboardTop = (event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification))
    { _ in
      keyboardTop = nil
    }
  }

  /// Explains the loaded measurement and how the existing meal will be affected.
  @ViewBuilder
  private var explanation: some View {
    if flow.locationIsDenied {
      Text(flow.draft == nil ? .placeNotAllowed : .placeNoPosition)
      Button(.placeOpenSettings) {
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
      }
    } else if case .unavailable? = flow.locationState {
      Text(flow.draft == nil ? .placeNotFound : .placeNoPosition)
    } else if case .located(_, nil)? = flow.locationState {
      Text(.placeUnnamed)
    }
    if flow.intent.mode != .new, let join = flow.projection?.joinOption,
      let place = flow.projection?.meal?.place
    {
      let title = String(localized: join.earlier ? .mealEarlier : .mealNow)
      let lockedName: String? =
        switch place {
        case .decided(let decision, _) where decision.kind == .shop || decision.kind == .home:
          RecordWords.place(place)
        default: nil
        }
      Text(verbatim: RecordPlaceWords.effect(meal: title, count: join.count, locked: lockedName))
        .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
        .foregroundStyle(.inkSecondary)
    }
  }

  /// Completes with the exact match or newly allocated ID returned by the data layer.
  private func complete() {
    guard let place = offers?.complete(newID: RecordClock.id()) else { return }
    flow.selectPlace(place)
  }

  /// Draws a mutually exclusive place choice.
  private func tile(_ label: LocalizedStringResource, icon: String, action: @escaping () -> Void)
    -> some View
  {
    tile(Text(label), icon: icon, action: action)
  }

  /// Draws a projected label with the same shape as the other choices.
  private func tile(_ label: Text, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Image(systemName: icon).foregroundStyle(.gold)
        label.textStyle(Tokens.Typography.subhead, placeCap: 1.35)
      }
      .frame(maxWidth: .infinity).frame(minHeight: 84)
      .overlay(
        RoundedRectangle(cornerRadius: Tokens.Radius.radiusField).strokeBorder(
          .rule, lineWidth: 0.5))
    }
  }

  /// Draws one previously recorded shop or the confirmed new-name row.
  private func row(_ label: Text, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(systemName: icon).foregroundStyle(.inkSecondary)
        label.textStyle(Tokens.Typography.body, placeCap: 1.35)
        Spacer()
      }.frame(minHeight: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(.rule).frame(height: 0.5) }
    }
  }
}

enum RecordPlaceWords {
  /// Describes the effect of a place selection using the meal already drawn on screen.
  static func effect(meal: String, count: Int, locked: String?) -> String {
    if let locked {
      return meal + String(localized: .placeLadderBefore) + locked
        + String(localized: .placeLadderAfter)
    }
    return String(localized: .placeWholeBefore) + meal
      + String(localized: .placeWholeOf) + String(count) + String(localized: .placeWholeAfter)
  }
}

/// The photo-width sheet, shared by the recording editor and its fixed routes.
struct RecordPlaceSurface<Content: View>: View {
  let layout: CameraLayout
  var expanded = false
  var keyboardTop: CGFloat?
  var close: () -> Void = {}
  @ViewBuilder let content: () -> Content

  var body: some View {
    GeometryReader { screen in
      let cap = min(screen.size.height, keyboardTop ?? screen.size.height)
      let top = layout.closeCenter.y + 32
      let height = max(0, min(cap - top, screen.size.height * (expanded ? 1 : 0.66)))
      Color.clear.contentShape(.rect)
        .onTapGesture(perform: close)
        .accessibilityHidden(true)
      VStack(spacing: 0) {
        Capsule().fill(.inkPlaceholder.opacity(0.6)).frame(width: 36, height: 5)
          .padding(.top, 8)
          .frame(maxWidth: .infinity, alignment: .center)
          .frame(height: 28, alignment: .top)
          .contentShape(.rect)
          .gesture(
            DragGesture().onEnded { pull in
              if pull.translation.height > 90 { close() }
            }
          )
          .accessibilityHidden(true)
        content()
        Spacer(minLength: 0)
      }
      .frame(width: layout.frame.width, height: height, alignment: .top)
      .clipped()
      .background(.paper, in: .rect(topLeadingRadius: 34, topTrailingRadius: 34))
      .position(x: layout.frame.midX, y: cap - height / 2)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Text(.placeChange))
      .accessibilityAddTraits(.isModal)
      .accessibilityAction(.escape, close)
    }
  }
}
