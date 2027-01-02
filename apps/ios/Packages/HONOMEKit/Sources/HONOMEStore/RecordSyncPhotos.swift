import Foundation
import GRDB
import HONOMEAPI

/// A live original eligible for transfer under the current record session.
public struct RecordSyncPhoto: Equatable, Sendable {
  public let id: String
  public let itemID: String
  public let saveID: String
  public let original: OriginalPhoto
  let isCameraCapture: Bool

  func matchesOriginal(_ bytes: Data) -> Bool {
    if isCameraCapture {
      return (try? CaptureImage(bytes, decode: true).photo) == original
    }
    guard bytes.count == original.byteCount, let file = RecordImageFile(bytes),
      file.originalMediaType == original.mediaType, file.pixelWidth == original.pixelWidth,
      file.pixelHeight == original.pixelHeight, file.orientation == original.orientation,
      OriginalPhoto.digest(bytes) == original.sha256
    else { return false }
    return file.isReadable(.selectedPhoto)
  }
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
  /// Reads the free space of the same volume that stores the protected originals.
  public func syncDownloadCapacity() throws -> Int64? {
    try access { try $0.availableCaptureCapacity() }
  }

  /// Gets visible missing originals newest first.
  public func syncDownloadCandidates(preferred: Set<UUID> = [], requestedOnly: Bool = false) throws
    -> [RecordSyncPhoto]
  {
    try access { store in
      let keys = Set(preferred.map(\.recordKey)).union(requestedOnly ? [] : visibleOriginals)
      let wanted = String(decoding: try JSONEncoder().encode(keys.sorted()), as: UTF8.self)
      let candidates = try store.read { db, owner in
        try String.fetchAll(
          db,
          sql: """
            SELECT f.photo_id FROM photos f JOIN local_photos l USING (account_id, photo_id)
            WHERE f.account_id = :owner
              AND l.first_upload IS NULL
              AND (NOT :limited OR f.photo_id IN (SELECT value FROM json_each(:wanted)))
              AND (l.state IN ('awaiting', 'corrupt') OR
                (l.state = 'evicted' AND f.photo_id IN (SELECT value FROM json_each(:wanted))))
            ORDER BY \(RecordStore.photoCapturedAt("f")) DESC, f.photo_id DESC
            """, arguments: ["owner": owner, "limited": requestedOnly, "wanted": wanted]
        ).compactMap { try store.syncPhoto(db, id: $0) }
      }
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
          db,
          sql: """
            SELECT state FROM local_photos
            WHERE account_id = ? AND photo_id = ? AND first_upload IS NULL
            """,
          arguments: [store.owner, photo.id])
        guard state == "awaiting" || state == "corrupt" || state == "evicted" else { return nil }
        return try store.startSyncPhotoWork(
          db, photo: photo, epoch: epoch, atMs: atMs, upload: false)
      }
    }
  }

  /// Verifies the live lease, transfer headers, hash and full image before publishing bytes.
  public func finishSyncDownload(_ work: RecordSyncPhotoWork, photo received: DownloadedRecordPhoto)
    async throws
  {
    let photo = work.photo
    guard !work.upload, let photoID = UUID(uuidString: photo.id),
      received.owner == work.owner, received.epoch == work.epoch, received.photoID == photo.id,
      received.mediaType == photo.original.mediaType,
      received.byteCount == photo.original.byteCount
    else { throw RecordStoreError.invalidOriginal }
    let validImage = await Task.detached { photo.matchesOriginal(received.bytes) }.value
    guard validImage else { throw RecordStoreError.invalidOriginal }
    try Task.checkCancellation()
    try access { store in
      let url = try store.write { db, owner in
        try store.checkSyncPhotoWork(db, work: work)
        let linked = try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ? AND save_id = ?)
            """, arguments: [owner, photo.id, received.saveID])
        guard linked == true else { throw RecordStoreError.invalidOriginal }
        let tracked = try store.localOriginalURL(db, photo: photo.id)
        let url =
          if let tracked, !store.usesLegacyOriginalLocation(tracked, photo: photo.id) {
            tracked
          } else {
            store.receivedOriginalDestination(photo: photo.id)
          }
        let wasWaiting = try store.waitsForSyncOriginal(db, photo: photo.id)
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
            UPDATE local_photos SET state = 'available', path = ?, hash_checked_at = ?, last_use = ?,
              publication_version = publication_version + 1, backup_excluded = 0,
              confirmed_epoch = ?, needs_upload = 0, first_upload = NULL
            WHERE account_id = ? AND photo_id = ?
            """,
          arguments: [
            store.originalRelativePath(url, in: store.root), now, now, work.epoch, owner, photo.id,
          ])
        try store.endSyncPhotoWork(db, work: work)
        try db.execute(
          sql: """
            DELETE FROM outbox WHERE account_id = ? AND op = ? AND repair = 1
              AND replay_order IS NULL
            """, arguments: [owner, photo.saveID])
        if wasWaiting {
          try RecordStore.recordSyncProgress(db, owner: owner, atMs: now)
        } else if db.changesCount > 0 {
          try store.clearSyncWaitIfIdle(db)
        }
        return url
      }
      store.database.headRequests.noteOriginalProof(photo.id, owner: work.owner)
      try? DurableRecordFiles.remove(store.captureUploadProof(photo.id))
      try excludeSyncOriginal(store, photo: photo, file: url)
    }
    _ = try? await recordPreviewURL(photoID: photoID)
  }

  /// Releases only this attempt's lease after a completion or a recoverable failure.
  public func endSyncPhotoWork(_ work: RecordSyncPhotoWork) throws {
    try access { store in
      try store.write { db, _ in try store.endSyncPhotoWork(db, work: work) }
    }
  }

  /// Reads and verifies the original that may be shown or copied to the camera roll.
  public func syncOriginalURL(photoID: UUID) async throws -> URL {
    while true {
      let (photo, version) = try access { store in
        try store.read { db, _ in
          guard let photo = try store.syncPhoto(db, id: photoID.recordKey) else {
            throw RecordStoreError.notFound
          }
          return (photo, try store.syncOriginalVersion(db, photo: photo.id))
        }
      }
      let file = try await verifiedSyncOriginal(photo)
      try Task.checkCancellation()
      let unchanged = try access { store in
        try store.write { db, owner in
          guard try store.syncPhoto(db, id: photo.id) == photo else {
            throw RecordStoreError.notFound
          }
          guard try store.syncOriginalVersion(db, photo: photo.id) == version else { return false }
          if file == nil {
            try db.execute(
              sql: """
                UPDATE local_photos SET state = 'corrupt'
                WHERE account_id = ? AND photo_id = ? AND state = 'available'
                """, arguments: [owner, photo.id])
          } else {
            try db.execute(
              sql: "UPDATE local_photos SET last_use = ? WHERE account_id = ? AND photo_id = ?",
              arguments: [recordMilliseconds(.now), owner, photo.id])
          }
          return true
        }
      }
      if unchanged {
        guard let file else { throw RecordStoreError.invalidOriginal }
        return file
      }
    }
  }

  /// Snapshots the authorized file paths, then decodes and hashes originals off the storage actor.
  func verifiedSyncOriginal(_ photo: RecordSyncPhoto) async throws -> URL? {
    let paths = try access { store in try store.syncOriginalPaths(photo) }
    return await verifySyncOriginalFiles(paths, photo)
  }

  /// Verifies immutable file bytes off the storage actor.
  static func verifyOriginalFiles(_ paths: [URL], photo: RecordSyncPhoto) async -> URL? {
    await Task.detached {
      paths.first { url in
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return photo.matchesOriginal(bytes)
      }
    }.value
  }

  /// Reapplies unfinished backup metadata after an interrupted or failed file update.
  func retrySyncBackupExclusions() async throws {
    let pending = try access { store in
      try store.read { db, owner in
        try String.fetchAll(
          db,
          sql: """
            SELECT photo_id FROM local_photos WHERE account_id = ?
            AND needs_upload = 0 AND state = 'available' AND backup_excluded = 0
            """, arguments: [owner]
        ).compactMap { try store.syncPhoto(db, id: $0) }
      }
    }
    try await excludeConfirmedSyncOriginals(pending)
  }

  /// Marks verified files only while the original and the observed publication remain current.
  func excludeConfirmedSyncOriginals(_ photos: [RecordSyncPhoto]) async throws {
    for photo in photos {
      let version = try access { store in
        try store.read { db, _ in try store.syncOriginalVersion(db, photo: photo.id) }
      }
      guard let file = try await verifiedSyncOriginal(photo) else { continue }
      try Task.checkCancellation()
      try access { store in
        guard
          try store.read({ db, _ in
            try store.syncOriginalVersion(db, photo: photo.id) == version
          })
        else { return }
        try excludeSyncOriginal(store, photo: photo, file: file)
      }
    }
  }

  /// Records success only after the file's metadata has actually been updated.
  private func excludeSyncOriginal(_ store: RecordStore, photo: RecordSyncPhoto, file: URL) throws {
    let eligible = try store.read { db, owner in
      try store.syncPhoto(db, id: photo.id) == photo
        && Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM local_photos WHERE account_id = ? AND photo_id = ?
              AND needs_upload = 0 AND state = 'available' AND backup_excluded = 0)
            """, arguments: [owner, photo.id]) == true
    }
    guard eligible else { return }
    do {
      try setSyncBackupExclusion(file, true)
    } catch {
      return
    }
    try store.write { db, owner in
      try db.execute(
        sql: "UPDATE local_photos SET backup_excluded = 1 WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, photo.id])
    }
  }

}

extension RecordStorage {
  /// Removes prior process and session leases without changing the photo or outbox.
  package func clearAbandonedPhotoWork() throws {
    try access { store in
      try store.write { db, owner in
        try db.execute(
          sql:
            "DELETE FROM transfers WHERE account_id = ? AND (process_id IS NOT ? OR generation <> ?)",
          arguments: [owner, RecordStore.photoWorkProcess, store.ticket.generation])
      }
    }
  }
}

extension RecordStore {
  /// Distinguishes current leases from jobs left on disk by a previous launch.
  static let photoWorkProcess = UUID().recordKey

  /// Identifies the local file publication associated with an off-actor verification.
  func syncOriginalVersion(_ db: Database, photo: String) throws -> Int64? {
    try Int64.fetchOne(
      db, sql: "SELECT publication_version FROM local_photos WHERE account_id = ? AND photo_id = ?",
      arguments: [owner, photo])
  }

  /// Projects the original and a stable current association.
  func syncPhoto(_ db: Database, id: String) throws -> RecordSyncPhoto? {
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT f.sha256, f.byte_count, f.media_type, f.pixel_w, f.pixel_h, f.orientation,
            p.item_id, p.save_id, i.method = 'camera' AND i.save_id = p.save_id AS camera_capture
          FROM photos f JOIN item_photos p USING (account_id, photo_id)
          JOIN items i ON i.account_id = p.account_id AND i.item_id = p.item_id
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
    return RecordSyncPhoto(
      id: id, itemID: item, saveID: save, original: original, isCameraCapture: row["camera_capture"]
    )
  }

  /// Prefers the recorded original, with compatibility for legacy camera and download copies.
  func syncOriginalPaths(_ photo: RecordSyncPhoto) throws -> [URL] {
    try read { db, _ in
      guard try syncPhoto(db, id: photo.id) == photo,
        let photoID = UUID(uuidString: photo.id)
      else { return [] }
      let tracked = try localOriginalURL(db, photo: photo.id)
      if let tracked, !usesLegacyOriginalLocation(tracked, photo: photo.id) { return [tracked] }
      // Old versions could leave a camera copy alongside a downloaded copy. A download
      // can also be published before the transaction that records its path commits.
      let items = try String.fetchAll(
        db,
        sql:
          "SELECT item_id FROM item_photos WHERE account_id = ? AND photo_id = ? ORDER BY item_id",
        arguments: [owner, photo.id])
      let camera = items.compactMap(UUID.init(uuidString:)).map {
        CaptureFileName(itemID: $0, photoID: photoID).original(in: captures)
      }
      let legacy = camera + [receivedOriginalDestination(photo: photo.id)]
      return tracked.map { first in [first] + legacy.filter { $0.path != first.path } } ?? legacy
    }
  }

  /// Stores a new lease, superseding an interrupted transfer's former process.
  func startSyncPhotoWork(
    _ db: Database, photo: RecordSyncPhoto, epoch: String, atMs: Int64, upload: Bool
  ) throws -> RecordSyncPhotoWork {
    let id = UUID()
    try db.execute(
      sql: """
        INSERT INTO transfers (account_id, photo_id, direction, work_id, generation, started_at, process_id)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, photo_id) DO UPDATE SET
          direction = excluded.direction, work_id = excluded.work_id,
          generation = excluded.generation, started_at = excluded.started_at, process_id = excluded.process_id
        """,
      arguments: [
        owner, photo.id, upload ? "upload" : "download", id.recordKey,
        ticket.generation, atMs, Self.photoWorkProcess,
      ])
    return .init(id: id, owner: owner, epoch: epoch, photo: photo, upload: upload)
  }

  /// Rejects transfers superseded by a reset, a removal or a newer lease.
  func checkSyncPhotoWork(_ db: Database, work: RecordSyncPhotoWork) throws {
    guard work.owner == owner, try syncPosition(db).epoch == work.epoch,
      try syncPhoto(db, id: work.photo.id) == work.photo,
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM transfers WHERE account_id = ? AND photo_id = ?
            AND work_id = ? AND generation = ? AND process_id = ?)
          """,
        arguments: [
          owner, work.photo.id, work.id.recordKey, ticket.generation, Self.photoWorkProcess,
        ]) == true
    else { throw RecordSyncError.sessionChanged }
  }

  /// Deletes a completed lease without affecting any replacement work.
  func endSyncPhotoWork(_ db: Database, work: RecordSyncPhotoWork) throws {
    try db.execute(
      sql: """
        DELETE FROM transfers WHERE account_id = ? AND photo_id = ?
          AND work_id = ? AND generation = ? AND process_id = ?
        """,
      arguments: [
        owner, work.photo.id, work.id.recordKey, ticket.generation, Self.photoWorkProcess,
      ])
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
