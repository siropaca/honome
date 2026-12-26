import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// The common content for the live meal sheet and the spec's fixed patterns.
struct RecordMealPrint: Identifiable {
  let id: UUID
  let time: String
  var unsent = false
  var image: CGImage?
  var originalRevision: Int64?
  var url: (@Sendable () async -> URL?)?
  var thumbnail: (@Sendable () async -> CGImage?)?
}

/// Draws the fixed two-column grid and keeps the footer outside its scroll view.
struct RecordMealSheet: View {
  let title: String
  let caption: String
  let current: Bool
  var muted = false
  var unsentCount = 0
  let prints: [RecordMealPrint]
  var photoVisibility: ((UUID, Bool) -> Void)?
  var menuItem: UUID?
  var focusPhoto: UUID?
  var focusBlocked = false
  var accessibilityExcluded = false
  let close: () -> Void
  let add: () -> Void
  let changePlace: () -> Void
  let show: (UUID) -> Void
  let remove: (UUID) -> Void
  private enum Focus: Hashable {
    case heading
    case photo(UUID)
  }
  private struct RemovalFocus: Equatable {
    let removed: UUID
    let target: Focus
  }
  @AccessibilityFocusState(for: .voiceOver) private var focused: Focus?
  @State private var removalFocus: RemovalFocus?
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

  var body: some View {
    RecordMealSurface(
      close: close, footer: current ? AnyView(footer) : nil,
      accessibilityExcluded: accessibilityExcluded
    ) { width in
      VStack(alignment: .leading, spacing: 0) {
        heading.padding(.bottom, space(Tokens.Space.space4))
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: Tokens.Layout.printGap), count: 2),
          alignment: .leading, spacing: space(Tokens.Space.space3)
        ) {
          ForEach(prints) { print in
            cell(print, size: max(0, (width - Tokens.Layout.printGap) / 2))
          }
        }
      }
    }
    .onChange(of: focusPhoto, initial: true) { previous, value in
      if let value {
        focused = .photo(value)
      } else if previous == nil {
        focused = .heading
      }
    }
    .onChange(of: prints.map(\.id)) { previous, remaining in
      guard voiceOverEnabled, !focusBlocked,
        let removed = previous.firstIndex(where: { !remaining.contains($0) })
      else { return }
      let target: Focus =
        remaining.indices.contains(removed) ? .photo(remaining[removed]) : .heading
      removalFocus = RemovalFocus(removed: previous[removed], target: target)
    }
    .onChange(of: focusBlocked) { _, blocked in
      if blocked { removalFocus = nil }
    }
    .task(id: removalFocus) {
      guard let removalFocus else { return }
      // The system alert finishes dismissing after SwiftUI clears its binding.
      do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
      focused = removalFocus.target
      self.removalFocus = nil
    }
  }

  /// Uses the mock's compact heading and room for the place change action.
  private var heading: some View {
    VStack(alignment: .leading, spacing: 0) {
      let captionToken = Tokens.Typography.caption
      JapaneseCounter.display(
        caption, pointSize: captionToken.size * captionToken.scale(at: textSize)
      )
      .textStyle(captionToken).foregroundStyle(.inkSecondary)
      let columns =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading))
        : AnyLayout(HStackLayout(spacing: space(Tokens.Space.space4)))
      columns {
        Text(verbatim: title)
          .textStyle(Tokens.Typography.title)
          .foregroundStyle(muted ? Color.inkPlaceholder : .ink)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("record.meal.title")
          .accessibilityFocused($focused, equals: .heading)
        if current {
          Button(.placeChange, action: changePlace)
            .buttonStyle(.plain)
            .textStyle(Tokens.Typography.subhead).fontWeight(.medium)
            .foregroundStyle(.gold)
            .frame(minHeight: 44)
            .accessibilityIdentifier("record.meal.place")
        }
      }
      if unsentCount > 0 {
        let token = Tokens.Typography.footnote
        let line =
          JapaneseCounter.join(unsentCount, counter: String(localized: .mealDishes))
          + String(localized: .mealUnsentNote)
        JapaneseCounter.display(line, pointSize: token.size * token.scale(at: textSize))
          .textStyle(token)
          .foregroundStyle(.inkSecondary)
          .padding(.top, space(Tokens.Space.space1))
      }
    }
  }

  /// Fits the add button to the same width as the grid.
  private var footer: some View {
    Button(action: add) {
      let token = Tokens.Typography.body
      let iconSize = (token.size * token.scale(at: textSize) * Tokens.Layout.iconLabelRatio)
        .rounded()
      HStack(spacing: space(Tokens.Layout.iconLabelGap)) {
        Image(.mealCameraGlyph).resizable()
          .frame(width: iconSize, height: iconSize)
          .accessibilityHidden(true)
        Text(.mealAdd).textStyle(token).fontWeight(.semibold)
      }
      .foregroundStyle(.paper)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: 52)
      .background(.ink, in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("record.meal.add")
  }

  /// Puts the time and accessible actions under a same-sized print.
  private func cell(_ print: RecordMealPrint, size: CGFloat) -> some View {
    let words = print.time.isEmpty ? "" : print.time + String(localized: .mealTakenAt)
    let parts = [
      String(localized: print.id == prints.first?.id ? .mealLatest : .mealPhoto), words,
      print.unsent ? String(localized: .mealUnsent) : "",
    ].filter { !$0.isEmpty }
    let label = ListFormatter.localizedString(byJoining: parts)
    return VStack(alignment: .leading, spacing: 0) {
      Button {
        show(print.id)
      } label: {
        RecordMealImage(print: print, pixels: 700)
          .frame(width: size, height: size)
          .clipped()
          .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
          .overlay(alignment: .bottomTrailing) {
            Image(.mealZoomGlyph).resizable()
              .frame(width: 16, height: 16)
              .foregroundStyle(.ink)
              .frame(width: 28, height: 28)
              .background(.paper.opacity(0.88), in: Circle())
              .padding(Tokens.Space.space2)
              .accessibilityHidden(true)
          }
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text(verbatim: label))
      .accessibilityHint(Text(.mealShowHint))
      .accessibilityIdentifier("record.meal.photo")
      .accessibilityFocused($focused, equals: .photo(print.id))
      .onScrollVisibilityChange(threshold: 0.01) { photoVisibility?(print.id, $0) }
      .onDisappear { photoVisibility?(print.id, false) }
      HStack(spacing: 0) {
        Text(verbatim: words + (print.unsent ? " · " + String(localized: .mealUnsent) : ""))
          .textStyle(Tokens.Typography.caption).foregroundStyle(.inkSecondary)
          .accessibilityHidden(true)
        Spacer(minLength: 0)
        if current {
          Menu {
            Button(role: .destructive) {
              remove(print.id)
            } label: {
              Label(.mealRemove, systemImage: "nosign")
            }
            .accessibilityIdentifier("record.meal.remove")
          } label: {
            RecordMealDots()
              .frame(width: 44, height: 44, alignment: .trailing)
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(
            Text(
              verbatim: ListFormatter.localizedString(
                byJoining: parts + [String(localized: .mealMore)]))
          )
          .accessibilityIdentifier("record.meal.more")
          .padding(.vertical, -4)
        }
      }
      .frame(minHeight: 36)
    }
    .overlay(alignment: .bottomTrailing) {
      if menuItem == print.id {
        Label(.mealRemove, systemImage: "nosign")
          .textStyle(Tokens.Typography.body).foregroundStyle(.shu)
          .frame(width: 218, height: 66)
          .background(.regularMaterial, in: .rect(cornerRadius: 24))
          .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.ink.opacity(0.08)))
          .offset(y: -36)
          .zIndex(2)
      }
    }
    .zIndex(menuItem == print.id ? 1 : 0)
  }

  /// Applies the shared Dynamic Type spacing tier.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}

