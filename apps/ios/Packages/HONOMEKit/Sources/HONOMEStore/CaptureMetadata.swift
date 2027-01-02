import CryptoKit
import Foundation
import HONOMEAPI
import HONOMEDomain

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
    hex(SHA256.hash(data: bytes))
  }

  static func digest(file: URL) throws -> (sha256: String, byteCount: Int) {
    var hash = SHA256()
    var byteCount = 0
    try DurableRecordFiles.readChunks(of: file) { data in
      try Task.checkCancellation()
      hash.update(data: data)
      byteCount += data.count
    }
    return (hex(hash.finalize()), byteCount)
  }

  private static func hex(_ digest: SHA256Digest) -> String {
    digest.map { String(format: "%02x", $0) }.joined()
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

/// Attributes of the original camera file used for protection or recovery.
struct CaptureImage {
  let photo: OriginalPhoto

  init(_ bytes: Data, decode: Bool) throws {
    guard let file = RecordImageFile(bytes), let mediaType = file.cameraMediaType,
      !decode || file.isReadable(.camera)
    else { throw RecordStoreError.invalidOriginal }
    photo = OriginalPhoto(
      sha256: OriginalPhoto.digest(bytes), byteCount: bytes.count, mediaType: mediaType,
      pixelWidth: file.pixelWidth, pixelHeight: file.pixelHeight, orientation: file.orientation)
  }
}

extension CaptureContext {
  /// Recovers a capture using the original whole-second clock and file-time fallback.
  static func recovering(
    _ name: CaptureFileName, metadata: RecordImageMetadata, modifiedAt: Date, build: RecordBuild,
    installID: UUID
  ) -> CaptureContext {
    let instant = metadata.atWholeSecond
    let position = metadata.position.map {
      CapturePosition(
        point: .init(lat: $0.latitude, lon: $0.longitude, accuracyM: $0.accuracyM),
        measuredAtMs: nil, source: .photo, reduced: false)
    }
    return CaptureContext(
      itemID: name.itemID, photoID: name.photoID,
      atMs: recordMilliseconds(instant ?? modifiedAt),
      offsetMinutes: instant == nil ? nil : metadata.offsetMinutes, timeZone: nil,
      position: position, appVersion: build.version, build: build.number, installID: installID,
      clockSource: instant == nil ? .file : .exif,
      wallTime: metadata.wallTimeWithoutFraction, recoveredWithoutSidecar: true)
  }
}
