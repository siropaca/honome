import Foundation

#if os(iOS)
  import HONOMEDesign
#endif

/// The same timeline is used to bake source positions and to address the baked movie.
enum WelcomeFilmMedia {
  static let fps: Int32 = 60
  static let width = 720
  static let height = 1280
  static let movie = "welcome-cards"
  /// The movie's very first frame, shown while the movie is being read.
  static let start = "welcome-start"
  static let focus = [
    CGPoint(x: 0.52, y: 0.4),
    CGPoint(x: 0.55, y: 0.37),
    CGPoint(x: 0.62, y: 0.4),
  ]

  static let segments: [Segment] = {
    var firstFrame = 0
    let order = [0] + WelcomeFilm.order.filter { $0 != 0 }
    var start = 0.0
    var result: [Segment] = []
    for (index, card) in order.enumerated() {
      let duration =
        card == 0
        ? WelcomeFilm.firstEnd
        : card == WelcomeFilm.tableCard
          ? WelcomeFilm.quietTable.length
          : WelcomeFilm.moments[card].length
      defer { start += duration }
      guard card != WelcomeFilm.tableCard else { continue }
      let next = order[(index + 1) % order.count]
      let tail =
        next == WelcomeFilm.tableCard ? WelcomeFilm.dissolve.table : WelcomeFilm.dissolve.moment
      let frames = Int(((duration + tail) * Double(fps)).rounded())
      result.append(Segment(card: card, start: start, firstFrame: firstFrame, frames: frames))
      firstFrame += frames
    }
    return result
  }()

  static func still(_ card: Int) -> String {
    let name = card == WelcomeFilm.tableCard ? "table" : WelcomeFilm.moments[card].words
    return "welcome-\(name)"
  }

  static func next(after card: Int) -> Int {
    guard let index = WelcomeFilm.order.firstIndex(of: card) else { return WelcomeFilm.order[0] }
    return WelcomeFilm.order[(index + 1) % WelcomeFilm.order.count]
  }

  struct Segment {
    let card: Int
    let firstFrame: Int
    let frames: Int
    private let sourceTimes: [Double]

    init(card: Int, start: Double, firstFrame: Int, frames: Int) {
      self.card = card
      self.firstFrame = firstFrame
      self.frames = frames
      sourceTimes = (0..<frames).map { frame in
        welcomeFrame(start + Double(frame) / Double(fps) + 1e-9).cards[card].film
      }
    }

    var repeatStart: Double {
      firstSecond + (card == 0 ? WelcomeFilm.firstEnd - WelcomeFilm.moments[0].length : 0)
    }

    var firstSecond: Double { Double(firstFrame) / Double(fps) }

    func source(at frame: Int) -> Double {
      sourceTimes[frame]
    }

    /// Invert the sampled source positions. Interpolation lets continuous playback stay at 1×.
    func movieTime(for sourceTime: Double) -> Double {
      var low = 0
      var high = frames - 1
      while high - low > 1 {
        let middle = (low + high) / 2
        if source(at: middle) <= sourceTime { low = middle } else { high = middle }
      }
      let before = source(at: low)
      let fraction = min(max((sourceTime - before) / (source(at: high) - before), 0), 1)
      return (Double(firstFrame + low) + fraction) / Double(fps)
    }
  }
}
