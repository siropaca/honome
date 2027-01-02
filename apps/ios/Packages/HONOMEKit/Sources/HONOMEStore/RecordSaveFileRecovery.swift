import Foundation
import GRDB
import HONOMEAPI

enum SaveFileRecoveryPoint: String, CaseIterable, Codable, Sendable {
  case afterCopies, afterSaveFile, afterCommit, afterArchiveCopiesRemoved
}

private struct SavedOperation {
  let op: String
  let kind: String
  let raw: Data
  let body: SyncRecordBody

  init(_ raw: Data, owner: String) throws {
    let header = try APICodec.decoder().decode(SyncRecordBody.Header.self, from: raw)
    op = header.op
    kind = header.kind
    self.raw = raw
    body = try SyncRecordBody(kind: kind, op: op, body: raw, owner: owner)
    switch body {
    case .pick, .write, .attach, .arrange, .place, .edit, .remove: break
    default: throw RecordStoreError.invalidSave
    }
  }

  var recoveryOrder: Int {
    switch body {
    case .pick, .write: 0
    case .attach, .arrange: 1
    case .place: 2
    default: 3
    }
  }
}

private struct ArchivedRecordSave {
  let file: RecordSaveFile
  let operations: [SavedOperation]
  let byID: [String: SavedOperation]

  init(files: RecordSaveFiles, at url: URL) throws {
    let group = url.deletingPathExtension().lastPathComponent
    guard syncID(group) else { throw RecordStoreError.invalidSave }
    let file = try files.read(group)
    let operations = try file.operations.map { try SavedOperation($0, owner: files.owner) }
    guard Set(operations.map(\.op)).count == operations.count,
      Set(file.photos.map(\.photoID)).count == file.photos.count
    else { throw RecordStoreError.invalidSave }
    self.file = file
    self.operations = operations.sorted { $0.recoveryOrder < $1.recoveryOrder }
    byID = Dictionary(uniqueKeysWithValues: operations.map { ($0.op, $0) })
  }
}

extension RecordStore {
  func recoverySaveFileRemovals(in tree: URL) throws -> [RecoveredRemoval] {
    let files = RecordSaveFiles(root: tree, owner: owner)
    return try files.entries().flatMap { url -> [RecoveredRemoval] in
      guard let save = try? ArchivedRecordSave(files: files, at: url) else { return [] }
      return save.operations.compactMap { operation in
        guard case .remove(let remove) = operation.body else { return nil }
        return RecoveredRemoval(
          itemID: remove.itemId, operationID: remove.op, photoID: remove.photoId,
          removedAtMs: recordMilliseconds(remove.removedAt), acceptedAtMs: nil, raw: operation.raw)
      }
    }
  }

  /// The archived manifest stays authoritative until every recovered row is committed.
  func restoreRecoverySaveFiles(
    in tree: URL, checkpoint: (SaveFileRecoveryPoint) throws -> Void
  ) throws -> Bool {
    let files = RecordSaveFiles(root: tree, owner: owner)
    let archived = PickedPhotoFiles(root: tree, owner: ownerID)
    let active = PickedPhotoFiles(root: root, owner: ownerID)
    let atMs = recordMilliseconds(.now)
    for url in try files.entries() {
      try Task.checkCancellation()
      guard let save = try? ArchivedRecordSave(files: files, at: url) else { continue }
      do {
        let photos = try read { db, _ in
          try save.file.photos.filter { photo in
            try !isSyncRemoved(db, item: photo.itemID.recordKey)
              && !recoveredOriginalAlreadyConfirmed(db, photo: photo)
          }
        }
        for photo in photos {
          try copyRecoveredOriginal(photo, from: archived, to: active)
        }
        if !photos.isEmpty {
          for directory in [active.directory, active.directory.deletingLastPathComponent(), root] {
            try DurableRecordFiles.syncDirectory(directory)
          }
        }
        try checkpoint(.afterCopies)
        try writeWithSaveFiles(
          { db, _, groups in
            for operation in save.operations {
              try restoreSavedOperation(db, operation: operation, save: save, atMs: atMs)
            }
            for photo in photos {
              try restoreSavedOriginal(db, photo: photo, files: active, save: save.file, atMs: atMs)
            }
            groups.insert(save.file.saveGroup)
          },
          beforeCommit: { _ in try checkpoint(.afterSaveFile) })
        try checkpoint(.afterCommit)
        for photo in save.file.photos {
          try removeOriginalFile(archived.original(photo.copyID))
          try removeOriginalFile(archived.thumbnail(photo.copyID))
        }
        try checkpoint(.afterArchiveCopiesRemoved)
        try removeOriginalFile(url)
      } catch RecordSyncError.missingDependency, RecordSyncError.invalidBody,
        RecordStoreError.invalidSave, RecordStoreError.invalidOriginal, RecordStoreError
          .staleRevision,
        is CocoaError, is POSIXError
      {
        // One unreadable or incomplete save must not hide the others.
        continue
      } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {
        continue
      }
    }
    return try files.entries().isEmpty
  }

