import CoreGraphics
import CryptoKit
import Foundation
import HONOMEDomain
import ImageIO

/// A capture's positioning values as they were known when the shutter was released.
public struct CapturePosition: Codable, Equatable, Sendable {
  public enum Source: String, Codable, Sendable { case device, photo }
  public let point: RecordPosition
  public let measuredAtMs: Int64?
  public let source: Source
  public let reduced: Bool

  /// Preserves missing accuracy and measurement time independently.
  public init(point: RecordPosition, measuredAtMs: Int64?, source: Source, reduced: Bool) {
    self.point = point
    self.measuredAtMs = measuredAtMs
    self.source = source
    self.reduced = reduced
  }

  var isValid: Bool {
    (-90...90).contains(point.lat) && (-180...180).contains(point.lon)
      && (point.accuracyM.map { $0.isFinite && $0 >= 0 } ?? true)
      && (source != .device || measuredAtMs != nil)
  }
}

/// Values known at shutter time, independently of preview and save.
public struct CaptureContext: Codable, Equatable, Sendable {
  public enum ClockSource: String, Codable, Sendable { case capture, exif, file }
  public let itemID: UUID
  public let photoID: UUID
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let timeZone: String?
  public let position: CapturePosition?
  public let appVersion: String?
  public let build: Int?
  public let installID: UUID?
  public let clockSource: ClockSource
  public let wallTime: String?
  public let recoveredWithoutSidecar: Bool?

  /// Creates shutter metadata or identifies a recovered image where capture provenance was lost.
  public init(
    itemID: UUID, photoID: UUID, atMs: Int64, offsetMinutes: Int?, timeZone: String?,
    position: CapturePosition?, appVersion: String?, build: Int?, installID: UUID?,
    clockSource: ClockSource = .capture, wallTime: String? = nil,
    recoveredWithoutSidecar: Bool? = nil
  ) {
    self.itemID = itemID
    self.photoID = photoID
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.timeZone = timeZone
    self.position = position
    self.appVersion = appVersion
    self.build = build
    self.installID = installID
    self.clockSource = clockSource
    self.wallTime = wallTime
    self.recoveredWithoutSidecar = recoveredWithoutSidecar
  }

  var name: CaptureFileName { .init(itemID: itemID, photoID: photoID) }
  var isValid: Bool {
    (offsetMinutes.map { (-840...840).contains($0) } ?? true) && (position?.isValid ?? true)
      && (timeZone.map { TimeZone(identifier: $0) != nil } ?? true)
  }

  /// Drops invalid optional observations without rejecting the original.
  func sanitized() -> Self {
    let offset = offsetMinutes.flatMap { (-840...840).contains($0) ? $0 : nil }
    let zone = timeZone.flatMap { TimeZone(identifier: $0) == nil ? nil : $0 }
    let point = position.flatMap { position -> CapturePosition? in
      guard (-90...90).contains(position.point.lat), (-180...180).contains(position.point.lon),
        position.source != .device || position.measuredAtMs != nil
      else { return nil }
      let accuracy = position.point.accuracyM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
      return .init(
        point: .init(lat: position.point.lat, lon: position.point.lon, accuracyM: accuracy),
        measuredAtMs: position.measuredAtMs, source: position.source, reduced: position.reduced)
    }
    return Self(
      itemID: itemID, photoID: photoID, atMs: atMs, offsetMinutes: offset, timeZone: zone,
      position: point, appVersion: appVersion, build: build, installID: installID,
      clockSource: clockSource, wallTime: wallTime, recoveredWithoutSidecar: recoveredWithoutSidecar
    )
  }

}

/// Attributes of the original bytes, before applying EXIF orientation.
public struct OriginalPhoto: Codable, Equatable, Sendable {
  public let sha256: String
  public let byteCount: Int
  public let mediaType: String
  public let pixelWidth: Int
  public let pixelHeight: Int
  public let orientation: Int

