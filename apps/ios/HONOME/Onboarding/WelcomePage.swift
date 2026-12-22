import HONOMEDesign
import SwiftUI

struct WelcomePage: View {
  let model: AppModel
  @Bindable var welcome: WelcomeModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scene
  @Environment(\.colorScheme) private var scheme
  @State private var focusedLink: ConsentFocus?
  @State private var signInFooterHeight: CGFloat?

  private var clock: WelcomeFilmClock { welcome.clock }
  private var showsToast: Bool {
    model.notice != nil && welcome.document == nil && !model.signingIn
  }
  private var dark: Bool { scheme == .dark }

  var body: some View {
    AccountPages { book, size in
      let large = textSize.isAccessibilitySize || (!book && size.height < 430)
      let left = book ? size.width / 2 : size.width
      let right = book ? size.width - left : size.width
      ZStack {
        let page = welcomeBody(
          book: book, left: left, right: right, height: size.height, large: large)
        page
          .allowsHitTesting(welcome.document == nil)
          .accessibilityHidden(welcome.document != nil)
          .environment(\.colorScheme, .dark)

        if scheme == .light, clock.frame.m < 1, !large, !clock.isPinned {
          openingPaper(size: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        if let document = welcome.document {
          LegalCard(document: document, book: book) {
            welcome.document = nil
            focusedLink = ConsentFocus(document: document)
          }
        }
      }
      .onChange(of: large, initial: true) { apply(.largeText, when: $1) }
    }
    .background {
      Color.paper.environment(\.colorScheme, .dark).ignoresSafeArea()
    }
    .onChange(of: reduceMotion, initial: true) { apply(.reduceMotion, when: $1) }
    .onChange(of: voiceOver, initial: true) { apply(.voiceOver, when: $1) }
    .onChange(of: scene, initial: true) { apply(.background, when: $1 == .background) }
    .task {
      refreshSystemReasons()
      guard !clock.isPinned else { return }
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
    defer { link.invalidate() }
    // The display link owns frame timing; the task owns its lifetime.
    for await _ in link.lifetime { if Task.isCancelled { return } }
  }

  private func welcomeBody(
    book: Bool, left: CGFloat, right: CGFloat, height: CGFloat, large: Bool
  ) -> some View {
    ZStack(alignment: .topLeading) {
      Color.paper.ignoresSafeArea()
      WelcomeFilmView(clock: clock)
        .frame(width: left)
        .ignoresSafeArea(edges: [.top, .bottom])
        .opacity(large && !book ? 0 : 1)

      if large {
        readingPage(height: height)
          .frame(width: right)
          .offset(x: book ? left : 0)
      } else {
        movingPage(height: height, showSample: !book)
          .frame(width: right)
          .offset(x: book ? left : 0)
        if book { sampleOverlay(height: height, book: true).frame(width: left) }
      }
      if let notice = model.notice, showsToast, !large {
        AccountToast(notice: notice, close: model.dismissNotice)
          .frame(maxWidth: 440)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, 5)
          .frame(width: right)
          .offset(x: book ? left : 0)
      }
    }
    .clipped()
  }

  private func movingPage(height: CGFloat, showSample: Bool) -> some View {
    FootedPage(
      column: 490, spacing: 12, afterSpacing: 18, paddedTop: 0, paddedBottom: 40,
      footerHeightChanged: { height in
        if !model.signingIn && !model.showsRetry { signInFooterHeight = height }
      }
    ) {
      Color.clear.frame(height: 0).accessibilityHidden(true)
    } nearby: {
      EmptyView()
    } actions: {
      SignInControls(model: model, welcome: true, appleOutline: dark ? 0 : 1 - clock.frame.m)
    } after: {
      if !model.signingIn && !model.showsRetry { consent }
    }
    .background {
      if showSample { sampleOverlay(height: height, book: false) }
    }
    .overlay(alignment: .top) {
      if !showsToast {
        welcomeTitle(large: false)
          .offset(y: (1 - clock.frame.g) * height * 0.42)
          .padding(.top, 12)
      }
      if !model.signingIn && (clock.isPlaying || clock.canPlayByHand || clock.isPinned) {
        playControl
          .frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.trailing, Tokens.Layout.screenMargin)
          .padding(.top, 44)
          .opacity(showsToast ? 0 : 1)
          .allowsHitTesting(!showsToast)
          .accessibilityHidden(showsToast)
      }
    }
  }

  private func readingPage(height: CGFloat) -> some View {
    FootedPage(column: 520, paddedTop: 12) {
      if let notice = model.notice, showsToast {
        AccountToast(notice: notice, close: model.dismissNotice)
      }
      welcomeTitle(large: true)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 14)
      VStack(alignment: .leading, spacing: 26) {
        ForEach(Sample.allCases, id: \.self) { item in
          VStack(alignment: .leading, spacing: 9) {
            Rectangle()
              .fill(.surface)
              .frame(height: min(170, max(72, height * 0.17)))
              .accessibilityHidden(true)
            sample(item, large: true)
          }
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(.welcomeSampleSpoken))
      .accessibilityAddTraits(.isImage)
    } nearby: {
      if textSize.isAccessibilitySize && model.signingIn {
        SignInControls(model: model, welcome: true)
      }
    } actions: {
      if !textSize.isAccessibilitySize || !model.signingIn {
        SignInControls(model: model, welcome: true)
      }
    } after: {
      if !model.signingIn && !model.showsRetry { consent }
    }
  }

  private func welcomeTitle(large: Bool) -> some View {
    VStack(spacing: large ? 13 : 8) {
      Image(.logoSymbol)
        .resizable().scaledToFit()
        .frame(width: large ? 46 : 37, height: large ? 46 : 37)
      Image(.logoWordmark)
        .resizable().scaledToFit()
        .frame(height: large ? 29 : 22)
      Text(.tagline)
        .font(.system(size: large ? 22 : 13))
        .tracking(large ? 8 : 5)
        .foregroundStyle(.inkSecondary)
    }
    .foregroundStyle(.gold)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(.welcomeTitle))
    .accessibilityAddTraits(.isHeader)
  }

