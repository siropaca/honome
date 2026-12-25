#if INTERNAL
  import HONOMECamera
  import HONOMELocation
  import Observation
  import SwiftUI

  /// Exercises the real permission and measurement path in the isolated camera.
  @Observable
  final class DeveloperCameraLocation {
    private let enabled: Bool
    private let driver: DeviceLocationDriver?
    private var tracker: LocationTracker?
    private(set) var status: LocationStatus?
    private var activeID: UUID?

    /// Keeps ordinary simulator camera runs deterministic, enabling Core Location on request.
    init(enabled: Bool) {
      self.enabled = enabled
      driver = enabled ? DeviceLocationDriver() : nil
      if let driver {
        let tracker = LocationTracker(
          driver: driver, resolver: FixedRegionResolver(),
          onState: { [weak self] id, state in
            if self?.activeID == id { self?.status = state }
          },
          onCheckpoint: { _, _ in })
        self.tracker = tracker
        driver.attach(tracker)
      }
    }

    /// Records shutter time before starting the hardware capture.
    func shutter(_ stamp: ShutterStamp) {
      guard enabled else { return }
      let id = UUID()
      activeID = id
      tracker?.shutter(id: id, at: stamp.date)
    }

    /// Lets the camera's foreground state drive pre-shot and pending measurements.
    func activate(_ phase: ScenePhase) {
      if phase == .active { driver?.publishAuthorization() }
      tracker?.setForeground(phase == .active)
    }

    /// Prompts only when the captured image has reached the development preview.
    func show(_ phase: CameraModel.Phase) {
      tracker?.setCameraOpen(phase == .ready || phase == .taking)
      if phase == .loading, activeID != nil { cancel() }
      if phase == .finished, let activeID { tracker?.preview(id: activeID) }
    }

    /// Drops measurements and region results when the current shot is discarded.
    func cancel() {
      if let activeID { tracker?.cancel(id: activeID) }
      activeID = nil
      status = nil
    }

    /// Releases the development camera's foreground tracking on dismissal.
    func close() {
      cancel()
      tracker?.setCameraOpen(false)
      tracker?.setForeground(false)
    }
  }
#endif
