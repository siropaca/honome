import HONOMEDesign
import SwiftUI

struct WelcomePage: View {
  let model: AppModel
  @Bindable var welcome: WelcomeModel
  var covered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scene
  @Environment(\.colorScheme) private var scheme
  @State private var focusedLink: ConsentFocus?
  @State private var titleFrame = CGRect.zero
  @State private var wordmarkFrame = CGRect.zero
  @State private var recordFrame = CGRect.zero
  @State private var buttonsFrame = CGRect.zero
  @State private var consentHeight: CGFloat = 0
  @State private var filmReady = false
  @State private var stillPageTop: CGFloat?
  @State private var stillTitleBottom: CGFloat?
  @State private var stillRecordHeight: CGFloat?
  @State private var stillButtonsTop: CGFloat?
  @Environment(\.horizontalSizeClass) private var widthClass
  @Environment(\.accountWindow) private var accountWindow

  private var stillOnly: Bool {
    covered || scene != .active || welcome.document != nil || reduceMotion || voiceOver
      || !clock.stopReasons.isDisjoint(with: [.reduceMotion, .voiceOver, .returning, .largeText])
  }

  private var sampleButtonTop: CGFloat {
    let note = Tokens.Space.scaled(Tokens.Layout.footNoteGap, at: textSize)
    return buttonsFrame.minY - (model.showsRetry ? consentHeight + note : 0)
  }

  private var clock: WelcomeFilmClock { welcome.clock }
  private var showsToast: Bool {
    model.notice != nil && welcome.document == nil && !model.signingIn
  }
  private var usesLargeType: Bool { Tokens.Typography.body.scale(at: textSize) >= 1.5 }
  private var inactive: Bool { covered || scene != .active || welcome.document != nil }

  private var readingNotice: AppNotice? { showsToast ? model.notice : nil }

