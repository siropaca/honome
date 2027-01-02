import CoreLocation
import HONOMELocation
import UIKit

/// Reads the current system authorization for presentation.
enum CLLocationPermission {
  static var current: LocationAuthorization {
    switch CLLocationManager().authorizationStatus {
    case .notDetermined: .undetermined
    case .authorizedAlways, .authorizedWhenInUse: .allowed
    default: .denied
    }
  }

  @MainActor static func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) {
      UIApplication.shared.open(url)
    }
  }
}
