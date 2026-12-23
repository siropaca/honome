import AVFoundation
import HONOMEDesign
import SwiftUI

/// The screen's display-link clock evaluates welcomeFrame, including rest and resume pins.
/// A pinned pattern supplies its requested frame with each card's plays flag cleared.
@MainActor
protocol WelcomeFilmTiming: AnyObject {
  var frame: WelcomeFrame { get }
  var filmAvailable: Bool { get }
}

struct WelcomeFilmView: View {
  let clock: any WelcomeFilmTiming
  let layout: WelcomeFilmLayout
  var stillOnly = false
  var onUnavailable: () -> Void = {}
  var onReady: () -> Void = {}

  var body: some View {
    WelcomeFilmSurface(
      frame: clock.frame, useMovie: clock.filmAvailable && !stillOnly, layout: layout,
      onUnavailable: onUnavailable, onReady: onReady
    )
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

enum WelcomeFilmAssets {
  static let movie = Bundle.main.url(
    forResource: WelcomeFilmMedia.movie, withExtension: "mp4", subdirectory: "Film")

  static let start = image(WelcomeFilmMedia.start)
  private static let stills = (0...WelcomeFilm.tableCard).map { image(WelcomeFilmMedia.still($0)) }

  static func still(_ card: Int) -> UIImage? { stills[card] }

  private static func image(_ name: String) -> UIImage? {
    Bundle.main.url(forResource: name, withExtension: "heic", subdirectory: "Film")
      .flatMap { UIImage(contentsOfFile: $0.path) }
  }
}

private struct WelcomeFilmSurface: UIViewRepresentable {
  let frame: WelcomeFrame
  let useMovie: Bool
  let layout: WelcomeFilmLayout
  let onUnavailable: () -> Void
  let onReady: () -> Void

  func makeUIView(context: Context) -> WelcomeFilmSurfaceView {
    WelcomeFilmSurfaceView(movie: WelcomeFilmAssets.movie)
  }

  func updateUIView(_ view: WelcomeFilmSurfaceView, context: Context) {
    view.onUnavailable = onUnavailable
    view.onReady = onReady
    view.geometry = layout
    view.layoutIfNeeded()
    view.show(frame, useMovie: useMovie)
  }

  static func dismantleUIView(_ view: WelcomeFilmSurfaceView, coordinator: ()) {
    view.close()
  }
}

@MainActor
final class WelcomeFilmSurfaceView: UIView {
  private let ground = UIColor(resource: .welcomeFilmGround)
  private let cards: [WelcomeFilmCardLayer]
  private let titleShade = CAGradientLayer()
  private let footShade = CAGradientLayer()
  private let movieURL: URL?
  private var slots: [WelcomeFilmPlayer] = []
  private var request: (frame: WelcomeFrame, useMovie: Bool)?
  private var failed = false
  private var reportedReady = false
  var geometry: WelcomeFilmLayout? {
    didSet { if oldValue != geometry { setNeedsLayout() } }
  }
  var onUnavailable: () -> Void = {}
  var onReady: () -> Void = {}

  init(movie: URL?) {
    cards = (0...WelcomeFilm.tableCard).map {
      WelcomeFilmCardLayer(
        still: WelcomeFilmAssets.still($0),
        start: $0 == WelcomeFilmMedia.segments[0].card ? WelcomeFilmAssets.start : nil)
    }
    movieURL = movie
    super.init(frame: .zero)
    backgroundColor = ground
    clipsToBounds = true
    for card in cards { layer.addSublayer(card.layer) }
    layer.addSublayer(titleShade)
    layer.addSublayer(footShade)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func show(_ frame: WelcomeFrame, useMovie: Bool) {
    if !useMovie {
      for slot in slots { slot.clear() }
      slots.removeAll()
    } else if slots.isEmpty, !failed, let movieURL {
      slots = [WelcomeFilmPlayer(url: movieURL), WelcomeFilmPlayer(url: movieURL)]
      for slot in slots {
        slot.onChange = { [weak self] in self?.refresh() }
        slot.onFailure = { [weak self] in self?.fail() }
      }
    }
    request = (frame, useMovie)
    refresh()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let layout = geometry else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for index in cards.indices {
      let placement = layout.placement(for: index, in: bounds.size)
      cards[index].place(placement.rect, top: placement.top, bottom: placement.bottom)
    }
    let shadow = layout.shadows(in: bounds.height)
    shade(titleShade, with: shadow.title)
    shade(footShade, with: shadow.foot)
    CATransaction.commit()
  }

  private func shade(_ layer: CAGradientLayer, with stops: [(CGFloat, CGFloat)]) {
    layer.frame = bounds
    layer.zPosition = 20
    layer.isHidden = stops.isEmpty
    guard let first = stops.first, bounds.height > 0 else { return }
    var samples = [first]
    var last = first.0
    for ((start, a), (end, b)) in zip(stops, stops.dropFirst()) where end > last {
      let count = max(1, Int(ceil((end - start) / 12)))
      for index in 1...count {
        let t = CGFloat(index) / CGFloat(count)
        let y = start + (end - start) * t
        guard y > last else { continue }
        last = y
        samples.append((y, a + (b - a) * (1 - cos(.pi * t)) / 2))
      }
    }
    layer.colors = samples.map { ground.withAlphaComponent($0.1).cgColor }
    layer.locations = samples.map { NSNumber(value: min(max($0.0 / bounds.height, 0), 1)) }
  }

  private func refresh() {
    guard let request else { return }
    let frame = request.frame
    let movie = request.useMovie && !failed && !slots.isEmpty
    // Reserve both visible cards before selecting a spare for preroll. Their z-order can change.
    let visible = frame.cards.indices.filter { frame.cards[$0].a > 0 }
    let moving = visible.filter { $0 != WelcomeFilm.tableCard }
    var wanted = movie ? moving : []
    if movie, frame.cards.contains(where: \.plays) || visible.contains(WelcomeFilm.tableCard) {
      if let current = visible.min(by: { frame.cards[$0].z < frame.cards[$1].z }) {
        let upcoming = WelcomeFilmMedia.next(after: current)
        if upcoming != WelcomeFilm.tableCard && !wanted.contains(upcoming)
          && wanted.count < slots.count
        {
          wanted.append(upcoming)
        }
      }
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for slot in slots where !wanted.contains(slot.segment?.card ?? -1) {
      slot.clear()
    }
    // While the movie is read, its first card waits on the movie's own first frame, so the film
    // does not jump back when it starts.
    let first = WelcomeFilmMedia.segments[0]
    let opening = first.source(at: 0)
    let moment = WelcomeFilm.moments[first.card].moment
    cards[first.card].waitAtStart(
      movie && frame.cards[first.card].film < (opening + moment) / 2)
    var ready = true
    for card in frame.cards.indices {
      let layer = cards[card]
      let state = frame.cards[card]
      layer.layer.opacity = Float(state.a)
      layer.layer.zPosition = CGFloat(state.z)
      if !moving.contains(card) || !movie {
        layer.show(nil)
      }
    }
    for card in wanted {
      guard
        let slot = slots.first(where: { $0.segment?.card == card })
          ?? slots.first(where: { $0.segment == nil })
      else { continue }
      let visible = moving.contains(card)
      let state = frame.cards[card]
      slot.update(card: card, source: visible ? state.film : nil, playing: visible && state.plays)
      if visible {
        cards[card].show(slot.layer)
        slot.layer.opacity = slot.hasFrame ? 1 : 0
        ready = ready && slot.isShowingFrame
      }
    }
    CATransaction.commit()
    if request.useMovie && slots.isEmpty && !failed { fail() }
    if ready && !reportedReady {
      reportedReady = true
      Task { @MainActor [weak self] in
        guard let self, self.reportedReady else { return }
        self.onReady()
      }
    } else if !ready {
      reportedReady = false
    }
  }

  private func fail() {
    guard !failed else { return }
    failed = true
    Task { @MainActor [weak self] in
      self?.onUnavailable()
      self?.refresh()
    }
  }

  func close() {
    request = nil
    for slot in slots { slot.clear() }
  }
}

private final class WelcomeFilmCardLayer {
  let layer = CALayer()
  private let still = CALayer()
  private let feather = CAGradientLayer()
  private let moment: CGImage?
  private let start: CGImage?
  private var waitsAtStart = false
  private weak var playerLayer: AVPlayerLayer?

  init(still image: UIImage?, start: UIImage?) {
    moment = image?.cgImage
    self.start = start?.cgImage
    still.contents = moment
    layer.addSublayer(still)
  }

  func waitAtStart(_ waits: Bool) {
    guard waitsAtStart != waits else { return }
    waitsAtStart = waits
    still.contents = waits ? start ?? moment : moment
  }

  func place(_ rect: CGRect, top: CGFloat, bottom: CGFloat) {
    layer.frame = rect
    still.frame = layer.bounds
    playerLayer?.frame = layer.bounds
    guard top > 0 || bottom > 0, rect.height > 0 else {
      layer.mask = nil
      return
    }
    feather.frame = layer.bounds
    let stops: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
    feather.colors = (stops + stops.reversed()).map {
      UIColor.black.withAlphaComponent((1 - cos(.pi * $0)) / 2).cgColor
    }
    feather.locations = (stops.map { top * $0 } + stops.map { rect.height - bottom * (1 - $0) })
      .map { NSNumber(value: $0 / rect.height) }
    layer.mask = feather
  }

  func show(_ player: AVPlayerLayer?) {
    guard playerLayer !== player else { return }
    if playerLayer?.superlayer === layer { playerLayer?.removeFromSuperlayer() }
    playerLayer = player
    if let player {
      player.frame = layer.bounds
      layer.addSublayer(player)
    }
  }
}
