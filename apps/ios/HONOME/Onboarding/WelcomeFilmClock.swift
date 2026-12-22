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

  private var playback: WelcomePlayback
  var filmAvailable = WelcomeFilmAssets.movie != nil {
    didSet { if !filmAvailable { stop(.noFilm) } }
  }

  init(initiallyStopped: Set<StopReason> = []) {
    playback = WelcomePlayback(
      initiallyStopped: WelcomeFilmAssets.movie != nil
        ? initiallyStopped : initiallyStopped.union([.noFilm]))
  }

  private init(pinned time: Double) {
    playback = WelcomePlayback(pinned: time)
  }

  static func pinned(at time: Double) -> WelcomeFilmClock { .init(pinned: time) }
  var frame: WelcomeFrame {
    if !isPinned && !filmAvailable {
      return welcomeFrame(Self.tableTime, pausedAt: Self.tableTime)
    }
    return playback.frame
  }
  var time: Double { playback.time }
  var stopReasons: Set<StopReason> { playback.reasons }
  var isPlaying: Bool { playback.isPlaying }
  var isPinned: Bool { playback.fixed }
  var canPlayByHand: Bool { playback.canPlayByHand }

  func stop(_ reason: StopReason) { playback.stop(reason) }
  func resume(_ reason: StopReason) { playback.resume(reason) }
  func playByHand() { playback.playByHand() }
  func tick(at timestamp: CFTimeInterval) {
    if playback.needsTicks { playback.tick(at: timestamp) }
  }
}
