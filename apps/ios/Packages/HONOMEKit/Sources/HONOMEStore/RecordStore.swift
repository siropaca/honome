import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

/// Expected storage failures that can be resolved without losing an original.
public enum RecordStoreError: Error, Equatable {
  case wrongSession, unavailable, invalidOriginal, invalidCapture, conflictingCapture
  case draftBusy, staleRevision, notFound, insufficientSpace, invalidSave, recoveryNotReady
  case databaseQuarantined, mealStillLoading
}

/// Version and build of the application performing recovery.
public struct RecordBuild: Sendable {
  public let version: String
  public let number: Int

  /// Identifies the running application for recovery when the original build is unknown.
  public init(version: String, number: Int) {
    self.version = version
    self.number = number
  }
}

/// Boundaries used by the local failure tests to terminate an in-progress write.
enum CaptureWritePoint: String, CaseIterable, Codable, Sendable {
  case beforeSidecarWrite, beforeSidecarRename, afterSidecarWrite, beforeOriginalWrite,
    afterOriginalWrite
  case beforeOriginalRename, afterOriginalRename, beforeDraftCommit, afterDraftCommit
  case beforeSaveCommit, afterSaveCommit, beforeSavedSidecar, afterSavedSidecar
  case beforeDiscardCommit, afterDiscardCommit, beforeDiscardFiles, afterDiscardOriginal,
    afterDiscardFiles
  case beforeDiscardCleanupCommit, afterDiscardCleanupCommit
}

public struct RecordDraft: Codable, Equatable, Sendable {
  public let capture: ProtectedCapture
  public let revision: Int
  /// Opaque preview choices produced by the caller; updates never rewrite the original sidecar.
  public let preview: Data?
  /// A salvaged original may already have been added on its old installation.
  public let suppressAutomaticRoll: Bool
  let fix: RecordDraftFix?
  let finderRegion: SaveRecordBodyLocationRegion?
  private let locationVersion: Int?
  public var locationRevision: Int { locationVersion ?? 0 }

  /// Creates a protected draft with optional caller-owned preview choices.
  init(
    capture: ProtectedCapture, revision: Int = 0, preview: Data? = nil,
    suppressAutomaticRoll: Bool = false, fix: RecordDraftFix? = nil, locationRevision: Int = 0,
    finderRegion: SaveRecordBodyLocationRegion? = nil
  ) {
    self.capture = capture
    self.revision = revision
    self.preview = preview
    self.suppressAutomaticRoll = suppressAutomaticRoll
    self.fix = fix
    self.finderRegion = finderRegion
    self.locationVersion = locationRevision == 0 ? nil : locationRevision
  }
}

/// A local scan returns all resumable drafts, in order, and separately identifies damaged captures.
public struct RecordRecovery: Sendable {
  public let drafts: [RecordDraft]
  public let damagedPhotoIDs: [UUID]
}

extension SQLiteAccountDatabase {
  /// Begins access to record files for an authenticated session in this database.
  func records(ticket: SessionTicket, build: RecordBuild? = nil) throws -> RecordStore {
    try records(ticket: ticket, build: build, probe: { _ in })
  }

  /// Builds the same storage used by the app, with observable write boundaries for tests.
  func records(
    ticket: SessionTicket, build: RecordBuild? = nil,
    probe: @escaping @Sendable (CaptureWritePoint) throws -> Void
  ) throws -> RecordStore {
    guard let recordsFolder, let owner = UUID(uuidString: ticket.accountId),
      owner.uuidString.lowercased() == ticket.accountId
    else { throw RecordStoreError.unavailable }
    let store = RecordStore(
      database: self, root: recordsFolder, ownerID: owner, ticket: ticket, build: build,
      probe: probe)
    try store.read { _, _ in () }
    return store
  }
}

/// Serializes original and draft changes on the same SQLite connection as account state.
struct RecordStore: Sendable {
  let database: SQLiteAccountDatabase
  let root: URL
  let ownerID: UUID
  let ticket: SessionTicket
  let build: RecordBuild?
  let probe: @Sendable (CaptureWritePoint) throws -> Void

  var owner: String { ticket.accountId }
  var captures: URL { captureFolder(in: root) }

