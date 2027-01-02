import Foundation
import GRDB
import HONOMEAPI

/// An isolated tree awaiting deletion replay and a complete receive for the same account.
public struct RecordRecoveryBatch: Equatable, Sendable {
  let tree: URL
  let owner: UUID

  public var id: String { tree.lastPathComponent }
}

/// A readable tombstone that must be sent before asking for the account's complete history.
public struct RecoveredRemoval: Equatable, Sendable {
  public let itemID: String
  public let operationID: String
  public let photoID: String?
  public let removedAtMs: Int64
  public let acceptedAtMs: Int64?
  public let raw: Data?
}

extension RecordStore {
  /// Reconciles active captures before initiating network work.
  func recoverOnLaunch() throws -> RecordRecovery {
    try database.recordsLock.withLock {
      let cleanup = try removeRetiredOriginals()
      let result = try scanActive()
      if !cleanup.isEmpty {
        try write { db, owner in
          for photo in cleanup {
            try db.execute(
              sql:
                "DELETE FROM local_photos WHERE account_id = ? AND photo_id = ? AND state = 'cleanup'",
              arguments: [owner, photo])
          }
        }
      }
      try? rememberPendingPhotoUploads()
      try? pruneCaptureUploadProofs()
      return result
    }
  }

  /// Finds only isolated trees belonging to this authenticated account.
  func recoveryBatches() throws -> [RecordRecoveryBatch] {
    try read { _, _ in () }
    let batches = try isolatedTrees().filter { path in
      !FileManager.default.fileExists(atPath: completionMarker(in: path).path)
    }.map { RecordRecoveryBatch(tree: $0, owner: ownerID) }
    return try batches.filter { batch in
      if FileManager.default.fileExists(atPath: captureFolder(in: batch.tree).path) { return true }
      if try !RecordSaveFiles(root: batch.tree, owner: owner).entries().isEmpty { return true }
      if try !recoveryRemovals(in: batch).isEmpty { return true }
      guard let archive = try archivedDatabase(batch) else { return false }
      return try !archivedQueue(archive).isEmpty
        || !archivedOriginals(archive, in: batch.tree).isEmpty
        || recordDraftTables.contains { table in
          try table != .capture && hasArchivedDrafts(archive, table: table)
        }
    }
  }

