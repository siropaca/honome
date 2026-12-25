#if os(iOS)
  import CoreLocation

  /// Adapts the iOS foreground location manager to the shared measurement window tracker.
  @MainActor
  public final class DeviceLocationDriver: NSObject, LocationDriving,
    @preconcurrency CLLocationManagerDelegate
  {
    private let manager = CLLocationManager()
    private weak var tracker: LocationTracker?
    private let onPermissionAnswer: (CLAuthorizationStatus, Bool) -> Void
    private var asked = false

    /// Creates the lazily activated foreground manager.
    public init(onPermissionAnswer: @escaping (CLAuthorizationStatus, Bool) -> Void = { _, _ in }) {
      self.onPermissionAnswer = onPermissionAnswer
      super.init()
      manager.delegate = self
      manager.allowsBackgroundLocationUpdates = false
    }

    /// Connects the authorization and measurement callbacks to the capture flow.
    public func attach(_ tracker: LocationTracker) {
      self.tracker = tracker
      publishAuthorization()
    }

    /// Re-reads permission when returning from system settings.
    public func publishAuthorization() {
      let state: LocationAuthorization
      switch manager.authorizationStatus {
      case .authorizedWhenInUse, .authorizedAlways: state = .allowed
      case .restricted, .denied: state = .denied
      case .notDetermined: state = .undetermined
      @unknown default: state = .denied
      }
      let reduced = manager.accuracyAuthorization == .reducedAccuracy
      if asked, state != .undetermined {
        asked = false
        onPermissionAnswer(manager.authorizationStatus, reduced)
      }
      tracker?.authorizationChanged(state, reduced: reduced)
    }

    /// Uses the foreground permission, without asking for temporary full accuracy.
    public func requestWhenInUse() {
      if manager.authorizationStatus == .notDetermined {
        asked = true
        manager.requestWhenInUseAuthorization()
      }
    }

    /// Switches one manager between stopped, reduced, 100-meter and 10-meter operation.
    public func apply(_ demand: LocationDemand) {
      switch demand {
      case .off:
        manager.stopUpdatingLocation()
        return
      case .reduced:
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.distanceFilter = kCLDistanceFilterNone
      case .coarse:
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 25
      case .fine:
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
      }
      manager.startUpdatingLocation()
    }

    /// Forwards initial status and subsequent system permission or precision changes.
    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
      publishAuthorization()
    }

    /// Forwards valid measurements and a speed signal with its reported tolerance removed.
    public func locationManager(
      _ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]
    ) {
      let reduced = manager.accuracyAuthorization == .reducedAccuracy
      let values = locations.compactMap { location in
        CaptureLocation(
          latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
          accuracy: location.horizontalAccuracy, measuredAt: location.timestamp, reduced: reduced)
      }
      let moving =
        locations.last.map { $0.speedAccuracy >= 0 && $0.speed - $0.speedAccuracy > 0.5 } ?? false
      tracker?.receive(values, moving: moving)
    }

    /// Rechecks authorization on a system denial; transient missing signals remain subject to the timer.
    public func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
      if (error as? CLError)?.code == .denied { publishAuthorization() }
    }
  }
#endif
