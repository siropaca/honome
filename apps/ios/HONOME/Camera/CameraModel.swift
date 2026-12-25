@preconcurrency import AVFoundation
import CoreImage
import HONOMECamera
import Observation
import UIKit
import os

/// Drives the finder and hands each untouched original to its owner.
@MainActor @Observable
final class CameraModel {
  enum Phase: Equatable {
    case loading, ready, interrupted, denied, full, failed, taking, protecting, protectionFailed,
      finished
  }

  private(set) var phase: Phase = .loading
  private(set) var flashAvailable = false
  var flash = false
  private(set) var magnification: CGFloat = 1
  private(set) var maximumMagnification: CGFloat = 1
  private(set) var previewAngle: CGFloat = 0
  private(set) var still: CIImage?
  private(set) var frozen = false
  private(set) var sourceIsFixed: Bool
  private(set) var frames: CameraFrames?
  private weak var displayLayer: CALayer?
  private var rotation: AVCaptureDevice.RotationCoordinator?
  private var observation: NSKeyValueObservation?
  private var session: CameraSession?
  private var original: CapturedPhoto?
  private var active = false
  private var starting = false
  private var needsRebuild = false
  private var generation = 0
  private let protector: any CaptureProtecting
  private let checkCapacity: @Sendable () async -> Bool
  private let fixed: CapturedPhoto?
  private let physicalWide: Bool
  private let balanced: Bool
  private var posture: CameraLayout.Posture = .phone
  private(set) var shotPosture: CameraLayout.Posture?
  private let shutterPressed: (ShutterStamp) -> Void
  private let shotFailed: () -> Void
  private let protected: (CapturedPhoto) -> Void
  #if INTERNAL
    private let log = Logger(subsystem: "HONOME", category: "Camera")
    private let clock = ContinuousClock()
    private var openedAt: ContinuousClock.Instant?
    private var pressedAt: ContinuousClock.Instant?
    private var staticFrameLogged = false
  #endif

  /// Connects a camera to the caller's capacity, protection and capture lifecycle.
  init(
    protector: any CaptureProtecting,
    fixed: CapturedPhoto? = nil,
    physicalWide: Bool = false, balanced: Bool = false,
    checkCapacity: @escaping @Sendable () async -> Bool = { await CameraCapacity.hasSpace() },
    shutterPressed: @escaping (ShutterStamp) -> Void = { _ in },
    shotFailed: @escaping () -> Void = {},
    protected: @escaping (CapturedPhoto) -> Void = { _ in }
  ) {
    self.protector = protector
    self.fixed = fixed
    self.physicalWide = physicalWide
    self.balanced = balanced
    self.checkCapacity = checkCapacity
    self.shutterPressed = shutterPressed
    self.shotFailed = shotFailed
    self.protected = protected
    sourceIsFixed = fixed != nil
    if let fixed {
      still = CIImage(data: fixed.bytes, options: [.applyOrientationProperty: true])
      flashAvailable = true
    }
  }

  /// Stops video offscreen or in the background, and resumes only the live finder.
  func setActive(_ active: Bool) {
    self.active = active
    if active {
      #if INTERNAL
        openedAt = clock.now
      #endif
      if !frozen { start() }
    } else {
      generation += 1
      starting = false
      session?.stop()
      if !frozen { phase = .loading }
    }
  }

  /// Uses the layer's screen orientation to interpret the native sensor frames.
  func attachLayer(_ layer: CALayer) {
    displayLayer = layer
    if let device = rotation?.device { trackRotation(device) }
  }

  /// Records the posture at the shutter so later display changes can fit the frozen composition.
  func updatePosture(_ posture: CameraLayout.Posture) { self.posture = posture }