  /// Lists isolated recording trees, including ones with an unfinished discard.
  func isolatedTrees() throws -> [URL] {
    try DurableRecordFiles.contents(root.deletingLastPathComponent()).filter { path in
      path.pathExtension == "records"
        && (path.lastPathComponent.hasPrefix("honome.unreadable-")
          || path.lastPathComponent.hasPrefix("honome.lost-"))
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  /// Associates completion with the owner and batch, independently of the active database.
  private func completionMarker(in tree: URL) -> URL {
    tree.appending(path: owner + ".reconciled")
  }

  /// Reads old removals first. Unreadable rows stay isolated for manual recovery.
  func recoveryRemovals(in batch: RecordRecoveryBatch) throws -> [RecoveredRemoval] {
    try requireBatch(batch)
    let fromFiles = try recoverySaveFileRemovals(in: batch.tree)
    var removals = Dictionary(
      fromFiles.map { ($0.operationID, $0) }, uniquingKeysWith: { a, _ in a })
    if let archive = try archivedDatabase(batch) {
      for removal in try archivedRemovals(archive) where removals[removal.operationID] == nil {
        removals[removal.operationID] = removal
      }
    }
    return removals.values.sorted {
      ($0.removedAtMs, $0.operationID) < ($1.removedAtMs, $1.operationID)
    }
  }

  private func archivedRemovals(_ archive: DatabaseQueue) throws -> [RecoveredRemoval] {
    return try recoverableRead(archive) { db in
      guard try db.tableExists("removed_items") else { return [] }
      return try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM removed_items WHERE account_id = ? ORDER BY removed_at, op
          """, arguments: [owner]
      ).map { row in
        let op: String = row["op"]
        let raw =
          try recoverableRead {
            try Data.fetchOne(
              db,
              sql: """
                SELECT body FROM outbox WHERE account_id = ? AND op = ?
                UNION ALL SELECT raw FROM inbox WHERE account_id = ? AND op = ? AND raw IS NOT NULL
                LIMIT 1
                """, arguments: [owner, op, owner, op])
          } ?? nil
        return RecoveredRemoval(
          itemID: row["item_id"], operationID: op, photoID: row["photo_id"],
          removedAtMs: row["removed_at"], acceptedAtMs: row["accepted_at"], raw: raw)
      }
    } ?? []
  }

  /// Completes an isolated batch after its removals were sent and a complete receive was applied.
  /// Matching originals are attached, complete pending saves are restored, and remaining originals
  /// become queued drafts. The old bytes stay isolated until the active DB transaction commits.
  func reconcile(
    _ batch: RecordRecoveryBatch, writeDraftIsOpen: Bool = false,
    saveFileCheckpoint: (SaveFileRecoveryPoint) throws -> Void = { _ in }
  ) throws -> RecordRecovery {
    try database.recordsLock.withLock {
      try requireBatch(batch)
      let archive = try archivedDatabase(batch)
      let removals = try reconciledRemovals(in: batch)
      let folder = captureFolder(in: batch.tree)
      let tracked: [CaptureFileName: URL] =
        try archive.map { archive in
          let discarded = try read { db, _ in
            try Set(
              String.fetchAll(
                db,
                sql: """
                  SELECT item_id FROM removed_items WHERE account_id = ?
                  UNION SELECT item_id FROM drafts WHERE account_id = ? AND status = 'discarded'
                  """, arguments: [owner, owner]))
          }
          return try archivedOriginals(archive, in: batch.tree, discarding: discarded)
        } ?? [:]
      let scanned = try captureFiles(in: folder).compactMap { url in
        CaptureFileName(url).map { ($0, url) }
      }
      let originals = Dictionary(uniqueKeysWithValues: scanned).merging(tracked) { _, tracked in
        tracked
      }
      var damaged: [UUID] = []
      for name in originals.keys.sorted(by: { $0.stem < $1.stem }) {
        guard let original = originals[name] else { continue }
        do {
          let oldStatus = try archive.flatMap { archive in
            try recoverableRead(archive) { db in try self.draftStatus(db, name: name) } ?? nil
          }
          let current = try read { db, _ in try disposition(db, name: name) }
          if removals.contains(name.item) || oldStatus == "discarded" || current.discard {
            try removeIsolated(name, original: original, in: folder)
            continue
          }
          if current.conflict || current.status == "damaged" {
            damaged.append(name.photoID)
            continue
          }
          // Unreadable archived preview metadata does not invalidate the original.
          let oldDraft = try archive.flatMap { archive in
            try recoverableRead(archive) { db in
              do { return try draftRow(db, name: name)?.draft } catch let error where damage(error)
              { return nil }
            } ?? nil
          }
          let (manifest, bytes) = try isolatedOriginal(name, at: original, sidecarFolder: folder)
          let destination = try read { db, _ in
            if let active = try localOriginalURL(db, photo: name.photo),
              !usesLegacyOriginalLocation(active, photo: name.photo)
            {
              return active
            }
            return root.appending(path: originalRelativePath(original, in: batch.tree))
          }
          let saved: UUID?
          if let saveID = current.saved {
            try write { db, _ in
              try verifyAttachedPhoto(manifest, in: db)
              try trackOriginal(name.photo, file: destination, atMs: manifest.context.atMs, in: db)
            }
            saved = saveID
          } else if let archive,
            let restored = try restoreArchivedSave(archive, capture: manifest, at: destination)
          {
            saved = restored
          } else {
            let preserved = oldDraft
            let sameBytes = preserved?.capture.photo == manifest.photo
            let auxiliary: [(String, [Row])]
            if sameBytes, let archive {
              auxiliary =
                try recoverableRead(archive) { db in
                  try auxiliaryRows(db, for: name)
                } ?? []
            } else {
              auxiliary = []
            }
            try write { db, _ in
              if try draftRow(db, name: name) == nil {
                let draft = RecordDraft(
                  capture: manifest, revision: sameBytes ? preserved?.revision ?? 0 : 0,
                  preview: sameBytes ? preserved?.preview : nil,
                  suppressAutomaticRoll: !sameBytes || (preserved?.suppressAutomaticRoll ?? false),
                  fix: sameBytes ? preserved?.fix : nil,
                  locationRevision: sameBytes ? preserved?.locationRevision ?? 0 : 0,
                  finderRegion: sameBytes ? preserved?.finderRegion : nil)
                try insertDraft(draft, status: "recovered", in: db)
                for (table, rows) in auxiliary {
                  for row in rows { try importRow(row, table: table, in: db) }
                }
              }
              try trackOriginal(name.photo, file: destination, atMs: manifest.context.atMs, in: db)
            }
            saved = nil
          }
          try publishRecovered(manifest, bytes: bytes, savedID: saved, at: destination)
          try removeIsolated(name, original: original, in: folder)
        } catch let error where damage(error) {
          damaged.append(name.photoID)
        }
      }
      let queueDone = try archive.map { try restoreRemainingQueue($0) } ?? true
      let saveFilesDone = try restoreRecoverySaveFiles(
        in: batch.tree, checkpoint: saveFileCheckpoint)
      let draftsDone =
        try archive.map {
          try restoreArchivedDrafts($0, batchID: batch.id, writeDraftIsOpen: writeDraftIsOpen)
        } ?? true
      if damaged.isEmpty, queueDone, draftsDone, saveFilesDone {
        try DurableRecordFiles.replace(Data(), at: completionMarker(in: batch.tree))
      }
      let result = try scanActive()
      return .init(drafts: result.drafts, damagedPhotoIDs: result.damagedPhotoIDs + damaged)
    }
  }

  /// Refuses isolated adoption until the current DB has applied the complete receive and removals.
  private func reconciledRemovals(in batch: RecordRecoveryBatch) throws -> Set<String> {
    let removals = try recoveryRemovals(in: batch)
    return try read { db, _ in
      guard
        try Bool.fetchOne(
          db,
          sql: """
            SELECT initial_done FROM sync_state WHERE account_id = ?
            """, arguments: [owner]) == true
      else { throw RecordStoreError.recoveryNotReady }
      return try Set(
        removals.compactMap { removal in
          if try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (
                SELECT 1 FROM removed_items r WHERE r.account_id = ? AND r.item_id = ?
                  AND r.accepted_at IS NOT NULL AND NOT EXISTS (
                    SELECT 1 FROM outbox o JOIN outbox_items x USING (account_id, op)
                    WHERE x.account_id = r.account_id AND x.item_id = r.item_id
                      AND o.kind = 'remove' AND o.receipt_epoch IS NULL))
              """, arguments: [owner, removal.itemID]) == true
          {
            return removal.itemID
          }
          guard
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND kind = 'voidRemove'
                  AND applied = 1 AND item_id = ?)
                """, arguments: [owner, removal.operationID, removal.itemID]) == true
          else { throw RecordStoreError.recoveryNotReady }
          return nil
        })
    }
  }

  /// Checks draft and orphan bytes while leaving saved originals for demand-driven verification.
  private func scanActive() throws -> RecordRecovery {
    let paths = try DurableRecordFiles.contents(captures)
    for path in paths where path.pathExtension == "pending" { try DurableRecordFiles.remove(path) }
    let files = Dictionary(
      grouping: paths.filter {
        ["original", "json"].contains($0.pathExtension)
      }.compactMap { url in CaptureFileName(url).map { ($0, url.pathExtension) } }, by: \.0)
    let states = try read { db, _ in
      var names = Set(files.keys)
      names.formUnion(try draftNames(db))
      return try names.sorted { $0.stem < $1.stem }.map { name in
        let flags = try disposition(db, name: name)
        let tracked: URL? =
          if flags.saved != nil || flags.status != nil {
            try localOriginalURL(db, photo: name.photo)
          } else { nil }
        return (name, flags.discard, flags.saved, flags.status, flags.conflict, tracked)
      }
    }

    var ready: [(RecordDraft, Bool)] = []
    var orphans: [RecordDraft] = []
    var damaged: Set<UUID> = []
    for (name, discard, saved, status, conflict, tracked) in states {
      let scanned = files[name]?.contains { $0.1 == "original" } == true
      let original = tracked ?? name.original(in: captures)
      if discard {
        try finishDiscard(name, in: captures)
        continue
      }
      if let saved {
        // The sidecar repair needs only its metadata and the authoritative save ID.
        if scanned || FileManager.default.fileExists(atPath: original.path) {
          try repairSavedSidecar(name, saved: saved)
        } else {
          try DurableRecordFiles.remove(name.sidecar(in: captures))
        }
        continue
      }
      if conflict || status == "damaged" {
        damaged.insert(name.photoID)
        if conflict, status != nil, status != "damaged" { try markDamaged(name) }
        continue
      }
      if !scanned && status == nil {
        try DurableRecordFiles.remove(name.sidecar(in: captures))
        continue
      }
      do {
        let draft = try read { db, _ in try draftRow(db, name: name)?.draft }
        let sidecar: ProtectedCapture?
        do { sidecar = try readSidecar(name, in: captures) } catch let error
          where draft != nil && damage(error)
        { sidecar = nil }
        if let draft {
          _ = try verifiedOriginal(draft.capture, at: original)
          if sidecar != draft.capture { try writeSidecar(draft.capture, in: captures) }
          ready.append((draft, status == "editing"))
        } else {
          let manifest: ProtectedCapture
          if let sidecar {
            _ = try verifiedOriginal(sidecar, at: original)
            manifest = sidecar
          } else {
            (manifest, _) = try isolatedOriginal(name, at: original, sidecarFolder: captures)
            try writeSidecar(manifest, in: captures)
          }
          let copy = ProtectedCapture(
            version: 1, ownerID: ownerID, context: manifest.context, photo: manifest.photo,
            savedID: nil)
          orphans.append(
            .init(capture: copy, suppressAutomaticRoll: manifest.savedID != nil || sidecar == nil))
        }
      } catch let error where damage(error) {
        damaged.insert(name.photoID)
        if status != nil { try markDamaged(name) }
      }
    }

    for draft in orphans.sorted(by: newerDraft) {
      let editing = !ready.contains { $0.1 }
      try insertProtectedDraft(draft, status: editing ? "editing" : "recovered")
      ready.append((draft, editing))
    }
    let drafts = ready.sorted { a, b in
      if a.1 != b.1 { return a.1 }
      return newerDraft(a.0, b.0)
    }.map(\.0)
    return .init(drafts: drafts, damagedPhotoIDs: damaged.sorted { $0.uuidString < $1.uuidString })
  }

  /// Finds draft names even when the original and its sidecar have disappeared.
  private func draftNames(_ db: Database) throws -> [CaptureFileName] {
    try Row.fetchAll(
      db,
      sql: """
        SELECT item_id, photo_id FROM drafts WHERE account_id = ?
        UNION
        SELECT r.item_id, r.photo_id FROM removed_items r JOIN local_photos l USING (account_id, photo_id)
        WHERE r.account_id = ?
        """, arguments: [owner, owner]
    ).compactMap { row in
      guard let item = UUID(uuidString: row["item_id"]),
        let photo = UUID(uuidString: row["photo_id"])
      else { return nil }
      return CaptureFileName(itemID: item, photoID: photo)
    }
  }

  /// Orders candidates by capture time and then by stable item ID.
  private func newerDraft(_ a: RecordDraft, _ b: RecordDraft) -> Bool {
    let first = a.capture.context
    let second = b.capture.context
    if first.atMs != second.atMs { return first.atMs > second.atMs }
    return first.name.item < second.name.item
  }

  /// Keeps damaged bytes and the original metadata while releasing the editing slot.
  private func markDamaged(_ name: CaptureFileName) throws {
    try write { db, _ in
      try db.execute(
        sql:
          "UPDATE drafts SET status = 'damaged' WHERE account_id = ? AND item_id = ? AND photo_id = ?",
        arguments: [owner, name.item, name.photo])
      try db.execute(
        sql: "UPDATE local_photos SET state = 'corrupt' WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, name.photo])
    }
  }

  /// Repairs an interrupted post-save annotation without decoding the original.
  private func repairSavedSidecar(_ name: CaptureFileName, saved: UUID) throws {
    do {
      if let sidecar = try readSidecar(name, in: captures), sidecar.savedID != saved {
        try writeSidecar(sidecar.saved(as: saved), in: captures)
      }
    } catch let error where damage(error) || StoreError.shouldRetryOpening(error) {
      // A malformed or temporarily unavailable sidecar cannot invalidate the committed record.
    }
  }

  /// Returns a deterministic listing containing final capture originals only.
  private func captureFiles(in folder: URL) throws -> [URL] {
    try DurableRecordFiles.contents(folder).filter { $0.pathExtension == "original" }.sorted {
      $0.lastPathComponent < $1.lastPathComponent
    }
  }

  /// Supplements the camera scan with originals the archive can still identify by path.
  private func archivedOriginals(
    _ archive: DatabaseQueue, in tree: URL, discarding: Set<String> = []
  ) throws -> [CaptureFileName: URL] {
    try recoverableRead(archive) { db in
      let hasSaveGroup = try db.columns(in: "local_photos").contains { $0.name == "save_group" }
      let rows = try Row.fetchAll(
        db,
        sql: """
          WITH candidates AS (
            SELECT item_id, photo_id, status = 'discarded' AS retired FROM drafts WHERE account_id = :owner
            UNION SELECT item_id, photo_id, 0 FROM item_photos WHERE account_id = :owner
            UNION SELECT item_id, photo_id, 1 FROM removed_items
              WHERE account_id = :owner AND photo_id IS NOT NULL
          )
          SELECT c.* FROM candidates c
          \(hasSaveGroup ? """
            WHERE NOT EXISTS (SELECT 1 FROM local_photos l WHERE l.account_id = :owner
              AND l.photo_id = c.photo_id AND l.save_group IS NOT NULL)
            """ : "")
          ORDER BY retired, item_id, photo_id
          """, arguments: ["owner": owner])
      var originals: [URL: (name: CaptureFileName, retired: Bool)] = [:]
      for row in rows {
        guard let item = UUID(uuidString: row["item_id"]),
          let photo = UUID(uuidString: row["photo_id"]),
          let url = try localOriginalURL(db, photo: photo.recordKey, in: tree)
        else { continue }
        // Received copies are already synced. The camera scan handles its own legacy files.
        guard !usesLegacyOriginalLocation(url, photo: photo.recordKey, in: tree) else { continue }
        let retired = (row["retired"] as Bool) || discarding.contains(item.recordKey)
        if let previous = originals[url] {
          // A removal received after quarantine does not retire another archived reference.
          guard previous.retired && !retired else { continue }
        } else {
          do {
            _ = try url.resourceValues(forKeys: [.isRegularFileKey])
          } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
          {
            continue
          }
        }
        originals[url] = (.init(itemID: item, photoID: photo), retired)
      }
      return Dictionary(uniqueKeysWithValues: originals.map { ($0.value.name, $0.key) })
    } ?? [:]
  }

  /// Looks up a draft state without decoding its possibly damaged metadata.
  private func draftStatus(_ db: Database, name: CaptureFileName) throws -> String? {
    try String.fetchOne(
      db, sql: "SELECT status FROM drafts WHERE account_id = ? AND item_id = ? AND photo_id = ?",
      arguments: [owner, name.item, name.photo])
  }

  /// Determines an original's relationship, giving a removal precedence over any live row.
  private func disposition(
    _ db: Database, name: CaptureFileName
  ) throws -> (discard: Bool, saved: UUID?, status: String?, conflict: Bool) {
    if try removed(db, name: name) { return (true, nil, nil, false) }
    let status = try draftStatus(db, name: name)
    let saved = try savedID(db, name: name)
    if saved == nil,
      try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ?)",
        arguments: [owner, name.item]) == true
    {
      return (false, nil, status, true)
    }
    return (status == "discarded", saved, status, false)
  }

  /// Refuses to bind a file whose bytes disagree with an already-received record.
  func verifyAttachedPhoto(_ manifest: ProtectedCapture, in db: Database) throws {
    let row = try Row.fetchOne(
      db,
      sql: """
        SELECT sha256, byte_count FROM photos WHERE account_id = ? AND photo_id = ?
        """, arguments: [owner, manifest.context.name.photo])
    guard let row, row["sha256"] as String == manifest.photo.sha256,
      row["byte_count"] as Int == manifest.photo.byteCount
    else { throw RecordStoreError.invalidOriginal }
  }

  /// Enforces the authenticated account and storage root of an isolated batch.
  private func requireBatch(_ batch: RecordRecoveryBatch) throws {
    try read { _, _ in () }
    guard batch.owner == ownerID,
      batch.tree.deletingLastPathComponent().standardizedFileURL
        == root.deletingLastPathComponent().standardizedFileURL
    else { throw RecordStoreError.wrongSession }
  }

  /// Opens the archived database in read-only mode when it survived enough to read.
  private func archivedDatabase(_ batch: RecordRecoveryBatch) throws -> DatabaseQueue? {
    let path = batch.tree.deletingPathExtension()
    guard path.pathExtension == "sqlite", FileManager.default.fileExists(atPath: path.path) else {
      return nil
    }
    var configuration = Configuration()
    configuration.readonly = true
    return try recoverableRead {
      try DatabaseQueue(path: path.path, configuration: configuration)
    }
  }

  /// Reads from a damaged database only while the requested rows are still accessible.
  private func recoverableRead<T>(_ archive: DatabaseQueue, read: (Database) throws -> T) throws
    -> T?
  {
    try recoverableRead { try archive.read(read) }
  }

  /// Separates structural corruption from temporarily inaccessible files.
  private func recoverableRead<T>(_ read: () throws -> T) throws -> T? {
    do { return try read() } catch let error as DatabaseError
      where [
        ResultCode.SQLITE_CORRUPT, .SQLITE_NOTADB, .SQLITE_ERROR,
      ].contains(error.resultCode)
    { return nil }
  }

  /// Prefers the isolated sidecar and falls back to EXIF plus file time where it is unavailable.
  private func isolatedOriginal(_ name: CaptureFileName, at path: URL, sidecarFolder: URL) throws
    -> (
      ProtectedCapture, Data
    )
  {
    let bytes = try Data(contentsOf: path, options: .mappedIfSafe)
    let image = try CaptureImage(bytes, decode: true)
    let metadata: ProtectedCapture?
    do { metadata = try readSidecar(name, in: sidecarFolder) } catch is DecodingError {
      metadata = nil
    }
    if let metadata {
      guard metadata.photo == image.photo else { throw RecordStoreError.invalidOriginal }
      return (
        .init(
          version: 1, ownerID: ownerID, context: metadata.context, photo: image.photo, savedID: nil),
        bytes
      )
    }
    guard
      let fileTime = try path.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
    else {
      throw RecordStoreError.invalidCapture
    }
    guard let build, !build.version.isEmpty, build.number > 0,
      let installID = try read({ db, _ in
        try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1")
          .flatMap(UUID.init(uuidString:))
      })
    else { throw RecordStoreError.unavailable }
    guard let file = RecordImageFile(bytes) else { throw RecordStoreError.invalidOriginal }
    let context = CaptureContext.recovering(
      name, metadata: file.metadata, modifiedAt: fileTime, build: build, installID: installID)
    return (
      .init(version: 1, ownerID: ownerID, context: context, photo: image.photo, savedID: nil), bytes
    )
  }

  /// Copies a verified isolated file after commit, keeping the old original until the active copy is durable.
  private func publishRecovered(
    _ manifest: ProtectedCapture, bytes: Data, savedID: UUID?, at destination: URL
  ) throws {
    let name = manifest.context.name
    if let existing = try readSidecar(name, in: captures) {
      guard existing.photo == manifest.photo else { throw RecordStoreError.conflictingCapture }
      try publishCapture(existing, bytes: bytes, in: captures, at: destination)
    } else {
      try publishCapture(
        savedID.map { manifest.saved(as: $0) } ?? manifest, bytes: bytes, in: captures,
        at: destination)
    }
  }

  /// Removes isolated files only after reconciliation or a known discard.
  private func removeIsolated(_ name: CaptureFileName, original: URL, in folder: URL) throws {
    try removeOriginalFile(original)
    let camera = name.original(in: folder)
    if camera.path != original.path { try DurableRecordFiles.remove(camera) }
    try DurableRecordFiles.remove(name.sidecar(in: folder))
    if FileManager.default.fileExists(atPath: folder.path) {
      try DurableRecordFiles.syncDirectory(folder)
    }
  }

  /// Allows recovery to keep scanning after one malformed capture rather than burying other originals.
  private func damage(_ error: any Error) -> Bool {
    if let error = error as? RecordStoreError {
      return [.invalidCapture, .invalidOriginal, .conflictingCapture].contains(error)
    }
    if let error = error as? CocoaError {
      return [.fileReadNoSuchFile, .fileNoSuchFile, .fileReadCorruptFile].contains(error.code)
    }
    return error is DecodingError || error is RowDecodingError
  }
}

/// An unconfirmed save and the rows necessary to re-enqueue its original commands.
private struct ArchivedSave {
  let saveID: UUID
  let rows: [(table: String, rows: [Row])]
}

/// Keeps corruption in the isolated database distinct from faults in the active database.
private enum ArchivedProjectionError: Error { case unreadable }

extension RecordStore {
  private func restoreArchivedDrafts(
    _ archive: DatabaseQueue, batchID: String, writeDraftIsOpen: Bool
  ) throws -> Bool {
    var complete = true
    for table in recordDraftTables {
      switch table {
      case .capture:
        break  // Camera drafts are recovered with their verified originals.
      case .itemEdit, .mealMemo:
        try restoreEditDrafts(archive, table: table)
      case .write:
        if try !restoreWriteDraft(archive, batchID: batchID, editorOpen: writeDraftIsOpen) {
          complete = false
        }
      case .pick:
        // Leave the archive eligible until the picker can restore drafts with their files.
        if try hasArchivedDrafts(archive, table: table) { complete = false }
      }
    }
    return complete
  }

  /// Discovers draft-only archives without opening payload pages.
  private func hasArchivedDrafts(_ archive: DatabaseQueue, table: RecordDraftTable) throws -> Bool {
    try recoverableRead(archive) { db in
      guard try db.tableExists(table.rawValue) else { return false }
      if table == .pick { return try table.hasActiveRows(db, owner: owner) }
      return try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM \(table.rawValue) WHERE account_id = ?)",
        arguments: [owner]) == true
    } ?? true
  }

  /// Finds row IDs separately so a damaged payload cannot hide the following draft.
  private func archivedDraftRows(_ archive: DatabaseQueue, table: RecordDraftTable) throws -> [Row]
  {
    let name = table.rawValue
    var rowIDs: Set<Int64> = []
    func collectRowIDs(_ db: Database, sql: String) throws {
      let rows = try Int64.fetchCursor(db, sql: sql, arguments: [owner])
      while let rowID = try rows.next() { rowIDs.insert(rowID) }
    }
    let indexed: Void? = try recoverableRead(archive) { db in
      guard try db.tableExists(name) else { return }
      try collectRowIDs(
        db,
        sql: """
          SELECT rowid FROM \(name) INDEXED BY sqlite_autoindex_\(name)_1
          WHERE account_id = ?
          """)
    }
    if indexed == nil {
      _ = try recoverableRead(archive) { db in
        try collectRowIDs(db, sql: "SELECT rowid FROM \(name) NOT INDEXED WHERE account_id = ?")
      }
    }
    return try rowIDs.sorted().compactMap { rowID in
      try recoverableRead(archive) { db in
        try Row.fetchOne(
          db,
          sql: """
            SELECT * FROM \(name) NOT INDEXED
            WHERE rowid = ? AND account_id = ?
            """, arguments: [rowID, owner])
      } ?? nil
    }
  }

  private func restoreEditDrafts(_ archive: DatabaseQueue, table: RecordDraftTable) throws {
    let drafts = try archivedDraftRows(archive, table: table)
    guard !drafts.isEmpty else { return }
    try authenticatedWrite { db, _ in
      for draft in drafts {
        do {
          if table == .mealMemo {
            try restoreMealMemoDraft(db, row: draft)
          } else {
            try restoreItemEditDraft(db, row: draft)
          }
        } catch is RowDecodingError {
          // Keep a malformed envelope in the isolated database.
        }
      }
    }
  }

  private func restoreWriteDraft(
    _ archive: DatabaseQueue, batchID: String, editorOpen: Bool
  ) throws -> Bool {
    guard let row = try archivedDraftRows(archive, table: .write).first else { return true }
    do {
      guard let payload: Data = try row.decode(forColumn: "payload"),
        let updatedAt: Int64 = try row.decode(forColumn: "updated_at")
      else { return true }
      return try authenticatedWrite { db, _ in
        let restored = try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (
              SELECT 1 FROM write_drafts d, json_each(d.recovered_batches) b
              WHERE d.account_id = ? AND b.value = ?)
            """, arguments: [owner, batchID])
        if restored == true { return true }
        guard !editorOpen else { return false }
        let current = try writeDraftRow(db)
        guard (current?["payload"] as Data?) == nil else { return false }
        let draft = try? StoredWriteDraft.read(row)
        let shops: [Row] =
          try recoverableRead(archive) { source in
            try Set(draft?.payload.shopReferences ?? []).flatMap { shop in
              try recoverableRead {
                try Row.fetchAll(
                  source, sql: "SELECT * FROM shops WHERE account_id = ? AND shop_id = ?",
                  arguments: [owner, shop])
              } ?? []
            }
          } ?? []
        for shop in shops { try importRow(shop, table: "shops", in: db) }
        let nextRevision = try nextDraftCounter(current?["revision"] ?? 0)
        if let draft, let measurement = draft.payload.measurementItemID {
          let fixes =
            try recoverableRead(archive) { source in
              try Row.fetchAll(
                source, sql: "SELECT * FROM pending_fixes WHERE account_id = ? AND item_id = ?",
                arguments: [owner, measurement.recordKey])
            } ?? []
          // The archived item identity can already be in use on the original phone.
          let item = try UUID.recordID(atMs: recordMilliseconds(.now))
          var rekeyed = draft.payload
          rekeyed.measurementItemID = item
          try setWriteDraft(db, payload: rekeyed, revision: nextRevision, updatedAt: updatedAt)
          for fix in fixes {
            try importRow(fix, table: "pending_fixes", in: db, replacingItem: item.recordKey)
          }
        } else {
          try setWriteDraft(db, bytes: payload, revision: nextRevision, updatedAt: updatedAt)
        }
        try db.execute(
          sql: """
            UPDATE write_drafts SET recovered_batches = json_insert(recovered_batches, '$[#]', ?)
            WHERE account_id = ?
            """, arguments: [batchID, owner])
        return true
      }
    } catch is RowDecodingError {
      // Preserve an unreadable envelope in the archive.
      return true
    }
  }

  /// Reads queued commands still available in the isolated database.
  private func archivedQueue(_ archive: DatabaseQueue) throws -> [Row] {
    try recoverableRead(archive) { db in
      guard try db.tableExists("outbox") else { return [] }
      return try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM outbox WHERE account_id = ?
          ORDER BY CASE WHEN kind IN (\(Self.itemCreationKindsSQL)) THEN 0
            WHEN kind IN ('edit', 'mealMemo') THEN 2 ELSE 1 END,
            coalesce(replay_order, accepted_seq) IS NULL, coalesce(replay_order, accepted_seq), enqueued_at, op
          """,
        arguments: [owner])
    } ?? []
  }

  /// Reinstates fully readable remaining commands whose dependencies are active after the receive.
  private func restoreRemainingQueue(_ archive: DatabaseQueue) throws -> Bool {
    let queued = try archivedQueue(archive).filter {
      !$0.hasColumn("save_group") || ($0["save_group"] as String?) == nil
    }
    let byOperation = Dictionary(uniqueKeysWithValues: queued.map { ($0["op"] as String, $0) })
    let pairedPlaces = try Set(
      queued.compactMap { row -> String? in
        guard let body = try command(row) else { return nil }
        return body["pairedPlaceId"] as? String
      })
    var complete = true
    for row in queued {
      let op: String = row["op"]
      let kind: String = row["kind"]
      if kind == "remove" || pairedPlaces.contains(op) { continue }
      guard let body = try command(row) else {
        complete = false
        continue
      }
      let applied = try read { db, _ in try alreadyEnqueuedOrReceived(row, in: db) }
      if applied { continue }
      let pair: Row?
      if let other = body["pairedPlaceId"] as? String {
        pair = byOperation[other]
        if pair == nil, kind != "write" {
          complete = false
          continue
        }
      } else {
        pair = nil
      }
      do {
        let restored = try archive.read { source in
          try authenticatedWrite { db, _ in
            try restoreOperation(row, body: body, pair: pair, from: source, to: db)
          }
        }
        if !restored { complete = false }
      } catch is ArchivedProjectionError {
        complete = false
      } catch RecordSyncError.invalidBody {
        complete = false
      } catch let error as DatabaseError
        where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY
      {
        complete = false
      }
    }
    return complete
  }

  /// Reports when the same command has already been received or restored without rewriting it.
  private func alreadyEnqueuedOrReceived(_ row: Row, in db: Database) throws -> Bool {
    let op: String = row["op"]
    if let existing = try Data.fetchOne(
      db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
      arguments: [owner, op])
    {
      guard existing == row["body"] as Data else { throw RecordStoreError.conflictingCapture }
      return true
    }
    let kind: String = row["kind"]
    if ["edit", "mealMemo", "write"].contains(kind) {
      return try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ?
            AND ((kind = ? AND raw = ?) OR (? IN ('mealMemo', 'write') AND kind = 'purged'))
            AND applied = 1)
          """, arguments: [owner, op, kind, row["body"] as Data, kind]) == true
    }
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ?)
        """, arguments: [owner, op]) == true
  }

  /// Uses confirmed live dependencies and imports each command group in one transaction.
  private func restoreOperation(
    _ row: Row, body: [String: Any], pair: Row?, from source: Database, to db: Database
  ) throws -> Bool {
    let op: String = row["op"]
    if (row["kind"] as String) == "mealMemo" {
      let raw: Data = row["body"]
      guard let decoded = try? SyncRecordBody(kind: "mealMemo", op: op, body: raw, owner: owner),
        case .mealMemo(let memo) = decoded
      else { return false }
      var links = try arrangementMealLinks(db)
      let items = try arrangementLiveItemKeys(db, meal: links.target(memo.mealId))
      if memo.memo.value != nil, items.isEmpty { return true }
      try enqueue(
        db, bytes: raw, op: op, kind: "mealMemo", save: nil, meal: memo.mealId,
        atMs: row["enqueued_at"], items: items)
      try projectMealMemo(db, memo)
      return true
    }
    let targets = try archivedRows(source, table: "outbox_items", key: "op", value: op)
    if try !targets.isEmpty
      && targets.allSatisfy({ target in
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM removed_items WHERE account_id = ? AND item_id = ?)
            """, arguments: [owner, target["item_id"] as String]) == true
      })
    {
      return true
    }
    var projected: [(table: String, rows: [Row])] = []
    var written: (WriteRecordBody, name: String)?
    switch row["kind"] as String {
    case "edit":
      let raw: Data = row["body"]
      guard let decoded = try? SyncRecordBody(kind: "edit", op: op, body: raw, owner: owner),
        case .edit(let edit) = decoded
      else { return false }
      if try isSyncRemoved(db, item: edit.itemId) { return true }
      guard let meal = try liveItemSavedMeal(db, item: edit.itemId) else { return false }
      if try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND raw IS NOT ?)
          """, arguments: [owner, op, raw]) == true
      {
        return false
      }
      try enqueue(
        db, bytes: raw, op: op, kind: "edit", save: nil, meal: meal,
        atMs: row["enqueued_at"], items: [edit.itemId])
      try projectItemEdit(db, edit)
      return true
    case "save":
      return try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND save_id = ?)
          """, arguments: [owner, op]) == true
    case "write":
      let raw: Data = row["body"]
      guard let decoded = try? SyncRecordBody(kind: "write", op: op, body: raw, owner: owner),
        case .write(let value, let name) = decoded,
        targets.contains(where: { $0["item_id"] as String == value.item.itemId })
      else { return false }
      if try isSyncRemoved(db, item: value.item.itemId) { return true }
      if try Bool.fetchOne(
        db,
        sql: "SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND raw IS NOT ?)",
        arguments: [owner, op, raw]) == true
      {
        return false
      }
      let meal = value.membership.mealId
      if let pair {
        let pairRaw: Data = pair["body"]
        guard let pairID = value.pairedPlaceId,
          let decoded = try? SyncRecordBody(kind: "place", op: pairID, body: pairRaw, owner: owner),
          case .place(let place) = decoded, place.saveId == value.saveId,
          place.decision.mealId == meal,
          let pairBody = try command(pair),
          let placeRows = try placeRows(pair, body: pairBody, from: source, to: db, addingTo: meal)
        else { return false }
        projected += placeRows
      } else if value.pairedPlaceId != nil {
        do {
          try requirePairedSyncDecision(
            db, pair: value.pairedPlaceId, save: value.saveId, meal: meal)
        } catch RecordSyncError.missingDependency { return false }
      }
      if value.location?.state == .pending {
        projected.append(
          (
            "pending_fixes",
            try archivedRows(
              source, table: "pending_fixes", key: "item_id", value: value.item.itemId)
          ))
      }
      written = (value, name: name)
    case "place":
      guard pair == nil, let place = try placeRows(row, body: body, from: source, to: db)
      else { return false }
      projected = place
    case "locate":
      guard let item = body["itemId"] as? String, let save = body["saveId"] as? String,
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM items WHERE account_id = ? AND item_id = ? AND save_id = ?)
            """, arguments: [owner, item, save]) == true
      else { return false }
      let location = try archivedRows(source, table: "item_locations", key: "op", value: op)
      guard location.count == 1, location[0]["item_id"] as String == item,
        location[0]["save_id"] as String == save
      else { return false }
      projected = [("item_locations", location)]
      if let pair {
        guard let pairBody = try command(pair), pairBody["saveId"] as? String == save,
          let place = try placeRows(pair, body: pairBody, from: source, to: db)
        else { return false }
        projected += place
      }
    case "roll":
      guard let photo = body["photoId"] as? String, let save = body["saveId"] as? String,
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM item_photos WHERE account_id = ? AND photo_id = ? AND save_id = ?)
            """, arguments: [owner, photo, save]) == true
      else { return false }
      let result = try archivedRows(source, table: "roll_results", key: "op", value: op)
      guard result.count == 1, result[0]["photo_id"] as String == photo,
        result[0]["save_id"] as String == save
      else { return false }
      projected = [("roll_results", result)]
    default:
      return false
    }
    guard !targets.isEmpty else { return false }
    var group = [row]
    var allTargets = targets
    if let pair, try !alreadyEnqueuedOrReceived(pair, in: db) {
      let pairedTargets = try archivedRows(
        source, table: "outbox_items", key: "op", value: pair["op"])
      guard !pairedTargets.isEmpty else { return false }
      group.append(pair)
      allTargets += pairedTargets
    }
    if let (value, name) = written {
      try receiveSyncWrite(db, value, name: name, atMs: row["enqueued_at"])
    }
    for (table, rows) in projected + [("outbox", group), ("outbox_items", allTargets)] {
      for row in rows { try importRow(row, table: table, in: db) }
    }
    return true
  }

  /// Reads the place decision and shop only when a current live membership can use them.
  private func placeRows(
    _ row: Row, body: [String: Any], from source: Database, to db: Database,
    addingTo savedMeal: String? = nil
  ) throws -> [(String, [Row])]? {
    let op: String = row["op"]
    guard let payload = body["decision"] as? [String: Any], payload["decisionId"] as? String == op,
      let meal = payload["mealId"] as? String
    else { return nil }
    if body["saveId"] is String {
      guard try savedMeal == meal || !liveItemKeys(db, meal: meal).isEmpty else { return nil }
    } else {
      var links = try arrangementMealLinks(db)
      guard try hasDisplayedMealItems(db, meal: links.target(meal)) else { return nil }
    }
    let decisions = try archivedRows(
      source, table: "place_decisions", key: "decision_id", value: op)
    guard let decision = decisions.first, decision["meal_id"] as String == meal else { return nil }
    var shops: [Row] = []
    if let shop: String = decision["shop_id"] {
      shops = try archivedRows(source, table: "shops", key: "shop_id", value: shop)
      if shops.isEmpty,
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM shops WHERE account_id = ? AND shop_id = ?)
            """, arguments: [owner, shop]) != true
      {
        return nil
      }
    }
    return [("shops", shops), ("place_decisions", decisions)]
  }

  /// Reads a complete saved item and its queued operation group from the isolated database.
  private func savedBundle(_ archive: DatabaseQueue, capture: ProtectedCapture) throws
    -> ArchivedSave?
  {
    try recoverableRead(archive) { db -> ArchivedSave? in
      let name = capture.context.name
      guard let save = try savedID(db, name: name) else { return nil }
      let saveID = save.uuidString.lowercased()
      let group = try Row.fetchAll(
        db,
        sql: """
          SELECT * FROM outbox WHERE account_id = ? AND save_id = ? ORDER BY replay_order, enqueued_at, op
          """, arguments: [owner, saveID])
      guard
        let saveRow = group.first(where: {
          $0["kind"] as String == "save" && $0["op"] as String == saveID
        }),
        let body = try command(saveRow), body["saveId"] as? String == saveID,
        let item = body["item"] as? [String: Any], item["itemId"] as? String == name.item,
        let photo = body["photo"] as? [String: Any], photo["photoId"] as? String == name.photo,
        photo["sha256"] as? String == capture.photo.sha256,
        photo["byteCount"] as? Int == capture.photo.byteCount
      else { return nil }
      for row in group {
        guard let body = try command(row) else { return nil }
        if let pair = body["pairedPlaceId"] as? String,
          !group.contains(where: { $0["op"] as String == pair && $0["kind"] as String == "place" })
        {
          return nil
        }
      }
      do { try verifyAttachedPhoto(capture, in: db) } catch RecordStoreError.invalidOriginal {
        return nil
      }
      let membership = try archivedRows(db, table: "memberships", key: "item_id", value: name.item)
      let location = try archivedRows(db, table: "item_locations", key: "item_id", value: name.item)
      guard let relation = membership.first, !location.isEmpty else { return nil }
      let meal: String = relation["meal_id"]
      let decisions = try archivedRows(db, table: "place_decisions", key: "meal_id", value: meal)
      var shops: [Row] = []
      for shop in Set(decisions.compactMap { $0["shop_id"] as String? }) {
        shops += try archivedRows(db, table: "shops", key: "shop_id", value: shop)
      }
      var targets: [Row] = []
      for row in group {
        let attached = try archivedRows(db, table: "outbox_items", key: "op", value: row["op"])
        guard !attached.isEmpty else { return nil }
        targets += attached
      }
      let auxiliary = try auxiliaryRows(db, for: name)
      return ArchivedSave(
        saveID: save,
        rows: [
          ("items", try archivedRows(db, table: "items", key: "item_id", value: name.item)),
          ("photos", try archivedRows(db, table: "photos", key: "photo_id", value: name.photo)),
          (
            "item_photos",
            try Row.fetchAll(
              db,
              sql: """
                SELECT * FROM item_photos WHERE account_id = ? AND item_id = ? AND photo_id = ?
                """, arguments: [owner, name.item, name.photo])
          ),
          ("meals", try archivedRows(db, table: "meals", key: "meal_id", value: meal)),
          ("memberships", membership),
          ("item_locations", location),
          ("shops", shops),
          ("place_decisions", decisions),
          (
            "roll_results",
            try archivedRows(db, table: "roll_results", key: "photo_id", value: name.photo)
          ),
          ("outbox", group),
          ("outbox_items", targets),
        ] + auxiliary)
    } ?? nil
  }

  /// Restores unfinished measurement and roll jobs only when the original and its rows agree.
  private func auxiliaryRows(_ db: Database, for name: CaptureFileName) throws -> [(String, [Row])]
  {
    [
      (
        "pending_fixes",
        try archivedRows(db, table: "pending_fixes", key: "item_id", value: name.item)
      ),
      ("roll_jobs", try archivedRows(db, table: "roll_jobs", key: "photo_id", value: name.photo)),
    ]
  }

  /// Reads a queued command without re-encoding it, checking its identity against the row.
  private func command(_ row: Row) throws -> [String: Any]? {
    let data: Data = row["body"]
    guard (1...65536).contains(data.count),
      let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      value["owner"] as? String == owner,
      value["op"] as? String == row["op"] as String,
      value["kind"] as? String == row["kind"] as String
    else { return nil }
    return value
  }

  /// Reads only allowlisted tables and keys supplied by the recovery routine.
  private func archivedRows(_ db: Database, table: String, key: String, value: String) throws
    -> [Row]
  {
    guard
      let rows = try recoverableRead({
        try Row.fetchAll(
          db, sql: "SELECT * FROM \(table) WHERE account_id = ? AND \(key) = ?",
          arguments: [owner, value])
      })
    else { throw ArchivedProjectionError.unreadable }
    return rows
  }

  /// Uses a complete archived save, or lets healthy original bytes fall back to a draft.
  private func restoreArchivedSave(
    _ archive: DatabaseQueue, capture: ProtectedCapture, at destination: URL
  ) throws
    -> UUID?
  {
    do {
      guard let bundle = try savedBundle(archive, capture: capture) else { return nil }
      return try restore(bundle, capture: capture, at: destination)
    } catch let error as DatabaseError
      where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY
    {
      return nil
    }
  }

  /// Restores a verified save atomically, retaining newer rows and their authoritative sequences.
  private func restore(_ bundle: ArchivedSave, capture: ProtectedCapture, at destination: URL)
    throws -> UUID
  {
    try write { db, _ in
      let name = capture.context.name
      guard try !removed(db, name: name), try draftRow(db, name: name) == nil else {
        throw RecordStoreError.conflictingCapture
      }
      for (table, rows) in bundle.rows {
        for row in rows { try importRow(row, table: table, in: db) }
      }
      guard try savedID(db, name: name) == bundle.saveID else {
        throw RecordStoreError.conflictingCapture
      }
      try verifyAttachedPhoto(capture, in: db)
      try trackOriginal(
        name.photo, file: destination, atMs: capture.context.atMs, in: db, upload: true)
    }
    return bundle.saveID
  }

  /// Recreates the old outgoing order without trusting sequence numbers as current receipts.
  private func importRow(
    _ row: Row, table: String, in db: Database, replacingItem: String? = nil
  ) throws {
    var fields = Dictionary(uniqueKeysWithValues: zip(row.columnNames, row.databaseValues))
    guard fields["account_id"] == owner.databaseValue else { throw RecordStoreError.wrongSession }
    if let replacingItem { fields["item_id"] = replacingItem.databaseValue }
    if table == "memberships" {
      try insertSavedMembership(db, fields: fields, ignoringConflict: true)
      return
    }
    if table == "outbox" {
      // SQLite derives these fields again from the exact queued body.
      fields.removeValue(forKey: "paired_place_id")
      fields.removeValue(forKey: "shop_id")
      if fields["replay_order"] == .null { fields["replay_order"] = fields["accepted_seq"] }
      fields["accepted_seq"] = .null
      fields["receipt_epoch"] = .null
    }
    if table == "place_decisions" { fields["seq"] = .null }
    let columns = fields.keys.sorted()
    guard
      columns.allSatisfy({
        $0.utf8.allSatisfy { (97...122).contains($0) || $0 == 95 } || $0 == "sha256"
      })
    else { throw RecordStoreError.invalidCapture }
    let args = columns.map { fields[$0] ?? .null }
    let marks = Array(repeating: "?", count: args.count).joined(separator: ", ")
    try db.execute(
      sql: """
        INSERT INTO \(table) (\(columns.joined(separator: ", "))) VALUES (\(marks))
        ON CONFLICT DO NOTHING
        """, arguments: StatementArguments(args))
  }
}
