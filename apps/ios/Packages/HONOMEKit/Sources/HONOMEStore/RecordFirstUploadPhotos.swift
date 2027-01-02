import Foundation
import GRDB
import HONOMEAPI

#if os(iOS)
  import UIKit
#endif

public struct RecordFirstUploadPhotos: Equatable, Sendable {
  /// Photos waiting for their first upload from another installation, including quiet photos.
  public let waitingElsewhere: Set<UUID>
  public let quietElsewhere: Set<UUID>
  public let lostHere: Set<UUID>
}

extension RecordStorage {
  public func observeFirstUploadPhotos() throws -> AsyncValueObservation<RecordFirstUploadPhotos> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.firstUploadPhotos(db)
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  public func firstUploadPhotos() throws -> RecordFirstUploadPhotos {
    try access { store in try store.read { db, _ in try store.firstUploadPhotos(db) } }
  }

  /// Silences the Days notice only for the photos still waiting after confirmation.
  public func quietFirstUploadPhotos(_ photos: Set<UUID>) throws {
    try access { store in
      try store.write { db, owner in
        let ids = String(decoding: try JSONEncoder().encode(photos.map(\.recordKey)), as: UTF8.self)
        try db.execute(
          sql: """
            UPDATE local_photos SET first_upload = 'quiet'
            WHERE account_id = :owner AND first_upload = 'pending'
              AND photo_id IN (SELECT value FROM json_each(:ids))
              AND photo_id IN (
                SELECT l.photo_id \(RecordStore.liveOriginalSQL)
                AND \(RecordStore.waitsForOtherInstallationSQL)
              )
            """, arguments: ["owner": owner, "ids": ids])
      }
    }
  }

  /// Use only after prepare has required an upload and finding a verified local file failed.
  package func noteUnrecoverableSyncUpload(_ work: RecordSyncPhotoWork) async throws {
    guard work.upload, await Self.protectedDataIsAvailable() else { return }
    let inspection = try access { store -> (Int64, [URL])? in
      guard try store.recoveryBatches().isEmpty else { return nil }
      let version = try store.read { db, _ -> Int64? in
        try store.checkSyncPhotoWork(db, work: work)
        guard FileManager.default.fileExists(atPath: store.captureUploadProof(work.photo.id).path)
        else { return nil }
        return try store.authoredPendingOriginalVersion(db, work: work)
      }
      guard let version else { return nil }
      return (version, try store.syncOriginalPaths(work.photo))
    }
    guard let (version, paths) = inspection, !paths.isEmpty else { return }
    let photo = work.photo
    let unrecoverable = await Task.detached {
      paths.allSatisfy { path in
        do {
          let data = try Data(contentsOf: path, options: .mappedIfSafe)
          guard OriginalPhoto.digest(data) == photo.original.sha256,
            let image = RecordImageFile(data)
          else { return true }
          return !image.isReadable(photo.isCameraCapture ? .camera : .selectedPhoto)
        } catch CocoaError.fileReadNoSuchFile {
          return true
        } catch CocoaError.fileNoSuchFile {
          return true
        } catch let error as POSIXError where error.code == .ENOENT {
          return true
        } catch {
          return false
        }
      }
    }.value
    guard unrecoverable, await Self.protectedDataIsAvailable() else { return }
    try Task.checkCancellation()
    try access { store in
      guard try store.recoveryBatches().isEmpty else { return }
      try store.write { db, owner in
        try store.checkSyncPhotoWork(db, work: work)
        guard try store.authoredPendingOriginalVersion(db, work: work) == version else { return }
        // Invalidate the former byte check only after every candidate was inspected.
        try db.execute(
          sql: """
            UPDATE local_photos SET state = 'corrupt', hash_checked_at = NULL,
              publication_version = publication_version + 1
            WHERE account_id = ? AND photo_id = ?
              AND (state <> 'corrupt' OR hash_checked_at IS NOT NULL)
            """, arguments: [owner, work.photo.id])
      }
    }
  }

  @MainActor private static func protectedDataIsAvailable() -> Bool {
    #if os(iOS)
      UIApplication.shared.isProtectedDataAvailable
    #else
      true
    #endif
  }
}

extension RecordStore {
  static let liveOriginalSQL = """
    FROM local_photos l JOIN item_photos p USING (account_id, photo_id)
    JOIN items i USING (account_id, item_id) JOIN memberships m USING (account_id, item_id)
    LEFT JOIN photo_sources s ON s.account_id = p.account_id AND s.photo_id = p.photo_id
    JOIN install n ON n.id = 1
    WHERE l.account_id = :owner
      AND NOT EXISTS (SELECT 1 FROM removed_items r
        WHERE r.account_id = p.account_id AND r.item_id = p.item_id)
    """

  // Legacy camera saves carry the installation on the item.
  private static let photoInstallationSQL = """
    coalesce(s.install_id, CASE WHEN i.method = 'camera' AND p.save_id = i.save_id THEN i.install_id END)
    """

  static let waitsForOtherInstallationSQL = """
    nullif(l.path, '') IS NULL AND \(photoInstallationSQL) <> n.install_id
    """

  private static let authoredPendingOriginalSQL = """
    \(photoInstallationSQL) = n.install_id AND l.needs_upload = 1 AND nullif(l.path, '') IS NOT NULL
    """

