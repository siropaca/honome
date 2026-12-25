@preconcurrency import AVFoundation
import CoreImage
import HONOMECamera
import ImageIO
import os

/// Holds one unrotated frame. Once frozen, incoming frames cannot change the shutter image.
nonisolated final class CameraFrames: @unchecked Sendable {
  private struct State {
    var image: CIImage?
    var frozen = false
  }
  private let state = OSAllocatedUnfairLock(initialState: State())

  /// Returns the current frame without retaining a history of pixel buffers.
  var latest: CIImage? { state.withLock { $0.image } }

  /// Replaces the current frame while the finder is live.
  func offer(_ image: CIImage) {
    state.withLock { if !$0.frozen { $0.image = image } }
  }

  /// Pins the frame displayed at shutter time even when the camera is still delivering buffers.
  func freeze() {
    state.withLock { $0.frozen = true }
  }

  /// Clears stale frames before starting or rebuilding the session.
  func reset() {
    state.withLock { $0 = State() }
  }
}

/// Owns configuration and capture state on one queue. AVFoundation delegate results cross
/// back onto that queue before they can modify the session.
nonisolated final class CameraSession: NSObject, @unchecked Sendable {
  enum Failure: Error { case unavailable, interrupted, noDimensions, noData }
  enum Event: Sendable { case interrupted, interruptionEnded, reset, failed }

  let frames = CameraFrames()
  private let queue = DispatchQueue(label: "camera.session")  // check-literals: allow Queue ID
  private let frameQueue = DispatchQueue(label: "camera.frames")  // check-literals: allow Queue ID
  private let session = AVCaptureSession()
  private let photo = AVCapturePhotoOutput()
  private let video = AVCaptureVideoDataOutput()
  private let event: @Sendable (Event) -> Void
  private let physicalWide: Bool
  private let quality: AVCapturePhotoOutput.QualityPrioritization
  private var observers: [NSObjectProtocol] = []
  private var device: AVCaptureDevice?
  private var baseZoom: CGFloat = 1
  private var zoomLimit: CGFloat = 1
  private var capture: PhotoRequest?
  private var configured = false

  /// Attaches interruption observers for this session only.
  init(physicalWide: Bool, balanced: Bool, event: @escaping @Sendable (Event) -> Void) {
    self.event = event
    self.physicalWide = physicalWide
    quality = balanced ? .balanced : .quality
    super.init()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil
      ) {
        _ in event(.interrupted)
      },
      center.addObserver(
        forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil
      ) {
        _ in event(.interruptionEnded)
      },
      center.addObserver(
        forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
      ) {
        notification in
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
        event(error?.code == .mediaServicesWereReset ? .reset : .failed)
      },
    ]
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  /// Starts a configured session off the main thread and returns the camera for rotation tracking.
  func start(rebuild: Bool) async throws -> AVCaptureDevice {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        do {
          if rebuild { self.clearConfiguration() }
          if !self.configured { try self.configure() }
          guard let device = self.device else { throw Failure.unavailable }
          self.frameQueue.sync { self.frames.reset() }
          if !self.session.isRunning {
            self.photo.isZeroShutterLagEnabled = self.photo.isZeroShutterLagSupported
            self.session.startRunning()
          }
          guard self.session.isRunning, !self.session.isInterrupted else {
            throw Failure.interrupted
          }
          continuation.resume(returning: device)
        } catch {
          continuation.resume(throwing: error)
        }
      }
    }
  }

  /// Stops capture delivery. An in-flight photograph finishes through its normal delegate.
  func stop() {
    queue.async {
      if self.session.isRunning { self.session.stopRunning() }
    }
  }

  /// Applies the zoom and restores automatic virtual-lens switching when supported.
  func zoom(_ magnification: CGFloat) {
    queue.async {
      guard let device = self.device else { return }
      do {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = CameraPolicy.zoom(
          magnification: magnification, base: self.baseZoom, maximum: self.zoomLimit)
      } catch {
        self.event(.failed)
      }
    }
  }

  /// Reads configured magnification and focus metrics on the session queue.
  func configuration() async -> (maximum: CGFloat, diagnostic: String) {
    await withCheckedContinuation { continuation in
      queue.async {
        let device = self.device
        let lenses = device.map { $0.isVirtualDevice ? $0.constituentDevices : [$0] } ?? []
        let focus = lenses.map { "\($0.deviceType.rawValue)=\($0.minimumFocusDistance)" }
        let field = device?.activeFormat.videoFieldOfView ?? 0
        let lens = device?.deviceType.rawValue ?? ""
        let diagnostic =
          "lens=\(lens) base=\(self.baseZoom) fieldOfView=\(field) "
          + "focusMM=\(focus) quality=\(self.quality.rawValue)"
        continuation.resume(
          returning: (
            self.zoomLimit / self.baseZoom,
            diagnostic
          ))
      }
    }
  }

  /// Starts one still capture and associates its original with AVFoundation's unique request ID.
  func take(stamp: ShutterStamp, rotation: CGFloat, flash: Bool) async throws -> CapturedPhoto {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        guard self.capture == nil, self.session.isRunning, !self.session.isInterrupted,
          let connection = self.photo.connection(with: .video)
        else {
          continuation.resume(throwing: Failure.interrupted)
          return
        }
        let heic = self.photo.availablePhotoCodecTypes.contains(.hevc)
        let settings = AVCapturePhotoSettings(format: [
          AVVideoCodecKey: heic ? AVVideoCodecType.hevc : .jpeg
        ])
        settings.maxPhotoDimensions = self.photo.maxPhotoDimensions
        settings.photoQualityPrioritization = self.quality
        if flash && self.photo.supportedFlashModes.contains(.on)
          && self.device?.isFlashAvailable == true
        {
          settings.flashMode = .on
        }
        if connection.isVideoRotationAngleSupported(rotation) {
          connection.videoRotationAngle = rotation
        }
        let request = PhotoRequest(
          id: settings.uniqueID, stamp: stamp, rotation: Double(connection.videoRotationAngle),
          format: heic ? .heic : .jpeg
        ) { result in
          self.queue.async {
            self.capture = nil
            continuation.resume(with: result)
            if case .success = result, self.session.isRunning { self.session.stopRunning() }
          }
        }
        self.capture = request
        self.photo.capturePhoto(with: settings, delegate: request)
      }
    }
  }

  /// Removes disconnected inputs and outputs so media services can be recreated.
  private func clearConfiguration() {
    if session.isRunning { session.stopRunning() }
    session.beginConfiguration()
    for input in session.inputs { session.removeInput(input) }
    for output in session.outputs { session.removeOutput(output) }
    session.commitConfiguration()
    device = nil
    configured = false
  }

  /// Configures the full-field photo preset with video and still output only.
  private func configure() throws {
    let selected = try selectDevice()
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    session.sessionPreset = .photo
    let input = try AVCaptureDeviceInput(device: selected.device)
    guard session.canAddInput(input) else { throw Failure.unavailable }
    session.addInput(input)
    do {
      try configureOutputs()
      let device = selected.device
      try device.lockForConfiguration()
      defer { device.unlockForConfiguration() }
      if device.isFocusModeSupported(.continuousAutoFocus) {
        device.focusMode = .continuousAutoFocus
      }
      if device.isExposureModeSupported(.continuousAutoExposure) {
        device.exposureMode = .continuousAutoExposure
      }
      if device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
        device.setPrimaryConstituentDeviceSwitchingBehavior(
          .auto, restrictedSwitchingBehaviorConditions: [])
      }
      baseZoom = selected.zoom
      zoomLimit = min(device.maxAvailableVideoZoomFactor, baseZoom * 6)
      device.videoZoomFactor = baseZoom
      if let connection = video.connection(with: .video) {
        if connection.isVideoStabilizationSupported {
          connection.preferredVideoStabilizationMode = .off
        }
        if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        if connection.isVideoMirroringSupported {
          connection.automaticallyAdjustsVideoMirroring = false
          connection.isVideoMirrored = false
        }
      }
      let supported = device.activeFormat.supportedMaxPhotoDimensions.map {
        CameraPolicy.Dimensions(width: Int($0.width), height: Int($0.height))
      }
      guard let size = CameraPolicy.dimensions(from: supported) else { throw Failure.noDimensions }
      photo.maxPhotoDimensions = CMVideoDimensions(
        width: Int32(size.width), height: Int32(size.height))
      photo.maxPhotoQualityPrioritization = quality
      self.device = device
      configured = true
    } catch {
      for output in session.outputs { session.removeOutput(output) }
      session.removeInput(input)
      throw error
    }
  }

  /// Uses a low-latency preview buffer while keeping the latest image only.
  private func configureOutputs() throws {
    guard session.canAddOutput(photo) else { throw Failure.unavailable }
    session.addOutput(photo)
    guard session.canAddOutput(video) else { throw Failure.unavailable }
    video.alwaysDiscardsLateVideoFrames = true
    video.setSampleBufferDelegate(self, queue: frameQueue)
    session.addOutput(video)
  }

  /// Prefers the virtual wide baseline so the system can focus closer using macro if available.
  private func selectDevice() throws -> (device: AVCaptureDevice, zoom: CGFloat) {
    let virtualTypes: [AVCaptureDevice.DeviceType] =
      physicalWide ? [] : [.builtInTripleCamera, .builtInDualWideCamera]
    for type in virtualTypes {
      guard let device = AVCaptureDevice.default(type, for: .video, position: .back) else {
        continue
      }
      let ordered = device.constituentDevices.map(\.deviceType)
      guard
        let zoom = CameraPolicy.standardZoom(
          ultraWideThenWide: ordered.prefix(2).elementsEqual([
            .builtInUltraWideCamera, .builtInWideAngleCamera,
          ]),
          switches: device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) },
          range: device.minAvailableVideoZoomFactor...device.maxAvailableVideoZoomFactor)
      else { break }
      return (device, zoom)
    }
    guard let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    else {
      throw Failure.unavailable
    }
    return (wide, 1)
  }
}

