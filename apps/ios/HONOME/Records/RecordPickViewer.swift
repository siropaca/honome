import HONOMECamera
import HONOMEDesign
import SwiftUI

/// The chosen photos, one at a time and as large as they go, each with its name under it, or beside
/// it on the open Duo, and its meal over it. A swipe or the button goes to the next. The photos of
/// one dish have its one name.
struct RecordPickViewer: View {
  private struct Page: Identifiable {
    let meal: RecordPickPageState.Title
    let dish: RecordPickPageState.Dish
    let print: RecordMealPrint
    var id: UUID { print.id }
  }

  private let pages: [Page]
  let focusedDish: UUID?
  let nameFields: RecordNameFields
  var freezesMotion = false
  let actions: RecordPickPageActions
  /// Gives the dish last seen, for the page to be at it.
  let close: (UUID) -> Void
  @State private var current: UUID?
  @State private var regions = CameraRegions()
  @State private var windowBottom: CGFloat?
  @State private var buttonHeight: CGFloat = 0
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.accessibilityReduceMotion) private var reduced

  init(
    meals: [RecordPickPageState.Meal], opening: UUID, focusedDish: UUID? = nil,
    nameFields: RecordNameFields, freezesMotion: Bool = false, actions: RecordPickPageActions,
    close: @escaping (UUID) -> Void
  ) {
    pages = meals.flatMap { meal in
      meal.dishes.filter { $0.standing == .chosen }.flatMap { dish in
        dish.photos.map { Page(meal: meal.title, dish: dish, print: $0) }
      }
    }
    self.focusedDish = focusedDish
    self.nameFields = nameFields
    self.freezesMotion = freezesMotion
    self.actions = actions
    self.close = close
    _current = State(initialValue: opening)
  }

  private var index: Int { pages.firstIndex { $0.id == current } ?? 0 }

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
            if pages.indices.contains(index) {
              words(pages[index].dish, book: book, height: size.height - top - bottom)
                .padding(.top, book ? top : 0)
                .padding(.bottom, bottom)
                .frame(width: spread.rightEdge - spread.rightStart)
            }
          }
          if pages.indices.contains(index) {
            RecordMealControl.fixedTitle(
              Text(verbatim: pages[index].meal.words), ground: .photo
            )
            .padding(.top, top + Tokens.FloatingControl.topInset)
            .frame(width: spread.leftWidth)
            // The keyboard leaves the photo less room, and it would cover what is being named.
            .opacity(focusedDish == nil ? 1 : 0)
            .animation(reduced ? nil : .smooth, value: focusedDish == nil)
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
        ForEach(pages) { page in
          RecordMealImage(print: page.print, pixels: 2048, fit: true, explains: true)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .bottom) { thumbs(page) }
        }
      }
      .scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: Binding(get: { current }, set: move))
    // A new width would leave the photo between two pages.
    .id(width)
  }

  /// The dish's photos, when it has several.
  @ViewBuilder private func thumbs(_ page: Page) -> some View {
    let photos = page.dish.photos
    if photos.count > 1 {
      RecordPhotoThumbs(
        photos: photos, selected: page.id, identifierPrefix: "pick.viewer.photoThumb",
        select: { show(photos[$0].id) }, more: { show(photos[$0].id) }
      )
      .frame(width: RecordPhotoThumbs.width(for: photos.count))
      .padding(.bottom, Tokens.Space.space3)
    }
  }

  /// The name and the button, in a page of the given height. A long name scrolls in its field, for
  /// the photo over it and the button to stay.
  private func words(
    _ dish: RecordPickPageState.Dish, book: Bool, height: CGFloat
  ) -> some View {
    let others =
      buttonHeight + (book ? 2 : 1) * Tokens.Space.space5
      + (book ? 0 : Tokens.EmptyPhotoFrame.side + Tokens.Space.space4)
    return VStack(spacing: Tokens.Space.space5) {
      RecordNameEntry(
        id: "pick.viewer.name", fields: nameFields, fieldKey: .init(.pickViewer, dish.id),
        name: dish.name, focused: focusedDish == dish.id,
        showsExample: dish.name.isEmpty || focusedDish == dish.id, reservesExample: true,
        freezesMotion: freezesMotion, maximumHeight: height - others,
        change: { actions.changeName(dish.id, $0) },
        focusChanged: { actions.focusName(dish.id, $0) },
        markedNameChanged: { actions.changeMarkedName(dish.id, $0) },
        next: pages[index...].first { $0.dish.id != dish.id }.map { page in
          { show(page.id) }
        },
        menu: { EmptyView() }
      )
      .id(dish.id)
      if book { Spacer(minLength: 0) }
      let last = index == pages.count - 1
      WideButton(
        title: Text(last ? .pickLast : .pickNext), kind: .quiet,
        action: last ? leave : showNext
      )
      .accessibilityIdentifier("pick.viewer.next")
      .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { buttonHeight = $0 }
    }
    .frame(maxWidth: Tokens.Layout.controlMaxWidth)
    .padding(.horizontal, book ? Tokens.Space.space6 : Tokens.Layout.screenMargin)
  }

  private func showNext() {
    guard index + 1 < pages.count else { return }
    show(pages[index + 1].id)
  }

  private func show(_ photo: UUID) {
    withAnimation(reduced ? nil : .smooth) { move(to: photo) }
  }

  private func move(to photo: UUID?) {
    guard photo != current, let next = pages.first(where: { $0.id == photo }) else { return }
    if pages.indices.contains(index) {
      let dish = pages[index].dish.id
      if dish != next.dish.id {
        // The old editor is dismantled as soon as its dish changes.
        nameFields.commit(.init(.pickViewer, dish))
        if focusedDish != nil { actions.focusName(next.dish.id, true) }
      }
    }
    current = photo
  }

  private func leave() {
    guard pages.indices.contains(index) else { return }
    let dish = pages[index].dish.id
    nameFields.commit(.init(.pickViewer, dish))
    close(dish)
  }
}
