import HONOMECamera
import HONOMEDesign
import SwiftUI

/// The photos chosen from カメラロール, in the meals they go into, each with its name beside it. One
/// photo and twenty-four have the same page. The open Duo's two pages are not laid out yet.
struct RecordPickPage: View {
  let state: RecordPickPageState
  let actions: RecordPickPageActions
  var startMeal: UUID?
  var freezesMotion = false
  var shown: () -> Void = {}
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var regions = CameraRegions()
  @State private var windowBottom: CGFloat?
  @State private var position = ScrollPosition()
  @State private var started = false
  /// Where each meal's title stands on the page as it scrolls.
  @State private var titles: [UUID: CGFloat] = [:]

  private nonisolated static let page = "pick.page"
  private var titleHeight: CGFloat { Tokens.Touch.touchLeast }

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let rail = posture == .outer
        let clock = max(safe.safeAreaInsets.top, rail ? RailPlace.pageTop : 0)
        let titleTop = clock + Tokens.FloatingControl.topInset
        let width = size.width - (rail ? RailPlace.width : 0)
        ZStack(alignment: .topLeading) {
          VStack(spacing: 0) {
            meals(titleTop: titleTop, clock: clock, width: width)
            footer
              .padding(.top, Tokens.Space.space1)
              .padding(
                .bottom,
                PageBottomInset.height(
                  full: full.frame(in: .global), safe: safe.frame(in: .global),
                  windowBottom: windowBottom, typing: state.focusedDish != nil))
          }
          .frame(width: width)
          standingTitle(top: titleTop).frame(width: width)
          if let center = RailPlace.center(
            in: size, placement: rail ? .duo : .page(edge: .trailing, safeTop: clock),
            occlusions: regions.occlusions)
          {
            RoundGlassButton(icon: .close, action: actions.close)
              .accessibilityIdentifier("pick.close")
              // The toast lies over it with a close of its own.
              .opacity(state.notice == nil ? 1 : 0)
              .position(center)
          }
          if let notice = state.notice {
            TopToast(notice: notice, close: actions.dismissNotice)
              .frame(maxWidth: Tokens.Layout.controlMaxWidth)
              .padding(.horizontal, Tokens.Layout.screenMargin)
              .padding(.top, clock + Tokens.Space.space2)
              .frame(width: width)
              .transition(TopToast.transition(reduced: reduced))
          }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { CameraRegionReader { regions = $0 }.allowsHitTesting(false) }
      }
      .ignoresSafeArea(.container)
    }
    .background {
      PaperBackground()
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) {
          windowBottom = $0
        }
        .ignoresSafeArea()
    }
    .confirmAlert(
      saveWithoutTitle,
      isPresented: .init(
        get: { state.asksToSaveWithout }, set: { if !$0 { actions.saveWithout(false) } }),
      cancelID: "pick.saveWithout.no", confirmTitle: Text(.previewSave),
      confirmID: "pick.saveWithout.yes", confirm: { actions.saveWithout(true) })
  }

  /// The meals, newest first, each under its title. The first title's place is left to the one that
  /// stands at the top.
  private func meals(titleTop: CGFloat, clock: CGFloat, width: CGFloat) -> some View {
    let margin = Tokens.Layout.screenMargin
    let content = min(Tokens.Layout.controlMaxWidth, width - 2 * margin)
    return ScrollView {
      VStack(spacing: gap(Tokens.Space.space8)) {
        ForEach(state.meals) { meal in
          VStack(spacing: gap(Tokens.Space.space4)) {
            title(meal)
              .opacity(hidesTitle(meal, top: titleTop) ? 0 : 1)
              .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named(Self.page)).minY
              } action: {
                titles[meal.id] = $0
              }
            dishes(meal, width: content)
          }
          .id(meal.id)
        }
        unread
      }
      .scrollTargetLayout()
      .frame(width: content)
      .frame(maxWidth: .infinity)
      .padding(.top, titleTop)
      .padding(.bottom, gap(Tokens.Space.space6))
    }
    .coordinateSpace(.named(Self.page))
    .scrollPosition($position)
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .fadesAtPageEdges(top: clock, bottom: true)
    .onChange(of: titles, initial: true) { _, known in
      guard !started, known.count == state.meals.count else { return }
      started = true
      if let startMeal, let top = known[startMeal] { position.scrollTo(y: top - titleTop) }
      shown()
    }
  }

  /// The photos that have no meal yet, after all of them.
  @ViewBuilder private var unread: some View {
    if state.loading + state.unread > 0 {
      VStack(spacing: gap(Tokens.Space.space2)) {
        if state.loading > 0 {
          PhotoNoteRow(words: RecordWords.count(state.loading, .pickLoading)) {
            Spinner(staticFixture: freezesMotion)
          }
        }
        if state.unread > 0 {
          PhotoNoteRow(
            words: RecordWords.count(state.unread, .pickUnread),
            action: ("pick.readAgain", .cameraRetry, actions.readAgain)
          ) { HonomeIcon(.photoOff, size: .row).foregroundStyle(.inkSecondary) }
        }
      }
      // With no meal above them, they start under the buttons at the top.
      .padding(.top, state.meals.isEmpty ? titleHeight : 0)
    }
  }

  private var saveWithoutTitle: Text {
    Text(
      verbatim: String(localized: .pickSaveWithoutAsk)
        + RecordWords.count(state.unread, .pickSaveWithoutCount))
  }

  private func dishes(_ meal: RecordPickPageState.Meal, width: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: gap(Tokens.Space.space5)) {
      RecordPlaceLine(
        id: "pick.place", place: meal.place, time: meal.time, note: meal.placeNote,
        freezesMotion: freezesMotion,
        change: meal.title.canChangePlace ? { actions.changePlace(meal.id) } : nil)
      ForEach(meal.dishes) { dish in
        RecordPickDishRow(
          dish: dish, width: width, focused: state.focusedDish == dish.id, alone: state.alone,
          editable: !state.saving, freezesMotion: freezesMotion,
          actions: .init(
            menu: .init(
              withOthers: meal.canArrange ? { actions.arrange(meal.id, dish.id) } : nil,
              leaveOut: state.canLeaveOut ? { actions.leaveOut(dish.id) } : nil),
            enlarge: { actions.enlarge(dish.id) },
            changeName: { actions.changeName(dish.id, $0) },
            focusName: { actions.focusName(dish.id, $0) },
            markedNameChanged: { actions.changeMarkedName(dish.id, $0) },
            putBack: { actions.putBack(dish.id) },
            showRecord: { actions.showRecord(dish.id) },
            joinSimilar: { actions.joinSimilar(dish.id) }))
      }
      if meal.canArrange, state.arrangeFrom == .line {
        ArrangeEntry(id: "pick.arrange") { actions.arrange(meal.id, nil) }
          .padding(.top, -gap(Tokens.Space.space2))
      }
    }
  }

  @ViewBuilder private func title(_ meal: RecordPickPageState.Meal) -> some View {
    let opens = meal.canArrange && state.arrangeFrom == .title
    let face = RecordMealControl.fixedTitle(
      Text(verbatim: meal.title.words), ground: .page, opens: opens)
    if opens {
      Button {
        actions.arrange(meal.id, nil)
      } label: {
        face
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("pick.title")
    } else {
      face
    }
  }

  /// The title of the meal being read. The next one pushes it up and takes its place. It is gone
  /// well before then, as the end of the page can rest between the two, and under a toast.
  @ViewBuilder private func standingTitle(top: CGFloat) -> some View {
    if let index = standing(top: top) {
      let next = index + 1 < state.meals.count ? titles[state.meals[index + 1].id] : nil
      let push = min(0, (next ?? .infinity) - top - titleHeight - Tokens.Space.space2)
      title(state.meals[index])
        .opacity(state.notice == nil ? max(0, 1 + 2 * push / titleHeight) : 0)
        .padding(.top, top)
        .offset(y: push)
    }
  }

  private func standing(top: CGFloat) -> Int? {
    state.meals.indices.last { reached(state.meals[$0], top: top) } ?? state.meals.indices.first
  }

  private func reached(_ meal: RecordPickPageState.Meal, top: CGFloat) -> Bool {
    (titles[meal.id] ?? .infinity) <= top + Tokens.Line.hairline
  }

  /// The title standing at the top is drawn there, and those before it have gone under it.
  private func hidesTitle(_ meal: RecordPickPageState.Meal, top: CGFloat) -> Bool {
    meal.id == state.meals.first?.id || reached(meal, top: top)
  }

  private var footer: some View {
    HStack(spacing: gap(Tokens.Layout.buttonStackGap)) {
      WideButton(
        title: Text(.pickAgain), kind: .quiet, tight: true, singleLine: true,
        action: actions.pickAgain
      )
      .disabled(state.saving)
      .accessibilityIdentifier("pick.again")
      WideButton(
        title: Text(.previewSave), tight: true, waiting: state.saving, singleLine: true,
        action: actions.save
      )
      .disabled(!state.canSave)
      .accessibilityIdentifier("pick.save")
    }
    .frame(maxWidth: Tokens.Layout.controlMaxWidth)
    .padding(.horizontal, Tokens.Layout.screenMargin)
  }

  /// Scales the spacing with the selected text size.
  private func gap(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
