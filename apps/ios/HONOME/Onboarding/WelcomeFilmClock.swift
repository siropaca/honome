import HONOMEDesign
import Observation
import QuartzCore

@MainActor @Observable
final class WelcomeFilmClock: WelcomeFilmTiming {
  typealias StopReason = WelcomePlayback.Reason

  private static let tableTime =
    WelcomeFilm.order.prefix { $0 != WelcomeFilm.tableCard }.reduce(WelcomeFilm.firstEnd) {
      $0 + WelcomeFilm.moments[$1].length
    } + WelcomeFilm.quietTable.length / 2

  @ObservationIgnored private var playback: WelcomePlayback
  var filmAvailable = WelcomeFilmAssets.movie != nil {
    didSet { if !filmAvailable { stop(.noFilm) } }
  }

  init(initiallyStopped: Set<StopReason> = []) {
    playback = WelcomePlayback(
      initiallyStopped: WelcomeFilmAssets.movie != nil
        ? initiallyStopped : initiallyStopped.union([.noFilm]))
    frame = playback.frame
    refresh()
  }

  private init(pinned time: Double) {
    playback = WelcomePlayback(pinned: time)
    frame = playback.frame
    refresh()
  }

  static func pinned(at time: Double) -> WelcomeFilmClock { .init(pinned: time) }
  private(set) var frame: WelcomeFrame
  private(set) var stopReasons: Set<StopReason> = []
  private(set) var isPlaying = false
  private(set) var canPlayByHand = false
  private(set) var needsTicks = false
  var isPinned: Bool { playback.fixed }

  func stop(_ reason: StopReason) {
    playback.stop(reason)
    refresh()
  }

  func resume(_ reason: StopReason) {
    playback.resume(reason)
    refresh()
  }

  func playByHand() {
    playback.playByHand()
    refresh()
  }

  func tick(at timestamp: CFTimeInterval) {
    guard needsTicks else { return }
    playback.tick(at: timestamp)
    refresh()
  }

  func resetTimestamp() { playback.resetTimestamp() }

  private func refresh() {
    if stopReasons != playback.reasons { stopReasons = playback.reasons }
    if isPlaying != playback.isPlaying { isPlaying = playback.isPlaying }
    if canPlayByHand != playback.canPlayByHand { canPlayByHand = playback.canPlayByHand }
    if needsTicks != playback.needsTicks { needsTicks = playback.needsTicks }
    frame =
      !isPinned && !filmAvailable
      ? welcomeFrame(Self.tableTime, pausedAt: Self.tableTime) : playback.frame
  }
}
