import AVFoundation
import Foundation

@MainActor
final class WelcomeFilmPlayer {
  let layer: AVPlayerLayer
  private let player: AVPlayer
  private var readiness: NSKeyValueObservation?
  private var status: NSKeyValueObservation?
  private var preparation: Task<Void, Never>?
  private(set) var segment: WelcomeFilmMedia.Segment?
  private var preparedAt: CMTime?
  private var requestedAt: CMTime?
  private var playing = false
  private(set) var hasFrame = false
  var onChange: () -> Void = {}
  var onFailure: () -> Void = {}

  init(url: URL) {
    let item = AVPlayerItem(url: url)
    player = AVPlayer(playerItem: item)
    player.automaticallyWaitsToMinimizeStalling = false
    player.preventsDisplaySleepDuringVideoPlayback = false
    player.isMuted = true
    player.allowsExternalPlayback = false
    layer = AVPlayerLayer(player: player)
    layer.videoGravity = .resize
    readiness = layer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] _, _ in
      Task { @MainActor in self?.onChange() }
    }
    status = item.observe(\.status, options: [.new]) { [weak self] _, change in
      guard change.newValue == .failed else { return }
      Task { @MainActor in self?.onFailure() }
    }
  }

  var isShowingFrame: Bool {
    preparation == nil && layer.isReadyForDisplay && (playing || preparedAt != nil)
  }

  func update(card: Int, source: Double?, playing shouldPlay: Bool) {
    let change = segment?.card != card
    if change {
      clear()
      segment = WelcomeFilmMedia.segments.first { $0.card == card }
      if let segment {
        player.currentItem?.forwardPlaybackEndTime = CMTime(
          value: Int64(segment.firstFrame + segment.frames), timescale: WelcomeFilmMedia.fps)
      }
    }
    guard let segment else { return }
    let seconds = source.map(segment.movieTime(for:)) ?? segment.repeatStart
    let fps = WelcomeFilmMedia.fps
    let sample = CMTime(value: Int64(floor(seconds * Double(fps) + 1e-6)), timescale: fps)
    let time = CMTime(seconds: seconds, preferredTimescale: 60_000)
    if !shouldPlay {
      let wasPlaying = playing
      if wasPlaying {
        player.pause()
        playing = false
        preparedAt = nil
      }
      if requestedAt != sample || wasPlaying {
        prepare(at: sample)
      }
      return
    }
    guard preparation == nil else { return }
    guard let preparedAt else {
      prepare(at: sample)
      return
    }
    if !playing {
      // A preroll at the head is sufficient for an on-time dissolve. Seek when joining
      // elsewhere (for example, when the view has been rebuilt on a different window).
      if abs((preparedAt - time).seconds) > 0.10 {
        prepare(at: sample)
      } else {
        let host = CMClockGetTime(CMClockGetHostTimeClock())
        player.setRate(1, time: time, atHostTime: host)
        playing = true
      }
    } else if abs((player.currentTime() - time).seconds) > 0.10 {
      // Recover when the display link or decoder missed more than a few frames.
      player.pause()
      playing = false
      prepare(at: sample)
    }
  }

  private func prepare(at time: CMTime, retrying: Bool = false) {
    preparation?.cancel()
    player.currentItem?.cancelPendingSeeks()
    player.cancelPendingPrerolls()
    requestedAt = time
    preparedAt = nil
    preparation = Task { @MainActor [weak self] in
      guard let self else { return }
      let deadline = ContinuousClock.now + .seconds(3)
      while !Task.isCancelled, self.player.status == .unknown, ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(10))
      }
      guard !Task.isCancelled else { return }
      guard self.player.status == .readyToPlay else {
        self.preparation = nil
        self.onFailure()
        return
      }
      let sought = await self.player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
      guard !Task.isCancelled else { return }
      // Preroll also prepares pinned frames whose rate will stay zero.
      let primed = sought ? await self.player.preroll(atRate: 1) : false
      guard !Task.isCancelled else { return }
      self.preparation = nil
      guard primed else {
        if !retrying, self.player.currentItem?.status != .failed {
          // An interrupted seek or preroll can succeed after the player settles.
          self.prepare(at: time, retrying: true)
        } else {
          self.onFailure()
        }
        return
      }
      self.preparedAt = time
      self.hasFrame = true
      self.onChange()
    }
  }

  func clear() {
    guard segment != nil else { return }
    preparation?.cancel()
    preparation = nil
    player.pause()
    player.currentItem?.cancelPendingSeeks()
    player.cancelPendingPrerolls()
    segment = nil
    hasFrame = false
    preparedAt = nil
    requestedAt = nil
    playing = false
  }
}