  /// Reports when the first correctly configured frame is ready to draw.
  func didDrawFrame() {
    if phase == .loading && active && !starting {
      phase = .ready
      #if INTERNAL
        if let openedAt { log.notice("ready_ms=\(self.milliseconds(since: openedAt))") }
      #endif
    }
    #if INTERNAL
      if frozen && !staticFrameLogged, let pressedAt {
        staticFrameLogged = true
        log.notice("shutter_to_static_ms=\(self.milliseconds(since: pressedAt))")
      }
    #endif
  }

  /// Switches flash for the next still, without turning on a torch.
  func toggleFlash() { if flashAvailable { flash.toggle() } }

  /// Sets a pinch or accessibility zoom relative to the physical wide baseline.
  func setMagnification(_ value: CGFloat) {
    guard phase == .ready else { return }
    magnification = min(maximumMagnification, max(1, value))
    session?.zoom(magnification)
  }

  /// Freezes the view and captures one still, then offers the original for protection.
  func take() {
    guard phase == .ready, active else { return }
    let stamp = ShutterStamp()
    let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 0
    let useFlash = flash
    let requestGeneration = generation
    phase = .taking
    #if INTERNAL
      pressedAt = clock.now
      staticFrameLogged = false
    #endif
    frames?.freeze()
    shotPosture = posture
    frozen = true
    shutterPressed(stamp)
    Task {
      let hasSpace = await checkCapacity()
      guard generation == requestGeneration else {
        shotFailed()
        captureFailed()
        return
      }
      guard hasSpace else {
        shotFailed()
        frozen = false
        shotPosture = nil
        phase = .full
        session?.stop()
        return
      }
      do {
        let shot: CapturedPhoto
        if let fixed {
          shot = CapturedPhoto(
            bytes: fixed.bytes, uniqueID: fixed.uniqueID, stamp: stamp, format: fixed.format,
            dimensions: fixed.dimensions, rotationAngle: 0)
        } else if let session {
          shot = try await session.take(stamp: stamp, rotation: angle, flash: useFlash)
        } else {
          throw CameraSession.Failure.unavailable
        }
        original = shot
        #if INTERNAL
          if let pressedAt {
            log.notice(
              "shutter_to_file_ms=\(self.milliseconds(since: pressedAt)) rotation=\(shot.rotationAngle) width=\(shot.dimensions.width) height=\(shot.dimensions.height) bytes=\(shot.bytes.count) codec=\(shot.format.rawValue, privacy: .public) exif=\(shot.exifOrientation ?? 0) flash_requested=\(useFlash)"
            )
          }
        #endif
        await passToProtection(shot)
        still = CIImage(data: shot.bytes, options: [.applyOrientationProperty: true])
      } catch {
        shotFailed()
        captureFailed()
      }
    }
  }

  /// Retries a failed protection with the same original, or retries opening the camera.
  func retry() {
    if phase == .protectionFailed, let original {
      phase = .protecting
      Task { await passToProtection(original) }
    } else if !frozen {
      start()
    }
  }

  /// Starts a new finder after the owner has handled the previous capture.
  func retake() {
    guard phase == .finished else { return }
    original = nil
    if fixed == nil { still = nil }
    frozen = false
    shotPosture = nil
    phase = .loading
    #if INTERNAL
      openedAt = clock.now
    #endif
    start()
  }

  /// Returns the angle frozen when the screen captured the last live frame.
  var imageAngle: CGFloat { still != nil ? 0 : previewAngle }

  /// Returns to the finder on a failed shot, preserving an interruption if still active.
  private func captureFailed() {
    frozen = false
    shotPosture = nil
    phase = active ? .failed : .loading
    if active { start() }
  }

  /// Calls the durable-protection boundary exactly once per attempt.
  private func passToProtection(_ photo: CapturedPhoto) async {
    phase = .protecting
    do {
      try await protector.protect(photo)
      phase = .finished
      protected(photo)
      #if INTERNAL
        if let pressedAt { log.notice("shutter_to_sink_ms=\(self.milliseconds(since: pressedAt))") }
      #endif
    } catch {
      phase = .protectionFailed
    }
  }

