import HONOMECamera
import HONOMEDesign
import SwiftUI

/// A paper sheet that rises from the bottom or occupies the Duo's right page.
struct PaperSheet<Content: View>: View {
  /// A sheet tied to the camera's photo and the current keyboard frame.
  struct PhotoPlacement {
    let layout: CameraLayout
    var expanded = false
    var keyboardTop: CGFloat?
    var canPull = true
  }

  /// A question before the record changes dims both pages of the Duo, lets its photos run past the
  /// margins, and stays while the change is being saved.
  enum Role: Equatable {
    case page
    case confirmation(saving: Bool)
  }

  var photo: PhotoPlacement?
  var dimsBackdrop = true
  var fraction: CGFloat?
  var controlID = "record.meal"
  var close: () -> Void = {}
  var footer: AnyView?
  let travel: SheetTravel
  var decoration: ((CGRect, CGRect, CGFloat, CGRect) -> AnyView)?
  var onInteraction: (() -> Void)?
  var role = Role.page
  @ViewBuilder let content: (CGFloat, CameraLayout.Posture, CGFloat) -> Content
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var regions = CameraRegions()
  @State private var contentHeight: CGFloat = 0
  @State private var footerHeight: CGFloat = 0
  @State private var atTop = true
  @State private var moreBelow = false
  @State private var visibleScrollFrame = CGRect.zero
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var canDismiss: Bool { role != .confirmation(saving: true) }

  /// Closes from the backdrop or rail only when the caller allows dismissal.
  private func dismiss() {
    guard canDismiss else { return }
    onInteraction?()
    travel.dismiss(reduced: reduced, close: close)
  }

  var body: some View {
    if let photo {
      photoSheet(photo)
    } else {
      pageSheet
    }
  }

