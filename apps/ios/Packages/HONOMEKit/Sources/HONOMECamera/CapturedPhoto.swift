import Foundation

/// The time and time zone captured together when the shutter is pressed.
public struct ShutterStamp: Sendable {
  public let date: Date
  public let offsetMinutes: Int
  public let zone: String

  /// Snapshots the current clock and configured time zone.
  public init(date: Date = .now, timeZone: TimeZone = .current) {
    self.date = date
    offsetMinutes = timeZone.secondsFromGMT(for: date) / 60
    zone = timeZone.identifier
  }
}

/// An original from the camera, with rotation still in its original metadata.
public struct CapturedPhoto: Sendable {
  public enum Format: String, Sendable { case heic, jpeg }

  public let bytes: Data
  public let uniqueID: Int64
  public let stamp: ShutterStamp
  public let format: Format
  public let dimensions: CameraPolicy.Dimensions
  public let rotationAngle: Double
  public let exifOrientation: Int?

  /// Packages the original bytes and capture attributes without rewriting the image.
  public init(
    bytes: Data, uniqueID: Int64, stamp: ShutterStamp, format: Format,
    dimensions: CameraPolicy.Dimensions, rotationAngle: Double, exifOrientation: Int? = nil
  ) {
    self.bytes = bytes
    self.uniqueID = uniqueID
    self.stamp = stamp
    self.format = format
    self.dimensions = dimensions
    self.rotationAngle = rotationAngle
    self.exifOrientation = exifOrientation
  }
}

/// The owner's handoff to durable protection. A throw leaves the original available for retry.
public protocol CaptureProtecting: Sendable {
  /// Protects the original and its capture attributes before it can be used by the record flow.
  func protect(_ photo: CapturedPhoto) async throws
}