  /// Returns the current account's capture directory within a live or isolated tree.
  func captureFolder(in tree: URL) -> URL {
    tree.appending(path: "captures", directoryHint: .isDirectory)
      .appending(path: owner, directoryHint: .isDirectory)
  }

  /// Resolves a tracked file or the camera destination before a capture is tracked.
  func originalURL(for capture: CaptureContext) throws -> URL {
    try read { db, _ in try captureOriginalURL(db, name: capture.name) }
  }

  /// Verifies the bytes for an active draft or saved item without relying on its sidecar.
  func checkedOriginalURL(for capture: CaptureContext) throws -> URL {
    let name = capture.name
    let expectation = try read { db, _ -> (url: URL, sha256: String, byteCount: Int) in
      guard try !removed(db, name: name) else { throw RecordStoreError.notFound }
      let url = try captureOriginalURL(db, name: name)
      if try savedID(db, name: name) != nil,
        let row = try Row.fetchOne(
          db,
          sql: """
            SELECT sha256, byte_count FROM photos WHERE account_id = ? AND photo_id = ?
            """, arguments: [owner, name.photo])
      {
        return (url, row["sha256"], row["byte_count"])
      }
      if let row = try draftRow(db, name: name), ["editing", "recovered"].contains(row.status) {
        return (url, row.draft.capture.photo.sha256, row.draft.capture.photo.byteCount)
      }
      throw RecordStoreError.notFound
    }
    let bytes = try Data(contentsOf: expectation.url, options: .mappedIfSafe)
    guard bytes.count == expectation.byteCount, OriginalPhoto.digest(bytes) == expectation.sha256
    else { throw RecordStoreError.invalidOriginal }
    _ = try CaptureImage(bytes, decode: true)
    return expectation.url
  }

  private func captureOriginalURL(_ db: Database, name: CaptureFileName) throws -> URL {
    try localOriginalURL(db, photo: name.photo) ?? name.original(in: captures)
  }

  /// Returns a separate local path for an original retrieved from the server.
  func receivedOriginalURL(photoID: UUID) throws -> URL {
    try read { _, _ in receivedOriginalDestination(photo: photoID.recordKey) }
  }

  func receivedOriginalDestination(photo: String, in tree: URL? = nil) -> URL {
    (tree ?? root).appending(path: "received", directoryHint: .isDirectory)
      .appending(path: owner, directoryHint: .isDirectory)
      .appending(path: photo + ".original")
  }

