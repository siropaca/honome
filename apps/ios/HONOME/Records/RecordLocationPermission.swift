import CoreLocation
import HONOMELocation

/// Reads the current system authorization for presentation.
enum CLLocationPermission {
  static var current: LocationAuthorization {
    switch CLLocationManager().authorizationStatus {
    case .notDetermined: .undetermined
    case .authorizedAlways, .authorizedWhenInUse: .allowed
    default: .denied
    }
  }
}
