@preconcurrency import AVFoundation
import CoreImage
import HONOMECamera
import ImageIO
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
  private var session: (any CameraSessionDriving)?
  private var original: CapturedPhoto?
  private var shutterAllowed = true
  private var captureWaiters: [CheckedContinuation<Void, Never>] = []
  private var active = false
  private var starting = false
  private var needsRebuild = false
  private var generation = 0
  private let protector: any CaptureProtecting
  private let checkCapacity: @Sendable () async -> Bool
  private let fixed: CapturedPhoto?
  private let authorization: @MainActor () async -> Bool
  private let makeSession:
    (@escaping @MainActor @Sendable (CameraSession.Event) -> Void) -> any CameraSessionDriving
  private let extendExecution:
    @MainActor (@escaping @MainActor @Sendable () -> Void) -> (@MainActor () -> Void)
  private var execution: (id: UUID, end: @MainActor () -> Void)?
  private var requestID: UUID?
  private var interrupted = false
  private var previewPixels = 1024
  private var posture: CameraLayout.Posture = .phone
  private(set) var shotPosture: CameraLayout.Posture?
  private let shutterPressed: (ShutterStamp) -> Void
  private let shotFailed: () -> Void
  private let protectionFailed: () -> Void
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
    authorization: (@MainActor () async -> Bool)? = nil,
    makeSession: (
      (@escaping @MainActor @Sendable (CameraSession.Event) -> Void) -> any CameraSessionDriving
    )? = nil,
    extendExecution:
      @escaping @MainActor (@escaping @MainActor @Sendable () -> Void) -> (@MainActor () -> Void) =
      CameraModel
      .backgroundExecution,
    permissionAnswered: @escaping (Bool) -> Void = { _ in },
    shutterPressed: @escaping (ShutterStamp) -> Void = { _ in },
    shotFailed: @escaping () -> Void = {},
    protectionFailed: @escaping () -> Void = {},
    protected: @escaping (CapturedPhoto) -> Void = { _ in }
  ) {
    self.protector = protector
    self.fixed = fixed
    self.authorization =
      authorization ?? {
        await Self.requestAuthorization(answered: permissionAnswered)
      }
    self.makeSession =
      makeSession ?? { handler in
        CameraSession(physicalWide: physicalWide, balanced: balanced) { event in
          Task { @MainActor in handler(event) }
        }
      }
    self.extendExecution = extendExecution
    self.checkCapacity = checkCapacity
    self.shutterPressed = shutterPressed
    self.shotFailed = shotFailed
    self.protectionFailed = protectionFailed
    self.protected = protected
    sourceIsFixed = fixed != nil
    flashAvailable = fixed != nil
  }

  /// Suspends interaction during inactivity, stopping video only offscreen or in the background.
  func setActive(_ active: Bool, keepRunning: Bool = false) {
    self.active = active
    if active {
      #if INTERNAL
        openedAt = clock.now
      #endif
      if !frozen { start() }
    } else {
      generation += 1
      starting = false
      if !keepRunning && phase != .taking && phase != .protecting {
        session?.stop()
        if !frozen { phase = .loading }
      }
    }
  }

  /// Whether either shutter control may send a request.
  var canShoot: Bool { shutterAllowed && active && phase == .ready }
  var hasOutstandingCapture: Bool { phase == .taking || phase == .protecting }

  /// Disables both shutter inputs immediately when closing.
  func allowShutter(_ allowed: Bool) { shutterAllowed = allowed }

  /// Waits for the outstanding original without interrupting AVFoundation or storage.
  func finishOutstandingCapture() async {
    allowShutter(false)
    guard hasOutstandingCapture else { return }
    await withCheckedContinuation { captureWaiters.append($0) }
  }

  /// Unblocks all callers waiting to replace the current camera or flow.
  private func releaseCaptureWaiters() {
    let waiters = captureWaiters
    captureWaiters.removeAll()
    for waiter in waiters { waiter.resume() }
  }

  /// Sets the once-per-photo decode size from the actual drawable.
  func updatePreviewSize(_ size: CGSize) {
    previewPixels = max(1, Int(max(size.width, size.height).rounded(.up)))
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

  /// Freezes the view and enqueues the shutter using the capacity check that enabled it.
  func take() {
    guard canShoot else { return }
    let stamp = ShutterStamp()
    let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 0
    let id = UUID()
    requestID = id
    phase = .taking
    #if INTERNAL
      pressedAt = clock.now
      staticFrameLogged = false
    #endif
    frames?.freeze()
    shotPosture = posture
    frozen = true
    beginExecution()
    if let fixed {
      let shot = CapturedPhoto(
        bytes: fixed.bytes, uniqueID: fixed.uniqueID, stamp: stamp, format: fixed.format,
        dimensions: fixed.dimensions, rotationAngle: 0)
      Task { complete(id, with: .success(shot)) }
    } else if let session {
      session.take(stamp: stamp, rotation: angle, flash: flash) { [self] result in
        complete(id, with: result)
      }
    } else {
      Task { complete(id, with: .failure(CameraSession.Failure.unavailable)) }
    }
    shutterPressed(stamp)
  }

  /// Accepts just the current request, independently of changes to the camera's visibility.
  private func complete(_ id: UUID, with result: Result<CapturedPhoto, any Error>) {
    guard requestID == id, phase == .taking else { return }
    switch result {
    case .success(let shot):
      original = shot
      session?.stop()
      phase = .protecting
      if !sourceIsFixed { decodePreview(shot, for: id) }
      #if INTERNAL
        if let pressedAt {
          log.notice(
            "shutter_to_file_ms=\(self.milliseconds(since: pressedAt)) rotation=\(shot.rotationAngle) width=\(shot.dimensions.width) height=\(shot.dimensions.height) bytes=\(shot.bytes.count) codec=\(shot.format.rawValue, privacy: .public) exif=\(shot.exifOrientation ?? 0) flash_requested=\(self.flash)"
          )
        }
      #endif
      Task { await passToProtection(shot) }
    case .failure:
      releaseExecution()
      requestID = nil
      if !active { session?.stop() }
      shotFailed()
      captureFailed()
      releaseCaptureWaiters()
    }
  }

  /// Decodes a bounded, oriented thumbnail once without delaying original protection.
  private func decodePreview(_ photo: CapturedPhoto, for id: UUID) {
    let pixels = previewPixels
    let decoded = Task.detached(priority: .userInitiated) {
      CameraModel.decode(photo.bytes, maximum: pixels)
    }
    Task { [weak self] in
      let image = await decoded.value
      guard let self, requestID == id, let image else { return }
      still = CIImage(cgImage: image)
    }
  }

  /// Makes one display-sized image with EXIF orientation baked in.
  private nonisolated static func decode(_ bytes: Data, maximum: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maximum,
      ] as CFDictionary)
  }

  /// Keeps time to receive and protect the original when the app leaves the foreground.
  private func beginExecution() {
    let id = UUID()
    let end = extendExecution { [weak self] in
      guard let self, self.execution?.id == id else { return }
      if self.phase == .taking { self.session?.abortCapture(.timedOut) }
      self.releaseExecution()
    }
    execution = (id, end)
  }

  /// Releases the matching system assertion exactly once.
  private func releaseExecution() {
    let end = execution?.end
    execution = nil
    end?()
  }

  /// Starts an OS assertion before enqueuing the shutter.
  private static func backgroundExecution(
    _ expire: @escaping @MainActor @Sendable () -> Void
  ) -> @MainActor () -> Void {
    let id = UIApplication.shared.beginBackgroundTask {
      MainActor.assumeIsolated { expire() }
    }
    return {
      if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
    }
  }

  /// Retries a failed protection with the same original, or retries opening the camera.
  func retry() {
    if phase == .protectionFailed, let original {
      phase = .protecting
      beginExecution()
      Task { await passToProtection(original) }
    } else if !frozen {
      start()
    }
  }

  /// Starts a new finder after the owner has handled the previous capture.
  func retake() {
    guard phase == .finished else { return }
    original = nil
    requestID = nil
    if fixed == nil { still = nil }
    frozen = false
    shotPosture = nil
    phase = .loading
    #if INTERNAL
      openedAt = clock.now
    #endif
    start()
  }

  /// Displays a recovered draft already decoded off the main actor.
  func showRecoveredRecord(_ image: CGImage) {
    still = CIImage(cgImage: image)
    frozen = true
    phase = .finished
  }

  #if INTERNAL
    /// Applies a fixed frame without starting the camera or asking for permission.
    func showRecordPattern(_ image: CGImage?, phase: Phase, frozen: Bool) {
      still = image.map { CIImage(cgImage: $0) }
      self.phase = phase
      self.frozen = frozen
      flashAvailable = !frozen && phase != .denied && phase != .full
      active = true
    }
  #endif

  /// Restarts a record camera after its previous draft has been discarded.
  func retakeRecord() {
    if phase == .protectionFailed { phase = .finished }
    retake()
  }

  /// Returns the angle frozen when the screen captured the last live frame.
  var imageAngle: CGFloat { still != nil ? 0 : previewAngle }

  /// Returns to the finder on a failed shot, preserving an interruption if still active.
  private func captureFailed() {
    frozen = false
    shotPosture = nil
    phase = interrupted ? .interrupted : active ? .failed : .loading
    if active && !interrupted { start() }
  }

  /// Calls the durable-protection boundary exactly once per attempt.
  private func passToProtection(_ photo: CapturedPhoto) async {
    phase = .protecting
    defer { releaseCaptureWaiters() }
    do {
      try await protector.protect(photo)
      original = nil
      releaseExecution()
      phase = .finished
      protected(photo)
      #if INTERNAL
        if let pressedAt { log.notice("shutter_to_sink_ms=\(self.milliseconds(since: pressedAt))") }
      #endif
    } catch {
      releaseExecution()
      phase = .protectionFailed
      protectionFailed()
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
      let allowed = sourceIsFixed ? true : await authorization()
      let enough = await hasSpace
      guard current == generation else { return }
      defer { if generation == current { starting = false } }
      guard allowed else {
        session?.stop()
        phase = .denied
        return
      }
      guard enough else {
        session?.stop()
        phase = .full
        return
      }
      if let fixed {
        if still == nil {
          let maximum = max(fixed.dimensions.width, fixed.dimensions.height)
          let image = await Task.detached { CameraModel.decode(fixed.bytes, maximum: maximum) }
            .value
          guard current == generation else { return }
          guard let image else {
            phase = .failed
            return
          }
          still = CIImage(cgImage: image)
        }
        return
      }
      let worker = session ?? makeSession { [weak self] event in self?.receive(event) }
      session = worker
      frames = worker.frames
      let rebuilding = needsRebuild
      if rebuilding { magnification = 1 }
      do {
        let device = try await worker.start(rebuild: rebuilding)
        guard current == generation else { return }
        needsRebuild = false
        if let device { trackRotation(device) }
        flashAvailable = device?.hasFlash == true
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

  /// Requests access only when the OS has no camera authorization decision.
  private static func requestAuthorization(answered: (Bool) -> Void) async -> Bool {
    let status = AVCaptureDevice.authorizationStatus(for: .video)
    if status == .notDetermined {
      let allowed = await AVCaptureDevice.requestAccess(for: .video)
      answered(allowed)
      return allowed
    }
    return status == .authorized
  }

  /// Responds to AVFoundation events without clearing a protected original.
  private func receive(_ event: CameraSession.Event) {
    switch event {
    case .interrupted: interrupted = true
    case .interruptionEnded: interrupted = false
    case .reset:
      interrupted = false
      needsRebuild = true
      if phase == .taking {
        session?.abortCapture(.reset)
        return
      }
    case .failed: break
    }
    guard !frozen, active else { return }
    generation += 1
    starting = false
    switch event {
    case .interrupted: phase = .interrupted
    case .interruptionEnded, .reset: start()
    case .failed: phase = .failed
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

/// The gesture shares one directional test for tracking and completion.
enum CameraPull {
  /// A short motion follows the finger only when it is predominantly downward.
  static func isDownward(_ translation: CGSize) -> Bool {
    translation.height > 8 && translation.height > 1.5 * abs(translation.width)
  }

  /// Retakes only after crossing the full vertical threshold.
  static func completes(_ translation: CGSize) -> Bool {
    translation.height > 100 && isDownward(translation)
  }
}
