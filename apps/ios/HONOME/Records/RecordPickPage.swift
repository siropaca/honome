import HONOMECamera
import HONOMEDesign
import SwiftUI

/// The photos chosen from カメラロール, in the meals they go into, each with its name beside it. One
/// photo and twenty-four have the same page. The open Duo lists the dishes on the left page and
/// names one on the right.
struct RecordPickPage: View {
  let state: RecordPickPageState
  let actions: RecordPickPageActions
  var startMeal: UUID?
  var freezesMotion = false
  var shown: () -> Void = {}
  @Environment(\.accountWindow) private var accountWindow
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
  /// The dish last opened on the right page.
  @State private var opened: UUID?
  /// The height the meals are seen in, how far they are scrolled, and where the photos that have
  /// not been read and the name being written stand in it.
  @State private var viewport: CGFloat = 0
  @State private var offset: CGFloat = 0
  @State private var unreadTop: CGFloat?
  @State private var writingFoot: CGFloat?
  /// What was last asked about the dishes, whose words stay while the alert fades.
  @State private var asked: ArrangeConfirmation?

  private nonisolated static let page = "pick.page"
  private var titleHeight: CGFloat { Tokens.Touch.touchLeast }

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let rail = book || posture == .outer
        let spread = RecordEditorSpread(size: size, regions: regions, book: book, rail: rail)
        let clock = max(safe.safeAreaInsets.top, rail ? RailPlace.pageTop : 0)
        let titleTop = clock + Tokens.FloatingControl.topInset
        let width = spread.leftWidth
        let paperWidth = spread.rightEdge - spread.rightStart
        let margin = book ? Tokens.Space.space6 : Tokens.Layout.screenMargin
        let bottom = PageBottomInset.height(
          full: full.frame(in: .global), safe: safe.frame(in: .global),
          windowBottom: windowBottom, typing: state.focusedDish != nil)
        ZStack(alignment: .topLeading) {
          HStack(alignment: .top, spacing: spread.rightStart - (book ? width : 0)) {
            if book {
              meals(titleTop: titleTop, clock: clock, width: width, margin: margin, below: bottom)
                .frame(width: width)
            }
            VStack(spacing: 0) {
              if book {
                openedDish(width: min(Tokens.Layout.controlMaxWidth, paperWidth - 2 * margin))
                  .padding(.top, clock)
              } else {
                meals(titleTop: titleTop, clock: clock, width: width, margin: margin)
              }
              VStack(spacing: Tokens.Layout.pressGap) {
                // The keyboard leaves no room to spare for it.
                if !showsUnread, state.focusedDish == nil { unreadSummary(titleTop: titleTop) }
                footer
              }
              .frame(maxWidth: Tokens.Layout.controlMaxWidth)
              .padding(.horizontal, margin)
              .padding(.top, Tokens.Space.space1)
              .padding(.bottom, bottom)
            }
            .frame(width: paperWidth)
          }
          standingTitle(top: titleTop, underToast: state.notice != nil && !book)
            .frame(width: width)
          if let center = RailPlace.center(
            in: size, placement: rail ? .duo : .page(edge: .trailing, safeTop: clock),
            occlusions: regions.occlusions)
          {
            RoundGlassButton(icon: .close, action: actions.close)
              .accessibilityIdentifier("pick.close")
              // The toast lies over it with a close of its own, except beside the rail.
              .opacity(state.notice == nil || rail ? 1 : 0)
              .position(center)
          }
          if let notice = state.notice {
            TopToast(notice: notice, close: actions.dismissNotice)
              .frame(maxWidth: Tokens.Layout.controlMaxWidth)
              .padding(.horizontal, Tokens.Layout.screenMargin)
              .padding(.top, clock + Tokens.Space.space2)
              .frame(width: paperWidth)
              .padding(.leading, spread.rightStart)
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
      cancelID: "pick.saveWithout.no", confirmTitle: Text(.pickSaveWithoutYes),
      confirmID: "pick.saveWithout.yes", confirm: { actions.saveWithout(true) }
    )
    .task(id: state.alert) {
      if let alert = state.alert { await present(alert) }
    }
    .onChange(of: state.arrangement?.operation, initial: true) {
      if let arrangement = state.arrangement { asked = arrangement }
    }
    .confirmsArrangement(
      state.arrangement ?? asked,
      isPresented: .init(
        get: { state.arrangement != nil }, set: { if !$0 { actions.confirmArrangement(nil) } }),
      confirm: { actions.confirmArrangement($0) })
  }

