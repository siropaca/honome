import Foundation
import GRDB
import HONOMEAPI

/// A live original eligible for transfer under the current record session.
public struct RecordSyncPhoto: Equatable, Sendable {
  public let id: String
  public let itemID: String
  public let saveID: String
  public let original: OriginalPhoto
}

/// A durable lease that an obsolete photo response cannot use.
public struct RecordSyncPhotoWork: Equatable, Sendable {
  public let id: UUID
  public let owner: String
  public let epoch: String
  public let photo: RecordSyncPhoto
  let upload: Bool
}

extension RecordStorage {
  /// Gets visible missing originals newest first.
  public func syncDownloadCandidates(preferred: Set<UUID> = []) throws -> [RecordSyncPhoto] {
    try access { store in
      let candidates = try store.read { db, owner in
        try String.fetchAll(
          db,
          sql: """
            SELECT f.photo_id FROM photos f JOIN local_photos l USING (account_id, photo_id)
            WHERE f.account_id = ? AND l.state IN ('awaiting', 'corrupt')
            ORDER BY f.at DESC, f.photo_id DESC
            """, arguments: [owner]
        ).compactMap { try store.syncPhoto(db, id: $0) }
      }
      let keys = Set(preferred.map(\.recordKey))
      return candidates.filter { keys.contains($0.id) }
        + candidates.filter { !keys.contains($0.id) }
    }
  }

  /// Registers a download before starting network work.
  public func beginSyncDownload(
    _ photo: RecordSyncPhoto, epoch: String, atMs: Int64
  ) throws -> RecordSyncPhotoWork? {
    try access { store in
      try store.write { db, _ in
        guard try store.syncPhoto(db, id: photo.id) == photo,
          try store.syncPosition(db).epoch == epoch
        else { return nil }
        let state = try String.fetchOne(
          db, sql: "SELECT state FROM local_photos WHERE account_id = ? AND photo_id = ?",
          arguments: [store.owner, photo.id])
        guard state == "awaiting" || state == "corrupt" else { return nil }
        return try store.startSyncPhotoWork(
          db, photo: photo, epoch: epoch, atMs: atMs, upload: false)
      }
    }
  }

  /// Verifies the live lease, transfer headers, hash and full image before publishing bytes.
  public func finishSyncDownload(_ work: RecordSyncPhotoWork, photo received: DownloadedRecordPhoto)
    throws
  {
    try access { store in
      let photo = work.photo
      guard !work.upload, let photoID = UUID(uuidString: photo.id),
        received.owner == work.owner, received.epoch == work.epoch, received.photoID == photo.id,
        received.mediaType == photo.original.mediaType,
        received.byteCount == photo.original.byteCount,
        photo.original.matches(received.bytes),
        try CaptureImage(received.bytes, decode: true).photo == photo.original
      else { throw RecordStoreError.invalidOriginal }
      let url = try store.receivedOriginalURL(photoID: photoID)
      try store.write { db, owner in
        try store.checkSyncPhotoWork(db, work: work)
        let linked = try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ? AND save_id = ?)
            """, arguments: [owner, photo.id, received.saveID])
        guard linked == true else { throw RecordStoreError.invalidOriginal }
        try DurableRecordFiles.directory(url.deletingLastPathComponent())
        try DurableRecordFiles.replace(
          received.bytes, at: url,
          validate: { temporary in
            let bytes = try Data(contentsOf: temporary, options: .mappedIfSafe)
            guard photo.original.matches(bytes) else { throw RecordStoreError.invalidOriginal }
          })
        let now = recordMilliseconds(.now)
        try db.execute(
          sql: """
            UPDATE local_photos SET state = 'available', path = ?, hash_checked_at = ?, last_use = ?
            WHERE account_id = ? AND photo_id = ?
            """, arguments: ["received/\(owner)/\(photo.id).original", now, now, owner, photo.id])
        try store.endSyncPhotoWork(db, work: work)
      }
      try? DurableRecordFiles.excludeSyncBackup(url, excluded: true)
    }
  }

  /// Releases only this attempt's lease after a completion or a recoverable failure.
  public func endSyncPhotoWork(_ work: RecordSyncPhotoWork) throws {
    try access { store in
      try store.write { db, _ in try store.endSyncPhotoWork(db, work: work) }
    }
  }

  /// Reads and verifies the original that may be shown or copied to the camera roll.
  public func syncOriginalURL(photoID: UUID) throws -> URL {
    try access { store in
      let photo = try store.read { db, _ in
        guard let photo = try store.syncPhoto(db, id: photoID.recordKey) else {
          throw RecordStoreError.notFound
        }
        return photo
      }
      do {
        return try store.syncLocalOriginal(photo)
      } catch {
        try store.write { db, owner in
          try db.execute(
            sql: """
              UPDATE local_photos SET state = 'corrupt'
              WHERE account_id = ? AND photo_id = ? AND state = 'available'
              """, arguments: [owner, photo.id])
        }
        throw error
      }
    }
  }
}

extension RecordStore {
  /// Projects the original and a stable current association.
  func syncPhoto(_ db: Database, id: String) throws -> RecordSyncPhoto? {
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT f.*, p.item_id, p.save_id FROM photos f JOIN item_photos p USING (account_id, photo_id)
          WHERE f.account_id = ? AND f.photo_id = ? AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = p.account_id AND r.item_id = p.item_id
          ) ORDER BY p.item_id LIMIT 1
          """, arguments: [owner, id])
    else { return nil }
    let original = OriginalPhoto(
      sha256: row["sha256"], byteCount: row["byte_count"], mediaType: row["media_type"],
      pixelWidth: row["pixel_w"], pixelHeight: row["pixel_h"], orientation: row["orientation"])
    let item: String = row["item_id"]
    let save: String = row["save_id"]
    return RecordSyncPhoto(id: id, itemID: item, saveID: save, original: original)
  }