  private func sampleOverlay(height: CGFloat, book: Bool) -> some View {
    let bottom = book ? 36 : max(215, (signInFooterHeight ?? 208) + 7)
    return ZStack {
      ForEach(Sample.allCases, id: \.self) { item in
        sample(item, large: false)
          .opacity(clock.frame.records[item.rawValue])
          .frame(maxHeight: .infinity, alignment: .bottom)
          .padding(.bottom, bottom)
      }
      Text(verbatim: invitationLines)
        .textStyle(Tokens.Typography.titleLarge)
        .tracking(2.8)
        .multilineTextAlignment(.center)
        .opacity(clock.frame.invite * clock.frame.inviteA)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: -height * 0.02)
    }
    .foregroundStyle(.ink)
    .allowsHitTesting(false)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(.welcomeSampleSpoken))
    .accessibilityAddTraits(.isImage)
  }

  private var invitationLines: String {
    var invitation = String(localized: .welcomeInvitation)
    if let punctuation = invitation.firstIndex(where: \.isPunctuation) {
      invitation.insert("\n", at: invitation.index(after: punctuation))
    }
    return invitation
  }

  private func sample(_ item: Sample, large: Bool) -> some View {
    VStack(alignment: large ? .leading : .center, spacing: large ? 10 : 5) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 7) {
          Text(verbatim: item.when)
          Text(item.place)
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: item.when)
          Text(item.place)
        }
      }
      .font(large ? .subheadline : .caption)
      .foregroundStyle(.inkSecondary)
      Text(item.name)
        .textStyle(large ? Tokens.Typography.titleLarge : Tokens.Typography.title)
    }
  }

  private var consent: some View {
    ConsentText(focus: focusedLink) { welcome.document = $0 }
  }

  private var playControl: some View {
    Button {
      if clock.isPlaying { clock.stop(.manual) } else { clock.playByHand() }
    } label: {
      Image(systemName: clock.isPlaying || clock.isPinned ? "pause" : "play")
        .font(.system(size: 12))
        .frame(width: 34, height: 34)
        .background(.surface.opacity(0.8), in: .circle)
        .overlay { Circle().strokeBorder(.ink.opacity(0.23), lineWidth: 0.5) }
        .contentShape(.circle.inset(by: -5))
    }
    .foregroundStyle(.ink)
    .buttonStyle(.plain)
    .accessibilityLabel(
      Text(clock.isPlaying || clock.isPinned ? .welcomePauseSample : .welcomePlaySample))
  }

  private func openingPaper(size: CGSize) -> some View {
    LaunchScreen()
      .environment(\.colorScheme, scheme)
      .mask(alignment: .top) {
        Rectangle().frame(height: size.height * (1 - clock.frame.m))
      }
      .opacity(1 - clock.frame.g)
  }

  private enum Sample: Int, CaseIterable {
    case morning, noon, night
    var when: String {
      switch self {
      case .morning: "12/21 8:20"
      case .noon: "12/21 13:10"
      case .night: "12/22 19:30"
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
    continuation.yield(())
  }

  func invalidate() {
    link?.invalidate()
    link = nil
    continuation.finish()
  }
}