  /// Checks length and digest before spending time decoding the image.
  public func matches(_ bytes: Data) -> Bool {
    byteCount == bytes.count && sha256 == Self.digest(bytes)
  }

  /// Hashes the unchanged original bytes.
  static func digest(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }
}

/// Contents of a protected sidecar, independent of the current preview selection.
public struct ProtectedCapture: Codable, Equatable, Sendable {
  let version: Int
  public let ownerID: UUID
  public let context: CaptureContext
  public let photo: OriginalPhoto
  public let savedID: UUID?

  /// Copies the immutable capture with the save ID written after its SQLite transaction.
  func saved(as id: UUID) -> Self {
    Self(version: version, ownerID: ownerID, context: context, photo: photo, savedID: id)
  }
}

/// A filename encodes both unchanged record IDs, independently of the sidecar contents.
struct CaptureFileName: Hashable, Sendable {
  let itemID: UUID
  let photoID: UUID

  var item: String { itemID.uuidString.lowercased() }
  var photo: String { photoID.uuidString.lowercased() }
  var stem: String { item + "_" + photo }
  var isVersionSeven: Bool { itemID.uuid.6 >> 4 == 7 && photoID.uuid.6 >> 4 == 7 }

  /// Creates the final names from IDs allocated at shutter time.
  init(itemID: UUID, photoID: UUID) {
    self.itemID = itemID
    self.photoID = photoID
  }

  /// Recognizes canonical names only, excluding temporary and received files.
  init?(_ url: URL) {
    let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
    guard parts.count == 2, let item = UUID(uuidString: String(parts[0])),
      let photo = UUID(uuidString: String(parts[1]))
    else { return nil }
    self.init(itemID: item, photoID: photo)
    guard stem == url.deletingPathExtension().lastPathComponent else { return nil }
  }

  /// Gets the original file path for this ID pair.
  func original(in folder: URL) -> URL { folder.appending(path: stem + ".original") }

  /// Gets the sidecar path for this ID pair.
  func sidecar(in folder: URL) -> URL { folder.appending(path: stem + ".json") }
}

/// ImageIO metadata and original bytes used for protection or recovery.
struct CaptureImage {
  let photo: OriginalPhoto
  let properties: [CFString: Any]