  /// Requests permission and checks space concurrently, then starts or reuses the session.
  private func start() {
    guard active, !frozen, !starting else { return }
    starting = true
    phase = .loading
    generation += 1
    let current = generation
    let capacity = checkCapacity
    Task { [self] in
      async let hasSpace = capacity()
      let allowed: Bool
      if sourceIsFixed {
        allowed = true
      } else if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
        allowed = await AVCaptureDevice.requestAccess(for: .video)
      } else {
        allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
      }
      let enough = await hasSpace
      guard current == generation else { return }
      defer { if generation == current { starting = false } }
      guard allowed else {
        phase = .denied
        return
      }
      guard enough else {
        phase = .full
        return
      }
      if sourceIsFixed { return }
      let worker =
        session
        ?? CameraSession(physicalWide: physicalWide, balanced: balanced) { [weak self] event in
          Task { @MainActor [weak self] in self?.receive(event) }
        }
      session = worker
      frames = worker.frames
      let rebuilding = needsRebuild
      if rebuilding { magnification = 1 }
      do {
        let device = try await worker.start(rebuild: rebuilding)
        guard current == generation else { return }
        needsRebuild = false
        trackRotation(device)
        flashAvailable = device.hasFlash
        let configuration = await worker.configuration()
        guard current == generation else { return }
        maximumMagnification = configuration.maximum
        #if INTERNAL
          log.notice("\(configuration.diagnostic, privacy: .public)")
        #endif
      } catch CameraSession.Failure.interrupted {
        if current == generation { phase = .interrupted }
      } catch {
        if current == generation { phase = .failed }
      }
    }
  }

  /// Tracks the preview angle independently from the angle applied to the captured file.
  private func trackRotation(_ device: AVCaptureDevice) {
    let coordinator = AVCaptureDevice.RotationCoordinator(
      device: device, previewLayer: displayLayer)
    rotation = coordinator
    previewAngle = coordinator.videoRotationAngleForHorizonLevelPreview
    observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) {
      [weak self] _, change in
      guard let angle = change.newValue else { return }
      Task { @MainActor in if self?.frozen == false { self?.previewAngle = angle } }
    }
  }

  /// Responds to AVFoundation events without clearing a pending or protected original.
  private func receive(_ event: CameraSession.Event) {
    if case .reset = event { needsRebuild = true }
    guard !frozen, active else { return }
    switch event {
    case .interrupted:
      generation += 1
      starting = false
      phase = .interrupted
    case .interruptionEnded, .reset:
      generation += 1
      starting = false
      start()
    case .failed:
      generation += 1
      starting = false
      phase = .failed
    }
  }

  #if INTERNAL
    /// Converts a monotonic duration into milliseconds for local measurement.
    private func milliseconds(since start: ContinuousClock.Instant) -> Double {
      let time = start.duration(to: clock.now).components
      return Double(time.seconds) * 1_000 + Double(time.attoseconds) / 1e15
    }

    /// Logs pose and frame changes without emitting any personal content or coordinates.
    func logLayout(_ layout: CameraLayout, size: CGSize) {
      log.notice(
        "posture=\(String(describing: layout.posture), privacy: .public) screen=\(size.width)x\(size.height) frame=\(String(describing: layout.frame), privacy: .public) preview_rotation=\(self.previewAngle)"
      )
    }
  #endif
}

/// Reads storage off the main actor; the protection owner can first free regenerable thumbnails.
enum CameraCapacity {
  /// Checks the operating system's capacity for important local writes.
  static func hasSpace(recentLargest: Int64? = nil) async -> Bool {
    await Task.detached {
      let folder = URL.libraryDirectory
      let important = try? folder.resourceValues(forKeys: [
        .volumeAvailableCapacityForImportantUsageKey
      ])
      .volumeAvailableCapacityForImportantUsage
      let available =
        important
        ?? (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        .volumeAvailableCapacity).map(Int64.init)
      return CameraPolicy.hasCapacity(available, recentLargest: recentLargest)
    }.value
  }
}
