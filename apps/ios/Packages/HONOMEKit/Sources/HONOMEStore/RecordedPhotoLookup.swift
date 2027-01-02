import Foundation
import GRDB

public struct RecordedPhotoLookup: Sendable {
  public let id: UUID
  public let libraryID: String?
  public let originalSHA256: String?

  /// Uses the selection's ID and the digest of the bytes received from the picker, before conversion.
  public init(id: UUID, libraryID: String?, originalSHA256: String? = nil) {
    self.id = id
    self.libraryID = libraryID
    self.originalSHA256 = originalSHA256
  }

  public init(_ photo: RecordPickedPhoto) {
    self.init(
      id: photo.copyID, libraryID: photo.libraryID, originalSHA256: photo.metadata?.originalSHA256)
  }

  public init(_ photo: PickedPhoto, libraryID: String?) {
    self.init(
      id: photo.id, libraryID: libraryID,
      originalSHA256: photo.conversionSource?.sha256 ?? photo.original.sha256)
  }
}

public struct RecordedPhotoMatch: Equatable, Sendable {
  public let mealID: UUID
  /// The visible item ID after applying the current grouping.
  public let itemID: UUID
  public let sourceItemID: UUID
  public let photoID: UUID
}

extension RecordStorage {
  /// Finds the live record for each matched selection ID in the current account.
  public func recordedPhotos(matching photos: [RecordedPhotoLookup]) throws
    -> [UUID: RecordedPhotoMatch]
  {
    try access { store in
      try store.read { db, _ in try store.recordedPhotos(db, matching: photos) }
    }
  }
}

extension RecordStore {
  /// Also runs inside the save transaction so a stale result cannot decide the save.
  func recordedPhotos(_ db: Database, matching photos: [RecordedPhotoLookup]) throws
    -> [UUID: RecordedPhotoMatch]
  {
    let libraryIDs = Set(photos.compactMap(\.libraryID))
    let byID = try photoMatches(db, keys: libraryIDs, hits: Self.photoHitsByLibraryID)
    let digests = Set(
      photos.compactMap { photo in
        photo.libraryID.flatMap { byID[$0] } == nil ? photo.originalSHA256 : nil
      })
    let byDigest = try photoMatches(db, keys: digests, hits: Self.photoHitsByDigest)

    var matches: [UUID: RecordedPhotoMatch] = [:]
    for photo in photos {
      matches[photo.id] =
        photo.libraryID.flatMap { byID[$0] }
        ?? photo.originalSHA256.flatMap { byDigest[$0] }
    }
    return matches
  }

  private static let photoHitsByLibraryID = """
    SELECT keys.value, s.photo_id FROM json_each(:keys) keys
    CROSS JOIN photo_sources s ON s.account_id = :owner AND s.local_id = keys.value
      AND s.install_id = (SELECT install_id FROM install WHERE id = 1)
    UNION ALL
    SELECT keys.value, j.photo_id FROM json_each(:keys) keys
    CROSS JOIN roll_jobs j ON j.account_id = :owner AND j.local_id = keys.value
      AND j.install_id = (SELECT install_id FROM install WHERE id = 1)
      AND \(confirmedRollAsset(job: "j"))
    """

  private static let photoHitsByDigest = """
    SELECT keys.value, p.photo_id FROM json_each(:keys) keys
    CROSS JOIN photos p ON p.account_id = :owner AND p.sha256 = keys.value
    UNION ALL
    SELECT keys.value, s.photo_id FROM json_each(:keys) keys
    CROSS JOIN photo_sources s ON s.account_id = :owner AND s.original_sha256 = keys.value
    """

  private func photoMatches(_ db: Database, keys: Set<String>, hits: String) throws
    -> [String: RecordedPhotoMatch]
  {
    guard !keys.isEmpty else { return [:] }
    let rows = try Row.fetchCursor(
      db,
      sql: """
        WITH hits(lookup_key, photo_id) AS (\(hits))
        SELECT h.lookup_key, coalesce(placement.meal_id, lead.meal_id) AS meal_id,
          lead.item_id, p.item_id AS source_item_id, p.photo_id
        FROM hits h
        CROSS JOIN item_photos p ON p.account_id = :owner AND p.photo_id = h.photo_id
        \(Self.liveRecordPhotoJoins)
        WHERE \(Self.liveRecordPhotoLead)
        ORDER BY lead.item_id, p.item_id, p.photo_id, meal_id
        """, arguments: ["owner": owner, "keys": arrangementKeys(keys)])
    var matches: [String: RecordedPhotoMatch] = [:]
    while let row = try rows.next() {
      let key: String = row["lookup_key"]
      guard matches[key] == nil,
        let meal = UUID(uuidString: row["meal_id"]), let item = UUID(uuidString: row["item_id"]),
        let source = UUID(uuidString: row["source_item_id"]),
        let photo = UUID(uuidString: row["photo_id"])
      else { continue }
      matches[key] = .init(mealID: meal, itemID: item, sourceItemID: source, photoID: photo)
    }
    return matches
  }
}