  private func copyRecoveredOriginal(
    _ photo: RecordSaveFile.Photo, from archived: PickedPhotoFiles, to active: PickedPhotoFiles
  ) throws {
    let source = archived.original(photo.copyID)
    let destination = active.original(photo.copyID)
    if FileManager.default.fileExists(atPath: destination.path) {
      guard try OriginalPhoto.digest(file: destination).sha256 == photo.sha256 else {
        throw RecordStoreError.invalidOriginal
      }
      return
    }
    let stage = active.stage()
    defer { stage.discard() }
    try active.receive(
      source, in: stage, checkCurrent: { try Task.checkCancellation() },
      copy: { try PickedPhotoFiles.copyBytes($0, to: $1, checkCurrent: $2) })
    guard try OriginalPhoto.digest(file: stage.original).sha256 == photo.sha256 else {
      throw RecordStoreError.invalidOriginal
    }
    try DurableRecordFiles.renameFile(stage.original, to: destination, exclusive: true)
  }

  private func recoveredOriginalAlreadyConfirmed(_ db: Database, photo: RecordSaveFile.Photo)
    throws -> Bool
  {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM local_photos l JOIN sync_state s USING (account_id)
          JOIN photos f USING (account_id, photo_id) JOIN item_photos p USING (account_id, photo_id)
          WHERE l.account_id = ? AND l.photo_id = ? AND l.needs_upload = 0
            AND l.confirmed_epoch = s.epoch AND p.item_id = ? AND p.save_id = ? AND f.sha256 = ?
        )
        """,
      arguments: [
        owner, photo.photoID.recordKey, photo.itemID.recordKey, photo.operationID.recordKey,
        photo.sha256,
      ]) == true
  }

  private func restoreSavedOriginal(
    _ db: Database, photo: RecordSaveFile.Photo, files: PickedPhotoFiles, save: RecordSaveFile,
    atMs: Int64
  ) throws {
    let id = photo.photoID.recordKey
    let op = photo.operationID.recordKey
    guard let record = try syncPhoto(db, id: id),
      record.itemID == photo.itemID.recordKey, record.saveID == op,
      record.original.sha256 == photo.sha256
    else { throw RecordSyncError.missingDependency }
    try trackPickedOriginal(
      db, photo: id, file: files.original(photo.copyID), saveGroup: save.saveGroup, atMs: atMs)
    if let received = try Row.fetchOne(
      db,
      sql: """
        SELECT raw, kind FROM inbox WHERE account_id = ? AND op = ? AND applied = 1
          AND kind IN (\(PhotoRecord.kindsSQL))
        """, arguments: [owner, op])
    {
      guard let raw: Data = received["raw"],
        let body = try? SyncRecordBody(kind: received["kind"], op: op, body: raw, owner: owner),
        try queueSyncOriginalRepair(db, body: body, raw: raw, atMs: atMs, saveGroup: save.saveGroup)
      else { throw RecordSyncError.missingDependency }
    } else {
      guard
        try Bool.fetchOne(
          db, sql: "SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND op = ?)",
          arguments: [owner, op]) == true
      else { throw RecordSyncError.missingDependency }
    }
  }

  private func restoreSavedOperation(
    _ db: Database, operation: SavedOperation, save: ArchivedRecordSave, atMs: Int64
  ) throws {
    let body = operation.body
    if case .remove = body { return }
    if let item = body.directItem, try isSyncRemoved(db, item: item) { return }
    if try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND op = ?)
          OR EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ?)
        """, arguments: [owner, operation.op, owner, operation.op]) == true
    {
      return
    }
    let meal: String?
    let items: [String]
    switch body {
    case .pick(let pick):
      try requireSavedPlace(db, operation: operation, save: save, atMs: atMs)
      try receiveSyncPick(db, pick, atMs: atMs)
      meal = pick.membership.mealId
      items = [pick.item.itemId]
    case .write(let write, let name):
      try requireSavedPlace(db, operation: operation, save: save, atMs: atMs)
      try receiveSyncWrite(db, write, name: name, atMs: atMs)
      meal = write.membership.mealId
      items = [write.item.itemId]
    case .attach(let attach):
      try receiveSyncAttach(db, attach, seq: nil)
      meal = try liveItemSavedMeal(db, item: attach.itemId)
      items = [attach.itemId]
    case .arrange(let arrangement, let raw):
      meal = arrangement.replayMeal
      items = try arrangement.itemKeys.filter { try !isSyncRemoved(db, item: $0) }
      guard !items.isEmpty || !arrangement.mergeMeals.isEmpty else { return }
      try projectArrangement(db, operation: arrangement, raw: raw, madeHere: true)
    case .edit(let edit):
      guard try liveItemSavedMeal(db, item: edit.itemId) != nil else {
        throw RecordSyncError.missingDependency
      }
      try projectItemEdit(db, edit, local: true)
      meal = nil
      items = [edit.itemId]
    case .place(let place):
      meal = place.decision.mealId
      items = try recoveredPlaceItems(db, place, save: save)
      guard !items.isEmpty else { return }
      try receiveSyncPlace(db, place, seq: nil)
    default:
      throw RecordStoreError.invalidSave
    }
    try enqueue(
      db, bytes: operation.raw, op: operation.op, kind: operation.kind, save: body.saveID,
      meal: meal, atMs: atMs, items: items, timingAtMs: atMs, saveGroup: save.file.saveGroup)
  }

  private func requireSavedPlace(
    _ db: Database, operation: SavedOperation, save: ArchivedRecordSave, atMs: Int64
  ) throws {
    guard let pair = operation.body.pairedPlaceID,
      let meal = operation.body.creationMealID, let item = operation.body.directItem
    else { return }
    if let paired = save.byID[pair],
      case .place(let place) = paired.body,
      place.saveId == operation.op, place.decision.mealId == meal,
      try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ?)",
        arguments: [owner, pair]) == false
    {
      return
    }
    // An unsent root still needs the pair in its request if the stream already has the place.
    guard
      try restorePairedSyncPlace(
        db, pair: pair, save: operation.op, meal: meal, item: item, atMs: atMs)
    else { throw RecordSyncError.missingDependency }
    try db.execute(
      sql:
        "UPDATE outbox SET save_group = ? WHERE account_id = ? AND op = ? AND save_group IS NULL",
      arguments: [save.file.saveGroup, owner, pair])
  }

  private func recoveredPlaceItems(
    _ db: Database, _ place: PlaceRecordBody, save: ArchivedRecordSave
  ) throws -> [String] {
    if let creation = place.saveId {
      if let item = save.byID[creation]?.body.directItem, try isSyncRemoved(db, item: item) {
        return []
      }
      return try String.fetchAll(
        db,
        sql: """
          SELECT item_id FROM memberships WHERE account_id = ? AND save_id = ?
            AND item_id NOT IN (SELECT item_id FROM removed_items WHERE account_id = ?)
          """, arguments: [owner, creation, owner])
    }
    var links = try arrangementMealLinks(db)
    return try arrangementLiveItemKeys(db, meal: links.target(place.decision.mealId))
  }
}
