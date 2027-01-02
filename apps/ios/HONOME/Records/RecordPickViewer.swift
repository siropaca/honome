import HONOMECamera
import HONOMEDesign
import SwiftUI

/// The chosen photos, one at a time and as large as they go, each with its name under it, or beside
/// it on the open Duo. A swipe or the button goes to the next.
struct RecordPickViewer: View {
  let dishes: [RecordPickPageState.Dish]
  let focusedDish: UUID?
  var freezesMotion = false
  let actions: RecordPickPageActions
  /// Gives the photo last seen, for the page to be at it.
  let close: (UUID) -> Void
  @State private var current: UUID?
  @State private var regions = CameraRegions()
  @State private var windowBottom: CGFloat?
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.accessibilityReduceMotion) private var reduced

  init(
    dishes: [RecordPickPageState.Dish], opening: UUID, focusedDish: UUID? = nil,
    freezesMotion: Bool = false, actions: RecordPickPageActions, close: @escaping (UUID) -> Void
  ) {
    self.dishes = dishes
    self.focusedDish = focusedDish
    self.freezesMotion = freezesMotion
    self.actions = actions
    self.close = close
    _current = State(initialValue: opening)
  }

  private var index: Int { dishes.firstIndex { $0.id == current } ?? 0 }

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let rail = book || posture == .outer
        let spread = RecordEditorSpread(size: size, regions: regions, book: book, rail: rail)
        let top = max(safe.safeAreaInsets.top, rail ? RailPlace.pageTop : 0)
        let bottom = PageBottomInset.height(
          full: full.frame(in: .global), safe: safe.frame(in: .global),
          windowBottom: windowBottom, typing: focusedDish != nil)
        let layout =
          book
          ? AnyLayout(
            HStackLayout(alignment: .top, spacing: spread.rightStart - spread.leftWidth))
          : AnyLayout(VStackLayout(spacing: Tokens.Space.space4))
        ZStack(alignment: .topLeading) {
          layout {
            photos(width: spread.leftWidth)
              .frame(width: spread.leftWidth)
              // The system draws the photos beside it under the rail and over the fold.
              .clipped()
              .padding(.top, top)
              .padding(.bottom, book ? bottom : 0)
            if dishes.indices.contains(index) {
              words(dishes[index], book: book)
                .padding(.top, book ? top : 0)
                .padding(.bottom, bottom)
                .frame(width: spread.rightEdge - spread.rightStart)
            }
          }
          if let center = RailPlace.center(
            in: size, placement: rail ? .duo : .page(edge: .trailing, safeTop: top),
            occlusions: regions.occlusions)
          {
            RoundGlassButton(icon: .close, ground: .photo, action: leave)
              .accessibilityIdentifier("pick.viewer.close")
              .position(center)
          }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { CameraRegionReader { regions = $0 }.allowsHitTesting(false) }
      }
      .ignoresSafeArea(.container)
    }
    .background {
      Color.black
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) {
          windowBottom = $0
        }
        .ignoresSafeArea()
    }
    .environment(\.colorScheme, .dark)
  }

  private func photos(width: CGFloat) -> some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(dishes) { dish in
          RecordMealImage(print: dish.print, pixels: 2048, fit: true, explains: true)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .clipped()
        }
      }
      .scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $current)
    // A new width would leave the photo between two pages.
    .id(width)
  }

  private func words(_ dish: RecordPickPageState.Dish, book: Bool) -> some View {
    VStack(spacing: Tokens.Space.space5) {
      RecordNameEntry(
        id: "pick.viewer.name", name: dish.name, focused: focusedDish == dish.id,
        showsExample: dish.name.isEmpty, reservesExample: true, freezesMotion: freezesMotion,
        change: { actions.changeName(dish.id, $0) },
        focusChanged: { actions.focusName(dish.id, $0) },
        markedNameChanged: { actions.changeMarkedName(dish.id, $0) },
        menu: { EmptyView() }
      )
      .id(dish.id)
      if book { Spacer(minLength: 0) }
      let last = index == dishes.count - 1
      WideButton(
        title: Text(last ? .pickLast : .pickNext), kind: .quiet,
        action: last ? leave : showNext
      )
      .accessibilityIdentifier("pick.viewer.next")
    }
    .frame(maxWidth: Tokens.Layout.controlMaxWidth)
    .padding(.horizontal, book ? Tokens.Space.space6 : Tokens.Layout.screenMargin)
  }

  private func showNext() {
    guard index + 1 < dishes.count else { return }
    withAnimation(reduced ? nil : .smooth) { current = dishes[index + 1].id }
  }

  private func leave() {
    if let current { close(current) }
  }
}
