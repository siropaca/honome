#if os(iOS)
  import CoreLocation
  import Foundation
  import Photos
  import Synchronization

  /// Adds raw assets through PhotoKit using only add authorization.
  public struct PhotoKitRecordLibrary: RecordPhotoLibrary {
    /// Creates the stateless PhotoKit adapter.
    public init() {}

    /// Reads add-only authorization without showing an OS prompt.
    public func authorization() async -> RecordRollAuthorization {
      Self.map(PHPhotoLibrary.authorizationStatus(for: .addOnly))
    }

    /// Shows the system permission prompt for additions when explicitly called.
    public func requestAuthorization() async -> RecordRollAuthorization {
      Self.map(await PHPhotoLibrary.requestAuthorization(for: .addOnly))
    }

    /// Submits the unchanged resource and writes its placeholder before the change block returns.
    public func add(_ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void)
      async throws -> String
    {
      let identifier = Mutex<String?>(nil)
      try await PHPhotoLibrary.shared().performChanges {
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, data: photo.bytes, options: nil)
        request.creationDate = photo.capturedAt
        if let position = photo.position {
          request.location = CLLocation(latitude: position.point.lat, longitude: position.point.lon)
        }
        // The time zone came with the Photos of Xcode 27.3 (module version 922.0.105). CI may
        // build with an older Xcode (docs/tech/ios.md "CI").
        #if canImport(Photos, _version: 922.0.105)
          if #available(iOS 27.3, *), let zone = photo.timeZone { request.timeZone = zone }
        #endif
        if let id = request.placeholderForCreatedAsset?.localIdentifier {
          identifier.withLock { $0 = id }
          placeholder(id)
        }
      }
      guard let value = identifier.withLock({ $0 }) else {
        throw RecordPhotoLibraryError.missingIdentifier
      }
      return value
    }

    /// Translates PhotoKit's authorization values to the outcomes used by the job state machine.
    private static func map(_ state: PHAuthorizationStatus) -> RecordRollAuthorization {
      switch state {
      case .authorized, .limited: .allowed
      case .notDetermined: .notDetermined
      case .restricted: .restricted
      default: .denied
      }
    }
  }
#endif