  private static let pendingOriginalRepairSQL = """
    EXISTS (SELECT 1 FROM outbox o WHERE o.account_id = p.account_id
      AND o.op = p.save_id AND o.repair = 1 AND o.receipt_epoch IS NULL)
    """

  func firstUploadPhotos(_ db: Database) throws -> RecordFirstUploadPhotos {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT l.photo_id, l.first_upload,
          (\(Self.waitsForOtherInstallationSQL)) AS elsewhere,
          (\(Self.authoredPendingOriginalSQL)
            AND l.state = 'corrupt' AND l.hash_checked_at IS NULL
            AND NOT EXISTS (SELECT 1 FROM transfers t
              WHERE t.account_id = l.account_id AND t.photo_id = l.photo_id AND t.direction = 'upload')
            AND \(Self.pendingOriginalRepairSQL)
          ) AS lost
        \(Self.liveOriginalSQL) AND l.first_upload IS NOT NULL
        """, arguments: ["owner": owner])
    var elsewhere: Set<UUID> = []
    var quiet: Set<UUID> = []
    var lost: Set<UUID> = []
    for row in rows {
      guard let photo = UUID(uuidString: row["photo_id"]) else { continue }
      if (row["elsewhere"] as Bool?) == true {
        elsewhere.insert(photo)
        if row["first_upload"] as String == "quiet" { quiet.insert(photo) }
      }
      if (row["lost"] as Bool?) == true,
        FileManager.default.fileExists(atPath: captureUploadProof(photo.recordKey).path)
      {
        lost.insert(photo)
      }
    }
    return .init(waitingElsewhere: elsewhere, quietElsewhere: quiet, lostHere: lost)
  }

  func rememberPendingCapture(_ capture: CaptureContext) throws {
    guard capture.installID != nil else { return }
    try rememberPendingPhotoUploads([capture.photoID])
  }

  /// Call after commit under the same records lock. At launch, scan all pending local originals.
  func rememberPendingPhotoUploads(_ photos: [UUID]? = nil) throws {
    var arguments: StatementArguments = ["owner": owner]
    var selection = ""
    if let photos {
      guard !photos.isEmpty else { return }
      let keys = String(decoding: try JSONEncoder().encode(photos.map(\.recordKey)), as: UTF8.self)
      arguments += ["photos": keys]
      selection = "AND l.photo_id IN (SELECT value FROM json_each(:photos))"
    }
    let proofs = try read { db, _ in
      try String.fetchAll(
        db,
        sql: """
          SELECT DISTINCT l.photo_id \(Self.liveOriginalSQL)
          AND \(Self.authoredPendingOriginalSQL) \(selection)
          """, arguments: arguments
      ).compactMap { photo -> URL? in
        guard UUID(uuidString: photo) != nil else { return nil }
        let proof = captureUploadProof(photo)
        guard !FileManager.default.fileExists(atPath: proof.path) else { return nil }
        do {
          guard let original = try localOriginalURL(db, photo: photo),
            (try? original.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
          else { return nil }
          return proof
        } catch RecordStoreError.invalidOriginal {
          return nil
        }
      }
    }
    guard !proofs.isEmpty else { return }
    let folder = captureUploadProofDirectory
    try DurableRecordFiles.directory(folder)
    // The DB's installation ID can be restored from a backup.
    try DurableRecordFiles.excludeSyncBackup(folder, excluded: true)
    for proof in proofs { try Data().write(to: proof, options: .atomic) }
  }

  func captureUploadProof(_ photo: String) -> URL {
    captureUploadProofDirectory.appending(path: photo)
  }

  private var captureUploadProofDirectory: URL {
    previewDirectory.appending(path: "CaptureUploadProof", directoryHint: .isDirectory)
  }

  /// Cleans up proof left by a removed photo without making removal depend on extra files.
  func pruneCaptureUploadProofs() throws {
    let files = try DurableRecordFiles.contents(captureUploadProofDirectory)
    guard !files.isEmpty else { return }
    let pending = try read { db, _ in
      try Set(
        String.fetchAll(
          db,
          sql: """
            SELECT l.photo_id FROM local_photos l JOIN item_photos p USING (account_id, photo_id)
            WHERE l.account_id = ? AND l.needs_upload = 1
              AND NOT EXISTS (SELECT 1 FROM removed_items r
                WHERE r.account_id = p.account_id AND r.item_id = p.item_id)
            """, arguments: [owner]))
    }
    for file in files where !pending.contains(file.lastPathComponent) {
      try DurableRecordFiles.remove(file)
    }
  }

  /// Requires a tracked original and the outstanding repair of that exact save.
  fileprivate func authoredPendingOriginalVersion(_ db: Database, work: RecordSyncPhotoWork) throws
    -> Int64?
  {
    guard try localOriginalURL(db, photo: work.photo.id) != nil else { return nil }
    return try Int64.fetchOne(
      db,
      sql: """
        SELECT l.publication_version \(Self.liveOriginalSQL)
        AND l.photo_id = :photo AND i.item_id = :item AND p.save_id = :save
        AND \(Self.authoredPendingOriginalSQL) AND \(Self.pendingOriginalRepairSQL)
        """,
      arguments: [
        "owner": owner, "photo": work.photo.id, "item": work.photo.itemID,
        "save": work.photo.saveID,
      ])
  }
}