struct RecordMealDots: View {
  var body: some View {
    HStack(spacing: 5 - 8.0 / 3) {
      ForEach(0..<3) { _ in Circle().frame(width: 8.0 / 3, height: 8.0 / 3) }
    }
    .frame(width: 20, height: 20)
    .foregroundStyle(.inkSecondary)
    .accessibilityHidden(true)
  }
}

/// Decodes protected photos away from layout and cancels a departed print's request.
struct RecordMealImage: View {
  let print: RecordMealPrint
  let pixels: Int
  var fit = false
  var onPhotoSize: ((CGSize?) -> Void)?
  @State private var loaded: CGImage?

  var body: some View {
    GeometryReader { geometry in
      if let image = print.image ?? loaded {
        Image(decorative: image, scale: 1)
          .resizable().aspectRatio(contentMode: fit ? .fit : .fill)
          .frame(width: geometry.size.width, height: geometry.size.height)
          .clipped()
      } else {
        Rectangle().fill(Color.surface)
      }
    }
    .onChange(
      of: (print.image ?? loaded).map {
        CGSize(width: $0.width, height: $0.height)
      }, initial: true
    ) { _, size in onPhotoSize?(size) }
    .task(id: print.originalRevision) {
      guard print.image == nil else { return }
      if let thumbnail = await print.thumbnail?(), !Task.isCancelled { loaded = thumbnail }
      guard fit, !Task.isCancelled, let url = await print.url?() else { return }
      let image = await RecordImages.thumbnail(url, maxPixels: pixels)
      if !Task.isCancelled { loaded = image }
    }
  }
}