extension CameraSession: AVCaptureVideoDataOutputSampleBufferDelegate {
  /// Keeps an unrotated frame for the renderer, outside the session queue.
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pixels = sampleBuffer.imageBuffer else { return }
    frames.offer(CIImage(cvPixelBuffer: pixels))
  }
}

/// Links processing and completion back to the request without re-encoding the original.
nonisolated private final class PhotoRequest: NSObject, AVCapturePhotoCaptureDelegate,
  @unchecked Sendable
{
  private let id: Int64
  private let stamp: ShutterStamp
  private let rotation: Double
  private let format: CapturedPhoto.Format
  private let completion: @Sendable (Result<CapturedPhoto, any Error>) -> Void
  private let result = OSAllocatedUnfairLock(initialState: Result<CapturedPhoto, any Error>?.none)

  /// Retains shot metadata until the matching delegate callbacks arrive.
  init(
    id: Int64, stamp: ShutterStamp, rotation: Double, format: CapturedPhoto.Format,
    completion: @escaping @Sendable (Result<CapturedPhoto, any Error>) -> Void
  ) {
    self.id = id
    self.stamp = stamp
    self.rotation = rotation
    self.format = format
    self.completion = completion
  }

  /// Collects the original file representation and the AVFoundation-reported pixel dimensions.
  func photoOutput(
    _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
    error: (any Error)?
  ) {
    guard photo.resolvedSettings.uniqueID == id else { return }
    result.withLock { stored in
      if let error {
        stored = .failure(error)
        return
      }
      guard let bytes = photo.fileDataRepresentation() else {
        stored = .failure(CameraSession.Failure.noData)
        return
      }
      let size = photo.resolvedSettings.photoDimensions
      let exifOrientation = photo.metadata[kCGImagePropertyOrientation as String] as? Int
      stored = .success(
        CapturedPhoto(
          bytes: bytes, uniqueID: id, stamp: stamp, format: format,
          dimensions: .init(width: Int(size.width), height: Int(size.height)),
          rotationAngle: rotation, exifOrientation: exifOrientation))
    }
  }

  /// Resolves the request exactly once after output has completed.
  func photoOutput(
    _ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings,
    error: (any Error)?
  ) {
    guard settings.uniqueID == id else { return }
    let stored = result.withLock { $0 }
    completion(stored ?? .failure(error ?? CameraSession.Failure.noData))
  }
}