  /// Reads a canonical local path and checks that its complete content matches the photo row.
  func syncLocalOriginal(_ photo: RecordSyncPhoto) throws -> URL {
    let paths = try read { db, _ in
      try String.fetchAll(
        db,
        sql:
          "SELECT item_id FROM item_photos WHERE account_id = ? AND photo_id = ? ORDER BY item_id",
        arguments: [owner, photo.id])
    }
    guard let photoID = UUID(uuidString: photo.id) else { throw RecordStoreError.invalidOriginal }
    let received = try receivedOriginalURL(photoID: photoID)
    let capturePaths = paths.compactMap(UUID.init(uuidString:)).map {
      CaptureFileName(itemID: $0, photoID: photoID).original(in: captures)
    }
    for url in capturePaths + [received] {
      guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
        photo.original.matches(data),
        try CaptureImage(data, decode: true).photo == photo.original
      else { continue }
      return url
    }
    throw RecordStoreError.invalidOriginal
  }

  /// Stores a new lease, superseding an interrupted transfer's former process.
  func startSyncPhotoWork(
    _ db: Database, photo: RecordSyncPhoto, epoch: String, atMs: Int64, upload: Bool
  ) throws -> RecordSyncPhotoWork {
    let id = UUID()
    try db.execute(
      sql: """
        INSERT INTO transfers VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, photo_id) DO UPDATE SET
          direction = excluded.direction, work_id = excluded.work_id,
          generation = excluded.generation, started_at = excluded.started_at
        """,
      arguments: [
        owner, photo.id, upload ? "upload" : "download", id.recordKey,
        ticket.generation, atMs,
      ])
    return .init(id: id, owner: owner, epoch: epoch, photo: photo, upload: upload)
  }

  /// Rejects transfers superseded by a reset, a removal or a newer lease.
  func checkSyncPhotoWork(_ db: Database, work: RecordSyncPhotoWork) throws {
    guard work.owner == owner, try syncPosition(db).epoch == work.epoch,
      try syncPhoto(db, id: work.photo.id)?.original == work.photo.original,
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM transfers WHERE account_id = ? AND photo_id = ?
            AND work_id = ? AND generation = ?)
          """, arguments: [owner, work.photo.id, work.id.recordKey, ticket.generation]) == true
    else { throw RecordSyncError.sessionChanged }
  }

  /// Deletes a completed lease without affecting any replacement work.
  func endSyncPhotoWork(_ db: Database, work: RecordSyncPhotoWork) throws {
    try db.execute(
      sql:
        "DELETE FROM transfers WHERE account_id = ? AND photo_id = ? AND work_id = ? AND generation = ?",
      arguments: [owner, work.photo.id, work.id.recordKey, ticket.generation])
  }
}

extension DurableRecordFiles {
  /// Excludes only an individual, confirmed, recoverable original from device backups.
  static func excludeSyncBackup(_ file: URL, excluded: Bool) throws {
    var url = file
    var values = URLResourceValues()
    values.isExcludedFromBackup = excluded
    try url.setResourceValues(values)
  }
}