/// Places meal navigation in the Duo side band at the spec mock’s page and button insets.
enum RecordMealBandLayout {
  // In the mock the page clears the round corner, and the 44pt button starts 148pt down.
  static let pageTop: CGFloat = 24
  static let buttonCenter: CGFloat = 170
}

/// Uses the reserved-region posture just as the camera does, including the Duo's right page.
struct RecordMealSurface<Content: View>: View {
  var fraction: CGFloat?
  let close: () -> Void
  var footer: AnyView?
  var accessibilityExcluded = false
  @ViewBuilder let content: (CGFloat) -> Content
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var regions = CameraRegions()
  @State private var contentHeight: CGFloat = 0
  @State private var footerHeight: CGFloat = 0
  @GestureState private var pull: CGFloat = 0

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let rail: CGFloat = book || posture == .outer ? 84 : 0
        let x = book ? size.width / 2 + 20 : 0
        let width = max(0, size.width - rail - x)
        let contentWidth = max(0, min(480, width - 2 * Tokens.Layout.screenMargin))
        let top = max(safe.safeAreaInsets.top, rail > 0 ? RecordMealBandLayout.pageTop : 0)
        let bottom = max(12, safe.safeAreaInsets.bottom)
        let tallest = max(0, size.height - top - 10)
        let limit = fraction.map { min(tallest, size.height * $0) } ?? tallest
        ZStack(alignment: .bottomLeading) {
          if !book {
            Button(action: close) {
              Rectangle().fill(.black.opacity(0.28))
            }
            .buttonStyle(.plain).accessibilityLabel(Text(.navClose))
            .excludingMealBackground(accessibilityExcluded)
          }
          panel(
            book: book, width: width, contentWidth: contentWidth, limit: limit,
            screenHeight: size.height,
            top: top, bottom: bottom
          )
          .padding(.leading, x)
          .offset(y: book ? 0 : pull)
          if book {
            Button(action: close) {
              Image(.cameraCloseGlyph)
                .renderingMode(.template).resizable().frame(width: 20, height: 20)
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(.navClose))
            .excludingMealBackground(accessibilityExcluded)
            .position(x: size.width - rail / 2, y: RecordMealBandLayout.buttonCenter)
          }
        }
        .frame(width: size.width, height: size.height, alignment: .bottomLeading)
        .background { CameraRegionReader { regions = $0 } }
      }
      .ignoresSafeArea(.container)
    }
    .accessibilityAction(.escape, close)
    .accessibilityHidden(accessibilityExcluded)
  }

  /// Measures the content's ideal height and scrolls only when the sheet reaches its cap.
  private func panel(
    book: Bool, width: CGFloat, contentWidth: CGFloat, limit: CGFloat, screenHeight: CGFloat,
    top: CGFloat, bottom: CGFloat
  ) -> some View {
    let under = scaled(Tokens.Space.space4) + (footer == nil ? bottom : 0)
    let head = book ? top + scaled(Tokens.Space.space4) : 28
    let height =
      book
      ? screenHeight : fraction != nil ? limit : min(limit, head + contentHeight + footerHeight)
    return VStack(spacing: 0) {
      if book {
        Color.clear.frame(height: head)
          .accessibilityHidden(true)
      } else {
        Capsule().fill(.inkPlaceholder.opacity(0.6))
          .frame(width: 36, height: 5)
          .frame(maxWidth: .infinity)
          .padding(.top, scaled(Tokens.Space.space2))
          .frame(height: head, alignment: .top)
          .contentShape(.rect)
          .gesture(
            DragGesture()
              .updating($pull) { value, offset, _ in offset = max(0, value.translation.height) }
              .onEnded { value in
                if value.translation.height > 90 || value.velocity.height > 500 { close() }
              }
          )
          .accessibilityHidden(true)
      }
      ScrollView {
        // Keep the scroll view mounted while the enlarged photo covers its contents.
        content(contentWidth).padding(.bottom, under)
          .excludingMealBackground(accessibilityExcluded)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            contentHeight = $0
          }
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize)
      .frame(width: contentWidth, height: max(1, height - head - footerHeight))
      .accessibilityHidden(accessibilityExcluded)
      if let footer {
        footer.frame(width: contentWidth)
          .excludingMealBackground(accessibilityExcluded)
          .padding(.top, scaled(Tokens.Space.space2))
          .padding(.bottom, bottom + scaled(Tokens.Space.space1))
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            footerHeight = $0
          }
      }
    }
    .frame(width: width)
    .background { PaperBackground() }
    .clipShape(.rect(topLeadingRadius: book ? 0 : 34, topTrailingRadius: book ? 0 : 34))
  }

  /// Uses the shared spacing tiers for the sheet's vertical rhythm.
  private func scaled(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