  /// Resolves the account-scoped, root-relative path in either a live or archived database.
  func localOriginalURL(_ db: Database, photo: String, in tree: URL? = nil) throws -> URL? {
    guard
      let path = try String.fetchOne(
        db, sql: "SELECT path FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, photo]), !path.isEmpty
    else { return nil }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count >= 3, parts[1] == owner, path.hasSuffix(".original"),
      parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
    else { throw RecordStoreError.invalidOriginal }
    return (tree ?? root).appending(path: path)
  }

  func originalRelativePath(_ url: URL, in tree: URL) -> String {
    String(url.path.dropFirst(tree.path.count + 1))
  }

  func usesLegacyOriginalLocation(_ url: URL, photo: String, in tree: URL? = nil) -> Bool {
    let folder = captureFolder(in: tree ?? root)
    if url.deletingLastPathComponent().path == folder.path {
      return CaptureFileName(url)?.photo == photo
    }
    return url.path == receivedOriginalDestination(photo: photo, in: tree).path
  }

  /// Reads in the authenticated account's transaction. Scope every query to the supplied owner.
  func read<T>(_ body: (Database, String) throws -> T) throws -> T {
    try database.queue.read { db in
      try authenticate(db)
      return try body(db, owner)
    }
  }

  /// Writes in the authenticated account's transaction. Scope every write to the supplied owner.
  func write<T>(_ body: (Database, String) throws -> T) throws -> T {
    try database.recordsLock.withLock { try authenticatedWrite(body) }
  }

  /// Writes while the original-file lock is already held by the caller.
  func authenticatedWrite<T>(_ body: (Database, String) throws -> T) throws -> T {
    try database.queue.write { db in
      try authenticate(db)
      return try body(db, owner)
    }
  }

  /// Disallows stale generations and all use after sign-out.
  func authenticate(_ db: Database) throws {
    try Self.authenticate(db, ticket: ticket)
  }

  /// Verifies the same session for reads that do not require an original-file folder.
  static func authenticate(_ db: Database, ticket: SessionTicket) throws {
    guard
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM signed_in_account JOIN auth_state USING (id)
            WHERE account_id = ? AND session_id = ? AND generation = ?
          )
          """, arguments: [ticket.accountId, ticket.sessionId, ticket.generation]
      ) == true
    else { throw RecordStoreError.wrongSession }
  }

  /// Gives the capture caller a conservative estimate for two writes and SQLite overhead.
  static func requiredCaptureCapacity(recentOriginalSizes: [Int64]) -> Int64 {
    let reserve = RecordStorage.diskWriteReserve
    let photo = min(
      (Int64.max - reserve) / 2, max(24 * 1024 * 1024, recentOriginalSizes.max() ?? 0))
    return photo * 2 + reserve
  }

  /// Reads the preferred disk capacity, with the regular capacity as a fallback.
  func availableCaptureCapacity() throws -> Int64? {
    try read { _, _ in () }
    let folder = root.deletingLastPathComponent()
    if let values = try? folder.resourceValues(forKeys: [
      .volumeAvailableCapacityForImportantUsageKey
    ]),
      let preferred = values.volumeAvailableCapacityForImportantUsage
    {
      return preferred
    }
    let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey])
    return values?.volumeAvailableCapacity.map(Int64.init)
  }

  /// Estimates admission from the most recent originals available on this installation.
  func requireCaptureSpace() throws {
    let recent = try read { db, _ in
      try Int64.fetchAll(
        db,
        sql: """
          SELECT p.byte_count FROM photos p JOIN local_photos l USING (account_id, photo_id)
          WHERE p.account_id = ? AND l.state = 'available'
          ORDER BY p.at DESC, p.photo_id DESC LIMIT 20
          """, arguments: [owner])
    }
    if let available = try availableCaptureCapacity(),
      available < Self.requiredCaptureCapacity(recentOriginalSizes: recent)
    {
      throw RecordStoreError.insufficientSpace
    }
  }

  /// Flushes immutable capture metadata and original bytes before committing the draft row.
  func protect(
    _ bytes: Data, capture: CaptureContext, preview: Data? = nil,
    finderRegion: SaveRecordBodyLocationRegion? = nil
  ) throws -> RecordDraft {
    try database.recordsLock.withLock {
      let capture = capture.sanitized()
      let name = capture.name
      guard name.isVersionSeven, capture.appVersion?.isEmpty == false,
        let build = capture.build, build > 0, capture.installID != nil
      else { throw RecordStoreError.invalidCapture }
      let image = try CaptureImage(bytes, decode: false)
      let manifest = ProtectedCapture(
        version: 1, ownerID: ownerID, context: capture, photo: image.photo, savedID: nil)
      let (existing, destination) = try read { db, _ -> (RecordDraft?, URL?) in
        guard try removed(db, name: name) == false, try savedID(db, name: name) == nil else {
          throw RecordStoreError.conflictingCapture
        }
        if let row = try draftRow(db, name: name) {
          guard row.status != "discarded", row.draft.capture == manifest else {
            throw RecordStoreError.conflictingCapture
          }
          return (row.draft, try localOriginalURL(db, photo: name.photo))
        }
        guard try !hasEditingDraft(db) else { throw RecordStoreError.draftBusy }
        return (nil, nil)
      }
      try publishCapture(manifest, bytes: bytes, in: captures, at: destination)
      if let existing { return existing }
      let draft = RecordDraft(capture: manifest, preview: preview, finderRegion: finderRegion)
      try insertProtectedDraft(draft, status: "editing")
      return draft
    }
  }

  /// Increments the revision only when it still matches the caller's observed preview.
  func updateDraft(itemID: UUID, expectedRevision: Int, preview: Data?) throws -> RecordDraft {
    try updateDraft(itemID: itemID, expectedRevision: expectedRevision) { _, _ in preview }
  }

  /// Transforms the draft choices in the same transaction that checks their revision.
  func updateDraft(
    itemID: UUID, expectedRevision: Int, preview: (Database, RecordDraft) throws -> Data?
  ) throws -> RecordDraft {
    try write { db, _ in
      let item = itemID.uuidString.lowercased()
      guard
        let row = try Row.fetchOne(
          db,
          sql: """
            SELECT metadata, revision, status FROM drafts WHERE account_id = ? AND item_id = ?
            """, arguments: [owner, item]), row["status"] as String == "editing"
      else { throw RecordStoreError.notFound }
      let current = try decodeDraft(row)
      guard current.revision == expectedRevision, expectedRevision < Int.max else {
        throw RecordStoreError.staleRevision
      }
      let next = RecordDraft(
        capture: current.capture, revision: expectedRevision + 1, preview: try preview(db, current),
        suppressAutomaticRoll: current.suppressAutomaticRoll, fix: current.fix,
        locationRevision: current.locationRevision, finderRegion: current.finderRegion)
      try db.execute(
        sql: """
          UPDATE drafts SET revision = ?, metadata = ? WHERE account_id = ? AND item_id = ?
          """, arguments: [next.revision, try JSONEncoder().encode(next), owner, item])
      return next
    }
  }

  /// Selects the next recovered photo for editing after the current draft leaves.
  func openRecoveredDraft(itemID: UUID) throws -> RecordDraft {
    try write { db, _ in
      guard try !hasEditingDraft(db) else { throw RecordStoreError.draftBusy }
      let item = itemID.uuidString.lowercased()
      guard
        let row = try Row.fetchOne(
          db,
          sql: """
            SELECT metadata, revision FROM drafts WHERE account_id = ? AND item_id = ? AND status = 'recovered'
            """, arguments: [owner, item])
      else { throw RecordStoreError.notFound }
      let draft = try decodeDraft(row)
      try db.execute(
        sql: """
          UPDATE drafts SET status = 'editing' WHERE account_id = ? AND item_id = ?
          """, arguments: [owner, item])
      if try fixWindow(db, item: item) == nil { try seedLocation(db, draft: draft) }
      return draft
    }
  }

  /// Commits the caller's record rows and the draft transition in the same transaction.
  /// The callback must write the item and its original link, and should enqueue any paired work.
  /// A retry after commit returns the original save ID without rerunning the callback.
  func commitProtectedDraft(
    capture: CaptureContext, expectedRevision: Int, saveID: UUID,
    rows: (Database, String, RecordDraft) throws -> Void
  ) throws -> UUID {
    try database.recordsLock.withLock {
      let name = capture.name
      guard saveID.uuid.6 >> 4 == 7 else { throw RecordStoreError.invalidSave }
      if let saved = try read({ db, _ in try savedID(db, name: name) }) { return saved }
      let (draft, original) = try read { db, _ in
        guard let entry = try draftRow(db, name: name), entry.status == "editing" else {
          throw RecordStoreError.notFound
        }
        return (entry.draft, try captureOriginalURL(db, name: name))
      }
      guard draft.revision == expectedRevision else { throw RecordStoreError.staleRevision }
      _ = try verifiedOriginal(draft.capture, at: original)
      try write { db, _ in
        guard try !removed(db, name: name), let current = try draftRow(db, name: name),
          current.status == "editing", current.draft == draft
        else { throw RecordStoreError.staleRevision }
        try rows(db, owner, draft)
        guard try savedID(db, name: name) == saveID else { throw RecordStoreError.invalidSave }
        try verifyAttachedPhoto(draft.capture, in: db)
        try db.execute(
          sql: """
            UPDATE local_photos SET needs_upload = 1 WHERE account_id = ? AND photo_id = ?
            """, arguments: [owner, name.photo])
        try db.execute(
          sql: "DELETE FROM drafts WHERE account_id = ? AND item_id = ?",
          arguments: [owner, name.item])
        try probe(.beforeSaveCommit)
      }
      try probe(.afterSaveCommit)
      try probe(.beforeSavedSidecar)
      // SQLite is authoritative. A later launch completes this sidecar if writing it now fails.
      try? writeSidecar(draft.capture.saved(as: saveID), in: captures)
      try probe(.afterSavedSidecar)
      return saveID
    }
  }

  /// Marks a draft discarded before removing either file, allowing startup to finish the work.
  func discard(capture: CaptureContext, expectedRevision: Int) throws {
    try database.recordsLock.withLock {
      let name = capture.name
      let marked: Bool
      do {
        marked = try write { db, _ in
          let row = try Row.fetchOne(
            db,
            sql:
              "SELECT photo_id, revision, status FROM drafts WHERE account_id = ? AND item_id = ?",
            arguments: [owner, name.item])
          if let row {
            guard row["photo_id"] as String == name.photo else {
              throw RecordStoreError.conflictingCapture
            }
            if row["status"] as String == "discarded" { return true }
            guard row["revision"] as Int == expectedRevision else {
              throw RecordStoreError.staleRevision
            }
            try db.execute(
              sql: "UPDATE drafts SET status = 'discarded' WHERE account_id = ? AND item_id = ?",
              arguments: [owner, name.item])
          } else {
            guard try savedID(db, name: name) == nil else { return false }
            guard expectedRevision == 0 else { throw RecordStoreError.staleRevision }
            // Even without a draft, commit the discard intent before touching either durable file.
            try db.execute(
              sql: """
                INSERT INTO drafts (account_id, item_id, photo_id, revision, metadata, status)
                VALUES (?, ?, ?, 0, X'', 'discarded')
                """,
              arguments: [owner, name.item, name.photo])
          }
          try probe(.beforeDiscardCommit)
          return true
        }
      } catch let error where StoreError.isOutOfSpace(error) {
        // Without a committed row, removing the files lets a retake free space even
        // when SQLite cannot allocate a page for the discard marker.
        let untracked = try read { db, _ in
          if try savedID(db, name: name) != nil { return false }
          return try Bool.fetchOne(
            db,
            sql: """
              SELECT NOT EXISTS (SELECT 1 FROM drafts WHERE account_id = ? AND item_id = ?)
              """, arguments: [owner, name.item]) == true
        }
        guard expectedRevision == 0, untracked else { throw error }
        marked = true
      }
      if marked {
        try probe(.afterDiscardCommit)
        try probe(.beforeDiscardFiles)
        try finishDiscard(name, in: captures)
        try probe(.afterDiscardFiles)
      }
    }
  }

  /// Writes a sidecar using the same durability protocol as the original bytes.
  func writeSidecar(
    _ manifest: ProtectedCapture, in folder: URL, beforeRename: () throws -> Void = {}
  ) throws {
    try DurableRecordFiles.directory(folder)
    try DurableRecordFiles.replace(
      JSONEncoder().encode(manifest), at: manifest.context.name.sidecar(in: folder),
      beforeRename: beforeRename)
  }

  /// Reads and checks the binding between the sidecar, the current owner and the filename.
  func readSidecar(_ name: CaptureFileName, in folder: URL) throws -> ProtectedCapture? {
    do {
      let manifest = try JSONDecoder().decode(
        ProtectedCapture.self, from: Data(contentsOf: name.sidecar(in: folder)))
      guard manifest.ownerID == ownerID, manifest.context.name == name,
        manifest.context.isValid, manifest.version == 1
      else { throw RecordStoreError.invalidCapture }
      return manifest
    } catch let error as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    { return nil }
  }

  /// Checks bytes against the sidecar and verifies a complete original image decodes.
  func verifiedOriginal(_ manifest: ProtectedCapture, at url: URL) throws -> Data {
    let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
    guard try CaptureImage(bytes, decode: true).photo == manifest.photo else {
      throw RecordStoreError.invalidOriginal
    }
    return bytes
  }

  /// Publishes one capture without overwriting an original from another shutter operation.
  func publishCapture(
    _ manifest: ProtectedCapture, bytes: Data, in folder: URL, at destination: URL? = nil
  ) throws {
    let name = manifest.context.name
    if let found = try readSidecar(name, in: folder) {
      guard found == manifest else { throw RecordStoreError.conflictingCapture }
    } else {
      try probe(.beforeSidecarWrite)
      try writeSidecar(manifest, in: folder) { try probe(.beforeSidecarRename) }
      try probe(.afterSidecarWrite)
    }
    let original = destination ?? name.original(in: folder)
    do {
      _ = try verifiedOriginal(manifest, at: original)
    } catch let error as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    {
      try DurableRecordFiles.directory(original.deletingLastPathComponent())
      try probe(.beforeOriginalWrite)
      try DurableRecordFiles.replace(bytes, at: original) { temporary in
        try probe(.afterOriginalWrite)
        let stored = try Data(contentsOf: temporary, options: .mappedIfSafe)
        guard try CaptureImage(stored, decode: true).photo == manifest.photo else {
          throw RecordStoreError.invalidOriginal
        }
      } beforeRename: {
        try probe(.beforeOriginalRename)
      }
      try probe(.afterOriginalRename)
    }
    try DurableRecordFiles.syncDirectory(folder)
  }

  /// Commits a draft and its local photo together after both files are durable.
  func insertProtectedDraft(_ draft: RecordDraft, status: String) throws {
    try write { db, _ in
      let name = draft.capture.context.name
      guard try !removed(db, name: name), try savedID(db, name: name) == nil else {
        throw RecordStoreError.conflictingCapture
      }
      if try draftRow(db, name: name) != nil { return }
      try insertDraft(draft, status: status, in: db)
      try trackOriginal(
        name.photo, file: name.original(in: captures), atMs: draft.capture.context.atMs, in: db)
      try seedLocation(db, draft: draft)
      try probe(.beforeDraftCommit)
    }
    try probe(.afterDraftCommit)
  }

  /// Inserts an already verified draft from the same account.
  func insertDraft(_ draft: RecordDraft, status: String, in db: Database) throws {
    let name = draft.capture.context.name
    try db.execute(
      sql: """
        INSERT INTO drafts (account_id, item_id, photo_id, revision, metadata, status)
        VALUES (?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, name.item, name.photo, draft.revision, try JSONEncoder().encode(draft), status,
      ])
  }

  /// Tracks a validated local original without clearing an existing upload obligation.
  func trackOriginal(
    _ photo: String, file: URL, atMs: Int64, in db: Database, upload: Bool = false
  ) throws {
    let path = originalRelativePath(file, in: root)
    let now = Int64((Date.now.timeIntervalSince1970 * 1000).rounded())
    try db.execute(
      sql: """
        INSERT INTO local_photos (account_id, photo_id, path, hash_checked_at, needs_upload, last_use, state)
        VALUES (?, ?, ?, ?, ?, ?, 'available')
        ON CONFLICT (account_id, photo_id) DO UPDATE SET path = excluded.path,
          hash_checked_at = excluded.hash_checked_at, needs_upload = max(needs_upload, excluded.needs_upload),
          state = excluded.state,
          publication_version = publication_version + (local_photos.path IS NOT excluded.path
            OR local_photos.state <> excluded.state),
          backup_excluded = CASE WHEN local_photos.path IS NOT excluded.path
            THEN 0 ELSE backup_excluded END
        """, arguments: [owner, photo, path, now, upload, atMs])
  }

  /// Reads the immutable save ID of the specified item and original pair.
  func savedID(_ db: Database, name: CaptureFileName) throws -> UUID? {
    try String.fetchOne(
      db,
      sql: """
        SELECT i.save_id FROM items i JOIN item_photos p USING (account_id, item_id)
        WHERE i.account_id = ? AND i.item_id = ? AND p.photo_id = ?
        """, arguments: [owner, name.item, name.photo]
    ).flatMap(UUID.init(uuidString:))
  }

  /// Reports a tombstone even if the corresponding item never reached this device.
  func removed(_ db: Database, name: CaptureFileName) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM removed_items WHERE account_id = ? AND item_id = ?
        )
        """, arguments: [owner, name.item]) == true
  }

  /// Finds the single editing slot for this account.
  func hasEditingDraft(_ db: Database) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM drafts WHERE account_id = ? AND status = 'editing')
        """, arguments: [owner]) == true
  }

  /// Loads a draft while rejecting an item bound to a different original.
  func draftRow(_ db: Database, name: CaptureFileName) throws -> (
    draft: RecordDraft, status: String
  )? {
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT photo_id, revision, metadata, status FROM drafts WHERE account_id = ? AND item_id = ?
          """, arguments: [owner, name.item])
    else { return nil }
    guard try row.decode(forColumn: "photo_id") as String == name.photo else {
      throw RecordStoreError.conflictingCapture
    }
    let draft = try decodeDraft(row)
    guard draft.capture.context.name == name else { throw RecordStoreError.invalidCapture }
    return (draft, row["status"])
  }

  /// Checks the duplicated draft revision used for conditional writes.
  func decodeDraft(_ row: Row) throws -> RecordDraft {
    let data: Data = try row.decode(forColumn: "metadata")
    let revision: Int = try row.decode(forColumn: "revision")
    let draft = try JSONDecoder().decode(RecordDraft.self, from: data)
    guard draft.revision == revision, draft.capture.ownerID == ownerID else {
      throw RecordStoreError.invalidCapture
    }
    return draft
  }

  func hasOtherOriginalReference(_ db: Database, photo: String, item: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM item_photos p WHERE p.account_id = ? AND p.photo_id = ?
            AND p.item_id <> ? AND NOT EXISTS (
              SELECT 1 FROM removed_items r WHERE r.account_id = p.account_id AND r.item_id = p.item_id
            )
        ) OR EXISTS (
          SELECT 1 FROM drafts d WHERE d.account_id = ? AND d.photo_id = ?
            AND d.item_id <> ? AND d.status <> 'discarded'
        )
        """, arguments: [owner, photo, item, owner, photo, item]) == true
  }

  func removeOriginalFile(_ url: URL) throws {
    try DurableRecordFiles.remove(url)
    let folder = url.deletingLastPathComponent()
    if FileManager.default.fileExists(atPath: folder.path) {
      try DurableRecordFiles.syncDirectory(folder)
    }
  }

  /// Cleans files only after the discard or removal committed, then clears dependent local work.
  func finishDiscard(_ name: CaptureFileName, in folder: URL) throws {
    let (shared, tracked) = try read { db, _ in
      let shared = try hasOtherOriginalReference(db, photo: name.photo, item: name.item)
      return (shared, try shared ? nil : localOriginalURL(db, photo: name.photo))
    }
    if !shared {
      var cameraNames = [name]
      if let tracked, tracked.deletingLastPathComponent().path == folder.path,
        let recorded = CaptureFileName(tracked), recorded.photoID == name.photoID, recorded != name
      {
        cameraNames.append(recorded)
      }
      // Remove isolated duplicates first so losing power between deletes cannot revive one.
      for tree in try isolatedTrees() {
        let isolated = captureFolder(in: tree)
        for camera in cameraNames {
          try DurableRecordFiles.remove(camera.original(in: isolated))
          try DurableRecordFiles.remove(camera.sidecar(in: isolated))
        }
        if FileManager.default.fileExists(atPath: isolated.path) {
          try DurableRecordFiles.syncDirectory(isolated)
        }
      }
      if let tracked { try removeOriginalFile(tracked) }
      for camera in cameraNames {
        let original = camera.original(in: folder)
        if original.path != tracked?.path { try DurableRecordFiles.remove(original) }
      }
      try probe(.afterDiscardOriginal)
      for camera in cameraNames { try DurableRecordFiles.remove(camera.sidecar(in: folder)) }
    }
    if FileManager.default.fileExists(atPath: folder.path) {
      try DurableRecordFiles.syncDirectory(folder)
    }
    try write { db, _ in
      try db.execute(
        sql: """
          DELETE FROM drafts WHERE account_id = ? AND item_id = ? AND photo_id = ?
          """, arguments: [owner, name.item, name.photo])
      try db.execute(
        sql: "DELETE FROM pending_fixes WHERE account_id = ? AND item_id = ?",
        arguments: [owner, name.item])
      guard !shared else { return }
      try db.execute(
        sql: """
          DELETE FROM roll_jobs WHERE account_id = ? AND photo_id = ?
          """, arguments: [owner, name.photo])
      try db.execute(
        sql: "DELETE FROM local_photos WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, name.photo])
      try probe(.beforeDiscardCleanupCommit)
    }
    try probe(.afterDiscardCleanupCommit)
  }
}