  private var pageSheet: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let rail: CGFloat = book || posture == .outer ? RailPlace.width : 0
        let x = book ? size.width / 2 + Tokens.Layout.screenMargin : 0
        let width = max(0, size.width - rail - x)
        let contentWidth = max(
          0, min(Tokens.Layout.controlMaxWidth, width - 2 * Tokens.Layout.screenMargin))
        let top = max(safe.safeAreaInsets.top, rail > 0 ? RailPlace.pageTop : 0)
        let bottom = max(Tokens.Layout.bottomEdgeMin, safe.safeAreaInsets.bottom)
        let tallest = max(0, size.height - top - 10)
        let limit = fraction.map { min(tallest, size.height * $0) } ?? tallest
        ZStack(alignment: .bottomLeading) {
          if !book || role != .page {
            backdrop
          }
          panel(
            posture: posture, width: width, contentWidth: contentWidth, limit: limit,
            screenHeight: size.height,
            top: top, bottom: bottom
          )
          .padding(.leading, x)
          .modifier(
            SheetTravelEffect(
              travel: travel, distance: size.height, horizontal: book, canPull: atTop && canDismiss,
              close: close)
          )
          .onChange(of: travel.pulling) { _, distance in
            if distance > 0 { onInteraction?() }
          }
          if book,
            let center = RailPlace.center(
              in: size, placement: .duo, occlusions: regions.occlusions)
          {
            RoundGlassButton(icon: .close, action: dismiss)
              .accessibilityIdentifier("\(controlID).close")
              .position(center)
          }
          if let decoration {
            decoration(
              CGRect(x: x, y: top, width: width, height: max(0, size.height - top)),
              full.frame(in: .global), bottom, visibleScrollFrame)
          }
        }
        .frame(width: size.width, height: size.height, alignment: .bottomLeading)
        .background { CameraRegionReader { regions = $0 } }
      }
      .ignoresSafeArea(.container)
    }
  }

  /// Measures the content's ideal height and scrolls only when the sheet reaches its cap.
  private func panel(
    posture: CameraLayout.Posture, width: CGFloat, contentWidth: CGFloat, limit: CGFloat,
    screenHeight: CGFloat, top: CGFloat, bottom: CGFloat
  ) -> some View {
    let book = posture == .innerSideways
    let under = scaled(Tokens.Space.space4) + (footer == nil ? bottom : 0)
    let bookInset = book ? top + scaled(Tokens.Space.space4) : nil
    let head = bookInset ?? Tokens.Grabber.levelHeight
    let height =
      book
      ? screenHeight : fraction != nil ? limit : min(limit, head + contentHeight + footerHeight)
    return paper(width: width, bookInset: bookInset) {
      ScrollView {
        content(contentWidth, posture, (width - contentWidth) / 2).padding(.bottom, under)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            contentHeight = $0
          }
      }
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.contentInsets.top <= 1
      } action: { _, value in
        atTop = value
      }
      .onScrollPhaseChange { _, phase in
        if phase == .tracking || phase == .interacting { onInteraction?() }
      }
      .scrollIndicators(.hidden)
      .scrollClipDisabled(role != .page)
      .scrollBounceBehavior(.basedOnSize)
      .frame(width: contentWidth, height: max(1, height - head - footerHeight))
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        visibleScrollFrame = $0
      }
      .onScrollGeometryChange(for: Bool.self) {
        $0.contentSize.height - $0.visibleRect.maxY > 6
      } action: { _, value in
        moreBelow = value
      }
      .overlay(alignment: .bottom) {
        if decoration != nil, footer != nil, moreBelow {
          LinearGradient(
            colors: [Color.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom
          )
          .frame(height: Tokens.Grabber.levelHeight)
          .allowsHitTesting(false)
        }
      }
      if let footer {
        footer.frame(width: contentWidth)
          .padding(.top, scaled(Tokens.Space.space2))
          .padding(.bottom, bottom + scaled(Tokens.Space.space1))
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            footerHeight = $0
          }
      }
    }
  }

  /// Keeps the camera picker within the photo width and above the keyboard.
  private func photoSheet(_ photo: PhotoPlacement) -> some View {
    GeometryReader { screen in
      let layout = photo.layout
      let cap = min(screen.size.height, photo.keyboardTop ?? screen.size.height)
      let legacyStatusBar: CGFloat =
        layout.posture == .phone && layout.hidesStatusBar ? 20 : 0
      let top = max(legacyStatusBar, layout.closeCenter.y - 26) + 10
      let height = max(0, min(cap - top, screen.size.height * (photo.expanded ? 1 : 0.66)))
      backdrop
      paper(width: layout.frame.width, height: height) {
        content(layout.frame.width, layout.posture, 0)
        Spacer(minLength: 0)
      }
      .position(x: layout.frame.midX, y: cap - height / 2)
      .modifier(
        SheetTravelEffect(
          travel: travel, distance: screen.size.height,
          canPull: photo.canPull && canDismiss, close: close))
    }
  }

  @ViewBuilder private var backdrop: some View {
    if dimsBackdrop {
      Button(action: dismiss) {
        SheetDimmer(travel: travel, opacity: Tokens.Opacity.behindSheet)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("\(controlID).backdrop")
    } else {
      Color.clear.contentShape(.rect).onTapGesture(perform: dismiss)
    }
  }

  /// Draws the handle only for sheets that rise from the bottom.
  private func paper<Panel: View>(
    width: CGFloat, height: CGFloat? = nil, bookInset: CGFloat? = nil,
    @ViewBuilder panel: () -> Panel
  ) -> some View {
    let radius = bookInset == nil ? Tokens.Radius.radiusSheet : 0
    return VStack(spacing: 0) {
      if let bookInset {
        Color.clear.frame(height: bookInset)
      } else {
        SheetGrabber()
      }
      panel()
    }
    .frame(width: width, height: height, alignment: .top)
    .background { PaperBackground() }
    .clipShape(.rect(topLeadingRadius: radius, topTrailingRadius: radius))
  }

  /// Uses the shared spacing tiers for the sheet's vertical rhythm.
  private func scaled(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