  var body: some View {
    AccountPages { book, size in
      let whole = accountWindow?.window?.bounds.size ?? size
      let spread = AccountSpread(contentWidth: size.width, screenWidth: whole.width)
      let left = book ? spread.left : size.width
      let rightStart = book ? spread.rightStart : 0
      let right = book ? spread.right : size.width
      let short = !book && whole.height <= 700
      let fold = widthClass == .regular && !book
      let invitationPage = CGRect(
        x: 0, y: 0, width: left, height: whole.height)
      let large =
        usesLargeType
        || (!titleFrame.isEmpty && !buttonsFrame.isEmpty && (!book || !recordFrame.isEmpty)
          && invitationTop(in: invitationPage, short: short, book: book, uprightFold: fold) == nil)
      ZStack {
        let page = welcomeBody(
          book: book, left: left, right: right, rightStart: rightStart,
          height: size.height, large: large, short: short, uprightFold: fold)
        page
          .allowsHitTesting(welcome.document == nil)
          .accessibilityHidden(welcome.document != nil)
          .environment(\.colorScheme, .dark)

        if !large && !clock.isPinned {
          WelcomeFrameLayer(clock: clock) { frame in
            if frame.m < 1 {
              openingPaper(size: size, frame: frame)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
        }
        if let document = welcome.document {
          LegalCard(document: document, book: book) {
            welcome.document = nil
            focusedLink = ConsentFocus(document: document)
          }
        }
      }
      .onChange(of: large, initial: true) { apply(.largeText, when: $1) }
      .marksPatternShown(
        when: large ? stillTitleBottom != nil && stillRecordHeight != nil : filmReady)
    }
    .background {
      Color(.welcomeFilmGround).ignoresSafeArea()
    }
    .onChange(of: reduceMotion, initial: true) { apply(.reduceMotion, when: $1) }
    .onChange(of: voiceOver, initial: true) { apply(.voiceOver, when: $1) }
    .onChange(of: inactive, initial: true) { apply(.background, when: $1) }
    .onAppear { refreshSystemReasons() }
    .task(id: clock.needsTicks && !inactive) {
      guard clock.needsTicks && !inactive else { return }
      await runClock()
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
      refreshSystemReasons()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
    ) { _ in
      refreshSystemReasons()
    }
    .onReceive(
      NotificationCenter.default.publisher(
        for: UIAccessibility.videoAutoplayStatusDidChangeNotification)
    ) { _ in
      refreshSystemReasons()
    }
    .animation(reduceMotion || clock.isPinned ? nil : .easeOut(duration: 0.21), value: showsToast)
  }

  private func apply(_ reason: WelcomeFilmClock.StopReason, when active: Bool) {
    if active { clock.stop(reason) } else { clock.resume(reason) }
  }

  private func refreshSystemReasons() {
    apply(.autoplayDisabled, when: !UIAccessibility.isVideoAutoplayEnabled)
    apply(.lowPower, when: ProcessInfo.processInfo.isLowPowerModeEnabled)
    let thermal = ProcessInfo.processInfo.thermalState
    apply(.thermal, when: thermal == .serious || thermal == .critical)
  }

  private func runClock() async {
    let link = WelcomeDisplayLink(clock: clock)
    defer {
      link.invalidate()
      clock.resetTimestamp()
    }
    // Suspension ties the display link to the active task without waking it on each frame.
    for await _ in link.lifetime {}
  }

  private func welcomeBody(
    book: Bool, left: CGFloat, right: CGFloat, rightStart: CGFloat, height: CGFloat,
    large: Bool, short: Bool, uprightFold: Bool
  ) -> some View {
    ZStack(alignment: .topLeading) {
      Color.paper.environment(\.colorScheme, .dark).ignoresSafeArea()
      if !large {
        GeometryReader { geometry in
          let media = geometry.frame(in: .global)
          if !titleFrame.isEmpty && !wordmarkFrame.isEmpty && !recordFrame.isEmpty
            && !buttonsFrame.isEmpty
          {
            let center = media.height / 2
            WelcomeFilmView(
              clock: clock,
              layout: WelcomeFilmLayout(
                titleTop: titleFrame.minY - media.minY,
                wordmarkTop: wordmarkFrame.minY - media.minY,
                titleBottom: titleFrame.maxY - media.minY,
                recordTop: recordFrame.minY - media.minY,
                recordBottom: recordFrame.maxY - recordOverhang(short: short) - media.minY,
                buttonsTop: sampleButtonTop - media.minY,
                fold: uprightFold
                  ? (center - AccountSpread.hingeWidth / 2)...(center + AccountSpread.hingeWidth / 2)
                  : nil,
                book: book),
              stillOnly: stillOnly, onUnavailable: { clock.filmAvailable = false },
              onReady: { filmReady = true })
          }
        }
        .frame(width: left)
        .ignoresSafeArea(edges: [.top, .bottom])
      }

      // Keep the moving layout's measurements available when reading mode takes over.
      if !usesLargeType {
        movingPage(height: height, book: book, short: short)
          .frame(width: right)
          .offset(x: rightStart)
          .opacity(large ? 0 : 1)
          .allowsHitTesting(!large)
          .accessibilityHidden(large)
        sampleOverlay(height: height, book: book, short: short, uprightFold: uprightFold)
          .frame(width: left)
          .opacity(large ? 0 : 1)
          .accessibilityHidden(large)
      }
      if large {
        if book, let image = WelcomeFilmAssets.still(Sample.morning.rawValue) {
          welcomeStill(image, item: .morning)
            .frame(width: left)
            .ignoresSafeArea(edges: [.top, .bottom])
            .accessibilityHidden(true)
        }
        readingPage(height: height, width: right, firstStillOnPage: !book)
          .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .global).minY
          } action: {
            stillPageTop = $0
          }
          .frame(width: right)
          .offset(x: rightStart)
      }
      if let notice = model.notice, showsToast, !large {
        AccountToast(notice: notice, close: model.dismissNotice)
          .frame(maxWidth: Tokens.Layout.controlMaxWidth)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, Tokens.Space.space2)
          .frame(width: right)
          .offset(x: rightStart)
      }
    }
  }

  private func movingPage(height: CGFloat, book: Bool, short: Bool) -> some View {
    FootedPage(column: Tokens.Layout.controlMaxWidth) {
      EmptyView()
    } nearby: {
      EmptyView()
    } actions: {
      SignInControls(model: model, welcome: true, openingClock: scheme == .light ? clock : nil)
        .onGeometryChange(for: CGRect.self) {
          $0.frame(in: .global)
        } action: {
          buttonsFrame = $0
        }
    } after: {
      if !model.showsRetry {
        consent
          .opacity(model.signingIn ? 0 : 1)
          .allowsHitTesting(!model.signingIn)
          .accessibilityHidden(model.signingIn)
      }
    }
    .background(alignment: .bottom) {
      if model.showsRetry {
        consent
          .frame(maxWidth: Tokens.Layout.controlMaxWidth)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            consentHeight = $0
          }
          .hidden()
          .accessibilityHidden(true)
      }
    }
    .overlay(alignment: .top) {
      ZStack(alignment: .top) {
        WelcomeFrameLayer(clock: clock) { frame in
          welcomeTitle(large: false, short: short)
            .onGeometryChange(for: CGRect.self) {
              $0.frame(in: .global)
            } action: {
              titleFrame = $0
            }
            .opacity(showsToast ? 0 : 1)
            .accessibilityHidden(showsToast)
            .offset(y: (1 - frame.g) * height * 0.42)
            .padding(.top, book ? Tokens.Space.space6 : Tokens.Space.space2)
        }
        if !model.signingIn
          && (clock.isPlaying || clock.canPlayByHand
            || (clock.isPinned && clock.filmAvailable))
        {
          GeometryReader { geometry in
            let page = geometry.frame(in: .global)
            if !wordmarkFrame.isEmpty && !buttonsFrame.isEmpty {
              playControl
                .position(
                  x: buttonsFrame.maxX - page.minX - 15,
                  y: wordmarkFrame.midY - page.minY
                )
                .opacity(showsToast ? 0 : 1)
                .allowsHitTesting(!showsToast)
                .accessibilityHidden(showsToast)
            }
          }
        }
      }
    }
  }

  private func readingPage(
    height: CGFloat, width: CGFloat, firstStillOnPage: Bool
  ) -> some View {
    let short = height <= 700
    let stillHeight: CGFloat = short ? 200 : 300
    let topInset = short ? Tokens.Space.space4 : 22
    return FootedPage(
      column: Tokens.Layout.controlMaxWidth, topNotice: readingNotice,
      closeNotice: model.dismissNotice, paddedTop: topInset
    ) {
      VStack(alignment: .leading, spacing: 30) {
        welcomeTitle(large: true)
          .frame(maxWidth: .infinity)
          .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .named(ReadingSpace.content)).maxY
          } action: {
            stillTitleBottom = $0
          }
        VStack(alignment: .leading, spacing: 36) {
          ForEach(Sample.allCases, id: \.self) { item in
            VStack(alignment: .leading, spacing: 18) {
              if item != .morning || firstStillOnPage,
                let image = WelcomeFilmAssets.still(item.rawValue)
              {
                Color.clear
                  .frame(
                    height: item == .morning
                      ? firstStillHeight(maximum: stillHeight, topInset: topInset) : stillHeight
                  )
                  .overlay {
                    welcomeStill(image, item: item).frame(width: width)
                  }
                  .accessibilityHidden(true)
              }
              sample(item, large: true, short: false)
                .onGeometryChange(for: CGFloat.self) {
                  $0.size.height
                } action: {
                  if item == .morning { stillRecordHeight = $0 }
                }
            }
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(.welcomeSampleSpoken))
        .accessibilityAddTraits(.isImage)
      }
      .coordinateSpace(.named(ReadingSpace.content))
    } nearby: {
      EmptyView()
    } actions: {
      SignInControls(model: model, welcome: true)
        .onGeometryChange(for: CGFloat.self) {
          $0.frame(in: .global).minY
        } action: {
          stillButtonsTop = $0
        }
    } after: {
      if !model.signingIn && !model.showsRetry { consent }
    }
  }

  private func welcomeStill(_ image: UIImage, item: Sample) -> some View {
    GeometryReader { geometry in
      let size = geometry.size
      let rect = WelcomeFilmLayout.coverRect(for: item.rawValue, in: size)
      Image(uiImage: image)
        .resizable()
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .clipped()
        .overlay(alignment: .bottom) {
          LinearGradient(
            stops: [
              .init(color: .clear, location: 0),
              .init(color: Color(.welcomeFilmGround).opacity(0.55), location: 0.55),
              .init(color: Color(.welcomeFilmGround), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
          )
          .frame(height: size.height * 0.3)
        }
    }
  }

  private nonisolated enum ReadingSpace: Hashable { case content }

  private func firstStillHeight(maximum: CGFloat, topInset: CGFloat) -> CGFloat {
    guard let stillPageTop, let stillTitleBottom, let stillRecordHeight, let stillButtonsTop else {
      return maximum
    }
    let titleBottom = stillPageTop + topInset + stillTitleBottom
    let room =
      stillButtonsTop - titleBottom - stillRecordHeight - 30 - 18 - Tokens.Space.space4
    return max(120, min(maximum, room))
  }

  private func welcomeTitle(large: Bool, short: Bool = false) -> some View {
    let symbol: CGFloat = large ? 46 : short ? 28 : 40
    let wordmark: CGFloat = large ? 25 : short ? 17 : 22
    return VStack(spacing: 0) {
      Image(.logoSymbol)
        .resizable().scaledToFit()
        .frame(width: symbol, height: symbol)
      Image(.logoWordmark)
        .resizable().scaledToFit()
        .frame(height: wordmark)
        .onGeometryChange(for: CGRect.self) {
          $0.frame(in: .global)
        } action: {
          if !large { wordmarkFrame = $0 }
        }
        .padding(.top, large ? 9 : short ? 5 : Tokens.Space.space2)
      Text(.tagline)
        .tracking(5)
        .textStyle(Tokens.Typography.caption, placeCap: 2)
        .padding(.leading, 5)
        .foregroundStyle(.inkSecondary)
        .padding(.top, large ? Tokens.Space.space3 : short ? Tokens.Space.space2 : 11)
    }
    .foregroundStyle(.gold)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(.welcomeTitle))
    .accessibilityAddTraits(.isHeader)
  }

  private func sampleOverlay(
    height: CGFloat, book: Bool, short: Bool, uprightFold: Bool
  ) -> some View {
    GeometryReader { geometry in
      let page = geometry.frame(in: .global)
      // The gap is measured to the record's letters, whose line box reaches under it.
      let gap = (book || !short ? Tokens.Space.space8 : 26) - recordOverhang(short: short)
      let bottom = book ? gap : max(0, page.maxY - sampleButtonTop + gap)
      let screen = accountWindow?.window?.bounds ?? page
      WelcomeFrameLayer(clock: clock) { frame in
        ZStack {
          ZStack {
            ForEach(Sample.allCases, id: \.self) { item in
              sample(item, large: false, short: short)
                .opacity(frame.records[item.rawValue])
            }
          }
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
          } action: {
            recordFrame = $0
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
          .padding(.bottom, bottom)
          let type = short ? Tokens.Typography.heading : Tokens.Typography.title
          let leading: CGFloat = short ? 28 : 34
          let size = type.size
          let top =
            invitationTop(
              in: screen, short: short, book: book, uprightFold: uprightFold) ?? page.midY
          Text(verbatim: invitationLines)
            .tracking(size * 0.14)
            .textStyle(type, placeCap: 1, leading: leading / size)
            .multilineTextAlignment(.center)
            .evenLeading(type.font, size: size, lineHeight: leading)
            .opacity(frame.invite * frame.inviteA)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .offset(x: size * 0.3, y: top - page.minY)
        }
      }
    }
    .foregroundStyle(.ink)
    .allowsHitTesting(false)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(.welcomeSampleSpoken))
    .accessibilityAddTraits(.isImage)
  }

  /// How far the box of the record's name reaches past the height counted for its letters.
  private func recordOverhang(short: Bool) -> CGFloat {
    short ? 26 - 19 : Tokens.Typography.title.lineHeight - Tokens.Typography.title.size
  }

  private func invitationTop(
    in screen: CGRect, short: Bool, book: Bool, uprightFold: Bool
  ) -> CGFloat? {
    let height: CGFloat = short ? 56 : 68
    let lower = book ? screen.minY + Tokens.Space.space6 : titleFrame.maxY + 30
    let upper = (book ? recordFrame.minY : sampleButtonTop) - Tokens.Space.space6 - height
    guard upper >= lower else { return nil }
    let center = screen.midY
    let top = min(max(center - height / 2, lower), upper)
    guard uprightFold else { return top }
    let above = center - AccountSpread.hingeWidth / 2 - Tokens.Space.space4 - height
    let below = center + AccountSpread.hingeWidth / 2 + Tokens.Space.space4
    if top > above && top < below {
      if above >= lower && (below > upper || top - above <= below - top) { return above }
      if below <= upper { return below }
      return nil
    }
    return top
  }

  private var invitationLines: String {
    var invitation = String(localized: .welcomeInvitation)
    if let punctuation = invitation.firstIndex(where: \.isPunctuation) {
      invitation.insert("\n", at: invitation.index(after: punctuation))
    }
    return invitation
  }

  private func sample(_ item: Sample, large: Bool, short: Bool) -> some View {
    let meta = large ? Tokens.Typography.subhead : Tokens.Typography.footnote
    return VStack(
      alignment: large ? .leading : .center, spacing: large ? Tokens.Space.space1 : short ? 1 : 2
    ) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: large ? 10 : 0) {
          Text(verbatim: item.day).monospacedDigit()
          Text(verbatim: item.time).monospacedDigit().padding(
            .leading, large ? 0 : Tokens.Space.space2)
          Text(item.place).padding(.leading, large ? 0 : Tokens.Space.space3)
        }
        VStack(alignment: .leading, spacing: Tokens.Space.space1) {
          Text(verbatim: item.day + " " + item.time).monospacedDigit()
          Text(item.place)
        }
      }
      .textStyle(meta, placeCap: large ? 2 : 1)
      .evenLeading(meta, placeCap: large ? 2 : 1)
      .foregroundStyle(large ? Color.inkSecondary : Color.ink.opacity(0.87))
      if short {
        Text(item.name)
          .font(FontRole.mincho.font(size: 19))
          .tracking(0.9)
          .lineHeight(.exact(points: 26))
          .evenLeading(.mincho, size: 19, lineHeight: 26)
      } else {
        Text(item.name)
          .tracking(large ? 0 : 0.9)
          .textStyle(Tokens.Typography.title, placeCap: large ? 2 : 1)
          .evenLeading(Tokens.Typography.title, placeCap: large ? 2 : 1)
      }
    }
  }

  private var consent: some View {
    ConsentText(
      focus: focusedLink, compact: !usesLargeType,
      onFocus: { event in
        if focusedLink?.event == event { focusedLink = nil }
      },
      open: { welcome.document = $0 }
    )
  }

  private var playControl: some View {
    Button {
      if clock.isPlaying { clock.stop(.manual) } else { clock.playByHand() }
    } label: {
      Image(systemName: clock.isPlaying || clock.isPinned ? "pause" : "play")
        .font(.system(size: 10))
        .frame(width: 30, height: 30)
        .background(Color(.welcomeFilmGround).opacity(0.35), in: .circle)
        .overlay { Circle().strokeBorder(.ink.opacity(0.5), lineWidth: Tokens.Line.hairline) }
        .frame(width: 44, height: 44)
        .contentShape(.rect)
    }
    .foregroundStyle(.ink)
    .buttonStyle(.plain)
    .accessibilityLabel(
      Text(clock.isPlaying || clock.isPinned ? .welcomePauseSample : .welcomePlaySample))
  }

  private func openingPaper(size: CGSize, frame: WelcomeFrame) -> some View {
    LaunchScreen()
      .environment(\.colorScheme, scheme)
      .mask(alignment: .top) {
        Rectangle().frame(height: size.height * (1 - frame.m))
      }
      .opacity(1 - frame.g)
  }

  private enum Sample: Int, CaseIterable {
    case morning, noon, night
    var day: String { self == .night ? "12/22" : "12/21" }
    var time: String {
      switch self {
      case .morning: "8:20"
      case .noon: "13:10"
      case .night: "19:30"
      }
    }
    var place: LocalizedStringResource {
      switch self {
      case .morning: .welcomeSampleMorningPlace
      case .noon: .welcomeSampleNoonPlace
      case .night: .welcomeSampleNightPlace
      }
    }
    var name: LocalizedStringResource {
      switch self {
      case .morning: .welcomeSampleMorningName
      case .noon: .welcomeSampleNoonName
      case .night: .welcomeSampleNightName
      }
    }
  }
}

struct WelcomeFrameLayer<Content: View>: View {
  let clock: WelcomeFilmClock
  @ViewBuilder var content: (WelcomeFrame) -> Content

  var body: some View { content(clock.frame) }
}

@MainActor
private final class WelcomeDisplayLink {
  private let clock: WelcomeFilmClock
  let lifetime: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation
  private var link: CADisplayLink?

  init(clock: WelcomeFilmClock) {
    self.clock = clock
    (lifetime, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    let link = CADisplayLink(target: self, selector: #selector(tick))
    self.link = link
    link.add(to: .main, forMode: .common)
  }

  @objc private func tick(_ sender: CADisplayLink) {
    clock.tick(at: sender.timestamp)
  }

  func invalidate() {
    link?.invalidate()
    link = nil
    continuation.finish()
  }
}
