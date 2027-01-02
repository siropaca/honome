import Foundation
import GRDB
import HONOMEAPI

/// The identities and photo metadata shared by the operations that carry an original.
struct PhotoRecord {
  enum Kind: String, CaseIterable {
    case save, pick, attach
  }

  static let kindsSQL = Kind.allCases.map { "'\($0.rawValue)'" }.joined(separator: ", ")

  let kind: Kind
  let op: String
  let saveID: String
  let itemID: String
  let installID: String
  let photo: any RecordPhotoFields

  init(_ body: SaveRecordBody) {
    kind = .save
    op = body.op
    saveID = body.link.saveId
    itemID = body.item.itemId
    installID = body.item.installId
    photo = body.photo
  }

  init(_ body: PickRecordBody) {
    kind = .pick
    op = body.op
    saveID = body.photo.saveId
    itemID = body.item.itemId
    installID = body.source.installId
    photo = body.photo
  }

  init(_ body: AttachRecordBody) {
    kind = .attach
    op = body.op
    saveID = body.photo.saveId
    itemID = body.itemId
    installID = body.source.installId
    photo = body.photo
  }
}

protocol SelectedPhotoSource {
  var localId: String? { get }
  var originalSha256: String? { get }
  var originalType: String? { get }
}

extension PickRecordBodySource: SelectedPhotoSource {}
extension AttachRecordBodySource: SelectedPhotoSource {}

protocol RecordPhotoFields {
  associatedtype Clock: RawRepresentable where Clock.RawValue == String
  associatedtype MediaType: RawRepresentable where MediaType.RawValue == String
  var photoId: String { get }
  var capturedAt: Date? { get }
  var offsetMin: Int? { get }
  var zone: String? { get }
  var clockSource: Clock { get }
  var wallTime: String? { get }
  var sha256: String { get }
  var byteCount: Int { get }
  var mediaType: MediaType { get }
  var pixelW: Int { get }
  var pixelH: Int { get }
  var orientation: Int { get }
}

extension SaveRecordBodyPhoto: RecordPhotoFields {
  var capturedAt: Date? { at }
}

extension PickRecordBodyPhoto: RecordPhotoFields {
  var capturedAt: Date? { at }
}

extension AttachRecordBodyPhoto: RecordPhotoFields {
  var capturedAt: Date? { at }
}

extension RecordStore {
  /// Ignores the fallback sort key when the photo has no known instant.
  static func photoCapturedAt(_ photo: String) -> String {
    """
    CASE WHEN \(photo).clock_source <> 'unknown'
      AND (\(photo).clock_source <> 'exif' OR \(photo).offset_min IS NOT NULL)
    THEN \(photo).at END
    """
  }

  /// Reads the photo's own instant, excluding the item time stored as a sort key.
  func photoCapturedAt(_ db: Database, photo: String) throws -> Date? {
    try Int64.fetchOne(
      db,
      sql: """
        SELECT \(Self.photoCapturedAt("f")) FROM photos f WHERE account_id = ? AND photo_id = ?
        """, arguments: [owner, photo]
    ).map(recordDate)
  }
}