  /// The meals, newest first, each under its title. The first title's place is left to the one that
  /// stands at the top. The left page of the open Duo has no buttons under it: `below`
  /// is how much of its foot is covered.
  private func meals(
    titleTop: CGFloat, clock: CGFloat, width: CGFloat, margin: CGFloat, below: CGFloat? = nil
  ) -> some View {
    let content = min(Tokens.Layout.controlMaxWidth, width - 2 * margin)
    return ScrollView {
      VStack(spacing: gap(Tokens.Space.space8)) {
        ForEach(state.meals) { meal in
          VStack(spacing: gap(Tokens.Space.space4)) {
            title(meal)
              .opacity(hidesTitle(meal, top: titleTop) ? 0 : 1)
              .wholeAtPageFoot()
              .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named(Self.page)).minY
              } action: {
                titles[meal.id] = $0
              }
            dishes(
              meal, titleTop: titleTop, width: content,
              bindingInset: below == nil ? nil : (width - content) / 2)
          }
          .id(meal.id)
        }
        if !state.unread.isEmpty {
          unread
            // Without a meal over it, the first stands clear of the close button.
            .padding(.top, state.meals.isEmpty ? titleHeight + gap(Tokens.Space.space4) : 0)
            .onGeometryChange(for: CGFloat.self) {
              $0.frame(in: .named(Self.page)).minY
            } action: {
              unreadTop = $0
            }
        }
      }
      .scrollTargetLayout()
      .frame(width: content)
      .frame(maxWidth: .infinity)
      .padding(.top, titleTop)
      .padding(
        .bottom,
        (state.unread.isEmpty ? gap(Tokens.Space.space6) : Tokens.Layout.pressGap) + (below ?? 0))
    }
    .coordinateSpace(.named(Self.page))
    .scrollPosition($position)
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { offset = $1 }
    .onGeometryChange(for: CGFloat.self, of: { [below] in $0.size.height - (below ?? 0) }) {
      viewport = $0
      revealWriting()
    }
    .onChange(of: state.focusedDish) { writingFoot = nil }
    .onChange(of: writingFoot == nil) { revealWriting() }
    .fadesAtPageEdges(top: clock, bottom: true)
    .onChange(of: titles, initial: true) { _, known in
      guard !started, known.count == state.meals.count else { return }
      started = true
      if let startMeal, let top = known[startMeal] { position.scrollTo(y: top - titleTop) }
      shown()
    }
  }

  /// The dish named on the right page of the open Duo: the one being written in, the one last
  /// opened, or the next without a name.
  private var onRightPage: RecordPickPageState.Dish? {
    let chosen = state.chosen
    let start = state.meals.first { $0.id == startMeal }?.dishes
      .first { $0.standing == .chosen && $0.name.isEmpty }
    return chosen.first { $0.id == state.focusedDish } ?? chosen.first { $0.id == opened }
      ?? start ?? chosen.first { $0.name.isEmpty } ?? chosen.first
  }

  private func openedDish(width: CGFloat) -> some View {
    ScrollView {
      if let dish = onRightPage,
        let meal = state.meals.first(where: { $0.dishes.contains { $0.id == dish.id } })
      {
        self.dish(dish, of: meal, width: width, form: .page)
          .frame(width: width)
          .frame(maxWidth: .infinity)
          .id(dish.id)
      }
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
  }

  /// Scrolls until the name being written is seen with its example. The page then stays where it is
  /// scrolled to.
  private func revealWriting() {
    guard state.focusedDish != nil, let writingFoot, viewport > 0 else { return }
    let hidden = writingFoot - (viewport - Tokens.Grabber.levelHeight)
    if hidden > 0 { position.scrollTo(y: offset + hidden) }
  }

  /// The photos that have no meal yet, each on a line of its own at the end of the page.
  private var unread: some View {
    VStack(spacing: gap(Tokens.Space.space2)) {
      ForEach(state.unread) { photo in
        let loading = photo.standing == .loading
        PhotoNoteRow(
          words: RecordWords.count(photo.id, loading ? .pickLoadingOne : .pickUnreadOne),
          action: loading
            ? nil : ("pick.readAgain", .cameraRetry, { actions.readAgain(photo.id) })
        ) { unreadPrint(photo) }
      }
    }
  }

  @ViewBuilder private func unreadPrint(_ photo: RecordPickPageState.Unread) -> some View {
    let side = PhotoNoteRow<EmptyView>.leadSide
    if let print = photo.print {
      ArrangePrint(print: print, edge: side)
    } else {
      PhotoPlaceholder(state: photo.standing == .loading ? .waiting : .lost)
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
        .overlay {
          if photo.standing == .loading { Spinner(staticFixture: freezesMotion) }
        }
    }
  }

  /// Whether those lines are in sight, or there are none.
  private var showsUnread: Bool {
    guard !state.unread.isEmpty, let unreadTop, viewport > 0 else { return true }
    return unreadTop + PhotoNoteRow<EmptyView>.leadSide <= viewport
  }

  /// Over the buttons while the lines are further down: how many there are, with the way to them.
  private func unreadSummary(titleTop: CGFloat) -> some View {
    PhotoNoteRow(
      words: state.failed > 0
        ? RecordWords.count(state.failed, .pickUnread)
        : RecordWords.count(state.loading, .pickLoading),
      action: (
        "pick.seeUnread", .pickSeeUnread,
        {
          guard let unreadTop else { return }
          let top = titleTop + titleHeight + gap(Tokens.Space.space4)
          withAnimation(reduced ? nil : .smooth) {
            position.scrollTo(y: offset + unreadTop - top)
          }
        }
      )
    ) {
      if state.failed > 0 {
        HonomeIcon(.photoOff, size: .row).foregroundStyle(.inkSecondary)
      } else {
        Spinner(staticFixture: freezesMotion)
      }
    }
  }

  private func present(_ alert: RecordPickPageState.Alert) async {
    let notice =
      switch alert {
      case .discard:
        KeptWordsAlert.discard(
          title: .writeDiscardAsk, continueTitle: .writeDiscardNo, resume: actions.resume,
          discard: actions.discard)
      case .saveFailed:
        KeptWordsAlert.failed(
          message: .pickSaveFailedNote, keepsDraft: true, retry: actions.save,
          close: actions.keepDraftAndClose)
      }
    await KeptWordsAlert.present(
      notice, in: { accountWindow?.window }, animated: !freezesMotion)
  }

  private var saveWithoutTitle: Text {
    Text(
      verbatim: String(
        localized: state.loading > 0 ? .pickSaveWithoutWaitingAsk : .pickSaveWithoutAsk)
        + RecordWords.count(state.unread.count, .pickSaveWithoutCount))
  }

  private func dishes(
    _ meal: RecordPickPageState.Meal, titleTop: CGFloat, width: CGFloat, bindingInset: CGFloat?
  ) -> some View {
    VStack(alignment: .leading, spacing: gap(Tokens.Space.space5)) {
      RecordPlaceLine(
        id: "pick.place", place: meal.place, time: meal.time, note: meal.placeNote,
        freezesMotion: freezesMotion,
        change: meal.title.canChangePlace ? { actions.changePlace(meal.id) } : nil
      )
      // Its words and button would show on both sides of the title standing over them.
      .scrollTransition(
        .animated.threshold(.visible(1).inset(by: titleTop + titleHeight))
      ) { line, phase in
        line.opacity(phase == .topLeading ? 0 : 1)
      }
      .wholeAtPageFoot(inset: Tokens.Space.space4)
      ForEach(meal.dishes) { dish in
        self.dish(
          dish, of: meal, width: width,
          form: bindingInset.map {
            .summary(opened: dish.id == onRightPage?.id, bindingInset: $0)
          } ?? .row)
      }
      if meal.canArrange, state.arrangeFrom == .line {
        ArrangeEntry(id: "pick.arrange") { actions.arrange(meal.id, nil) }
          .padding(.top, -gap(Tokens.Space.space2))
          // Its own touch height keeps the words clear of the rest of the fade.
          .wholeAtPageFoot(inset: Tokens.Space.space4)
      }
    }
  }

  private func dish(
    _ dish: RecordPickPageState.Dish, of meal: RecordPickPageState.Meal, width: CGFloat,
    form: RecordPickDishRow.Form
  ) -> some View {
    RecordPickDishRow(
      dish: dish, width: width, focused: state.focusedDish == dish.id,
      editable: !state.saving, freezesMotion: freezesMotion, form: form,
      space: Self.page, nameMoved: { writingFoot = $0 },
      actions: .init(
        menu: .init(
          withOthers: meal.canArrange ? { actions.arrange(meal.id, dish.id) } : nil,
          apart: dish.more.isEmpty ? nil : { actions.takeApart(dish.id) },
          leaveOut: state.canLeaveOut ? { actions.leaveOut(dish.id) } : nil),
        open: {
          opened = dish.id
          actions.focusName(dish.id, true)
        },
        enlarge: { actions.enlarge(dish.id) },
        changeName: { actions.changeName(dish.id, $0) },
        focusName: {
          if $0 { opened = dish.id }
          actions.focusName(dish.id, $0)
        },
        markedNameChanged: { actions.changeMarkedName(dish.id, $0) },
        next: state.next(after: dish.id).map { next in { actions.focusName(next, true) } },
        putBack: { actions.putBack(dish.id) },
        showRecord: { actions.showRecord(dish.id) },
        joinSimilar: { actions.joinSimilar(dish.id) }))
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
  @ViewBuilder private func standingTitle(top: CGFloat, underToast: Bool) -> some View {
    if let index = standing(top: top) {
      let next = index + 1 < state.meals.count ? titles[state.meals[index + 1].id] : nil
      let push = min(0, (next ?? .infinity) - top - titleHeight - Tokens.Space.space2)
      title(state.meals[index])
        .opacity(underToast ? 0 : max(0, 1 + 2 * push / titleHeight))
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
    VStack(spacing: gap(Tokens.Space.space2)) {
      if let need = state.need {
        Text(need)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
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
    }
  }

  /// Scales the spacing with the selected text size.
  private func gap(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

extension View {
  /// Where the page rests, it is there whole or not at all, not half under the fade of the foot.
  fileprivate func wholeAtPageFoot(inset: CGFloat = Tokens.Grabber.levelHeight) -> some View {
    scrollTransition(
      .animated.threshold(.visible(1).inset(by: inset))
    ) { content, phase in
      content.opacity(phase == .bottomTrailing ? 0 : 1)
    }
  }
}