  /// Reads attributes and optionally verifies the entire image decodes.
  init(_ bytes: Data, decode: Bool) throws {
    guard let image = CGImageSourceCreateWithData(bytes as CFData, nil),
      CGImageSourceGetStatus(image) == .statusComplete,
      CGImageSourceGetCount(image) == 1,
      let fields = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
      let width = fields[kCGImagePropertyPixelWidth] as? Int, width > 0,
      let height = fields[kCGImagePropertyPixelHeight] as? Int, height > 0
    else { throw RecordStoreError.invalidOriginal }
    let mediaType: String
    switch CGImageSourceGetType(image) as String? {
    case "public.heic": mediaType = "image/heic"
    case "public.jpeg": mediaType = "image/jpeg"
    default: throw RecordStoreError.invalidOriginal
    }
    let orientation = fields[kCGImagePropertyOrientation] as? Int ?? 1
    guard (1...8).contains(orientation) else { throw RecordStoreError.invalidOriginal }
    if decode {
      guard Self.hasCompleteContainer(bytes, mediaType: mediaType) else {
        throw RecordStoreError.invalidOriginal
      }
      let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
      guard let decoded = CGImageSourceCreateImageAtIndex(image, 0, options),
        let surface = CGContext(
          data: nil, width: decoded.width, height: decoded.height, bitsPerComponent: 8,
          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { throw RecordStoreError.invalidOriginal }
      surface.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
      surface.flush()
      guard CGImageSourceGetStatusAtIndex(image, 0) == .statusComplete else {
        throw RecordStoreError.invalidOriginal
      }
    }
    properties = fields
    photo = OriginalPhoto(
      sha256: OriginalPhoto.digest(bytes), byteCount: bytes.count, mediaType: mediaType,
      pixelWidth: width, pixelHeight: height, orientation: orientation)
  }

  /// Finds definitively truncated containers even when ImageIO renders a partial image.
  private static func hasCompleteContainer(_ bytes: Data, mediaType: String) -> Bool {
    if mediaType == "image/jpeg" {
      // Some valid JPEGs include additional data after the primary image.
      return bytes.range(of: Data([0xFF, 0xD9]), options: .backwards) != nil
    }
    return bytes.withUnsafeBytes { buffer in
      var offset = 0
      while offset < buffer.count {
        let remaining = buffer.count - offset
        guard remaining >= 8 else { return false }
        let prefix = buffer[offset..<(offset + 4)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        switch prefix {
        case 0: return true  // This box extends to EOF.
        case 1:
          guard remaining >= 16 else { return false }
          let size = buffer[(offset + 8)..<(offset + 16)].reduce(UInt64(0)) {
            ($0 << 8) | UInt64($1)
          }
          guard (16...UInt64(remaining)).contains(size) else { return false }
          offset += Int(size)
        default:
          guard (8...UInt64(remaining)).contains(prefix) else { return false }
          offset += Int(prefix)
        }
      }
      return true
    }
  }

  /// Recovers the observed EXIF wall time and offset, using file time when no UTC instant is known.
  func context(for name: CaptureFileName, modifiedAt: Date, build: RecordBuild, installID: UUID)
    -> CaptureContext
  {
    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .gmt
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    let wall = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap {
      formatter.date(from: $0)
    }
    let offset = (exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(Self.offset)
    let instant = wall.flatMap { time in offset.map { time.addingTimeInterval(Double(-$0) * 60) } }
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    let position = photoPosition()
    return CaptureContext(
      itemID: name.itemID, photoID: name.photoID,
      atMs: Int64(((instant ?? modifiedAt).timeIntervalSince1970 * 1000).rounded()),
      offsetMinutes: instant == nil ? nil : offset, timeZone: nil, position: position,
      appVersion: build.version, build: build.number, installID: installID,
      clockSource: instant == nil ? .file : .exif,
      wallTime: wall.map { formatter.string(from: $0) }, recoveredWithoutSidecar: true)
  }

  /// Parses an EXIF offset without guessing the current device's region.
  private static func offset(_ value: String) -> Int? {
    let characters = Array(value)
    guard characters.count == 6, characters[0] == "+" || characters[0] == "-",
      characters[3] == ":", let hours = Int(String(characters[1...2])),
      let minutes = Int(String(characters[4...5])), (0..<60).contains(minutes),
      (0...840).contains(hours * 60 + minutes)
    else { return nil }
    return (characters[0] == "-" ? -1 : 1) * (hours * 60 + minutes)
  }

  /// Reads EXIF GPS when its direction and range are supported.
  private func photoPosition() -> CapturePosition? {
    guard let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
      let lat = gps[kCGImagePropertyGPSLatitude] as? Double, (0...90).contains(lat),
      let lon = gps[kCGImagePropertyGPSLongitude] as? Double, (0...180).contains(lon),
      let ns = gps[kCGImagePropertyGPSLatitudeRef] as? String, ["N", "S"].contains(ns),
      let ew = gps[kCGImagePropertyGPSLongitudeRef] as? String, ["E", "W"].contains(ew)
    else { return nil }
    let accuracy = (gps[kCGImagePropertyGPSHPositioningError] as? Double).flatMap {
      $0.isFinite && $0 >= 0 ? $0 : nil
    }
    return CapturePosition(
      point: .init(lat: ns == "S" ? -lat : lat, lon: ew == "W" ? -lon : lon, accuracyM: accuracy),
      measuredAtMs: nil, source: .photo, reduced: false)
  }
}
