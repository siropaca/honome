import Foundation
import GRDB
import HONOMEAPI

/// Durable recovery input for one page or card save. Wire operations are stored byte for byte.
struct RecordSaveFile: Codable, Equatable {
  struct Photo: Codable, Equatable {
    let photoID: UUID
    let itemID: UUID
    let operationID: UUID
    let copyID: UUID
    let sha256: String
  }

  var version: Int = 1
  let owner: String
  let saveGroup: String
  let databaseInstallID: String
  let operations: [Data]
  let photos: [Photo]

  var isEmpty: Bool { operations.isEmpty && photos.isEmpty }
}

struct RecordSaveFiles {
  let directory: URL
  let owner: String

  init(root: URL, owner: String) {
    directory = root.appending(path: "saves", directoryHint: .isDirectory)
      .appending(path: owner, directoryHint: .isDirectory)
    self.owner = owner
  }

  func file(_ group: String) -> URL {
    directory.appending(path: group + ".json")
  }

  func groups() throws -> [String] {
    try DurableRecordFiles.contents(directory).filter { $0.pathExtension == "json" }.map { url in
      let group = url.deletingPathExtension().lastPathComponent
      guard syncID(group) else { throw RecordStoreError.invalidSave }
      return group
    }
  }

  func read(_ group: String) throws -> RecordSaveFile {
    let value = try JSONDecoder().decode(RecordSaveFile.self, from: Data(contentsOf: file(group)))
    guard value.version == 1, value.owner == owner, value.saveGroup == group,
      syncID(value.databaseInstallID, version: 4),
      value.photos.allSatisfy({
        $0.photoID.isRecordID && $0.itemID.isRecordID && $0.operationID.isRecordID
          && syncDigest($0.sha256)
      })
    else { throw RecordStoreError.invalidSave }
    return value
  }

  func referencedCopies() throws -> Set<UUID> {
    var copies: Set<UUID> = []
    for group in try groups() { try copies.formUnion(read(group).photos.map(\.copyID)) }
    return copies
  }

  func clearInterruptedWrites() throws {
    for url in try DurableRecordFiles.contents(directory)
    where url.lastPathComponent.hasPrefix(".") && url.pathExtension == "pending" {
      let stem = url.deletingPathExtension().lastPathComponent.dropFirst()
      guard UUID(uuidString: String(stem)) != nil else { continue }
      try DurableRecordFiles.remove(url)
      try DurableRecordFiles.syncDirectory(directory)
    }
  }
}

extension RecordStore {
  private var saveFiles: RecordSaveFiles { .init(root: root, owner: owner) }

  func saveFileInstallID(_ db: Database) throws -> String {
    guard let install = try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1"),
      syncID(install, version: 4)
    else { throw RecordStoreError.invalidSave }
    return install
  }

  /// Call with the record lock held, using the same transaction that updates the save group.
  func writeSaveFile(_ db: Database, saveGroup: String) throws {
    guard syncID(saveGroup) else { throw RecordStoreError.invalidSave }
    let snapshot = try saveFileSnapshot(db, saveGroup: saveGroup)
    let files = saveFiles
    let file = files.file(saveGroup)
    let previous = try? files.read(saveGroup)
    if snapshot.isEmpty {
      try removeOriginalFile(file)
    } else if snapshot != previous {
      try DurableRecordFiles.directory(files.directory)
      try DurableRecordFiles.replace(JSONEncoder().encode(snapshot), at: file)
      let parent = files.directory.deletingLastPathComponent()
      try DurableRecordFiles.syncDirectory(parent)
      try DurableRecordFiles.syncDirectory(root)
    }
  }

  func reconcileSaveFiles(_ db: Database) throws {
    let groups = try Set(
      String.fetchAll(
        db,
        sql: """
          SELECT save_group FROM outbox WHERE account_id = ? AND save_group IS NOT NULL
          UNION SELECT save_group FROM local_photos WHERE account_id = ? AND save_group IS NOT NULL
          """, arguments: [owner, owner]))
    let install = try saveFileInstallID(db)
    for group in groups { try writeSaveFile(db, saveGroup: group) }
    let files = saveFiles
    for group in try files.groups() where !groups.contains(group) {
      // A replacement database cannot decide which groups in an older file were committed.
      guard let value = try? files.read(group), value.databaseInstallID == install else { continue }
      try writeSaveFile(db, saveGroup: group)
    }
    try files.clearInterruptedWrites()
  }

  private func saveFileSnapshot(_ db: Database, saveGroup: String) throws -> RecordSaveFile {
    let operations = try Data.fetchAll(
      db,
      sql: """
        SELECT body FROM outbox WHERE account_id = ? AND save_group = ?
        ORDER BY enqueued_at, rowid
        """, arguments: [owner, saveGroup])
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT l.photo_id, l.path, p.item_id, p.save_id, f.sha256
        FROM local_photos l
        LEFT JOIN photos f USING (account_id, photo_id)
        LEFT JOIN item_photos p USING (account_id, photo_id)
        LEFT JOIN sync_state s USING (account_id)
        WHERE l.account_id = ? AND l.save_group = ? AND l.path IS NOT NULL
          AND l.state <> 'cleanup'
          AND (l.needs_upload = 1 OR l.confirmed_epoch IS NULL OR l.confirmed_epoch IS NOT s.epoch)
        ORDER BY l.photo_id, p.item_id
        """, arguments: [owner, saveGroup])
    let photos = try rows.map { row in
      guard let photo = UUID(uuidString: row["photo_id"]),
        let item: String = row["item_id"], let itemID = UUID(uuidString: item),
        let op: String = row["save_id"], let operationID = UUID(uuidString: op),
        let copy = PickedPhotoFiles.copyID(forPath: row["path"], owner: owner),
        let digest: String = row["sha256"]
      else { throw RecordStoreError.invalidSave }
      return RecordSaveFile.Photo(
        photoID: photo, itemID: itemID, operationID: operationID, copyID: copy, sha256: digest)
    }
    return try .init(
      owner: owner, saveGroup: saveGroup, databaseInstallID: saveFileInstallID(db),
      operations: operations, photos: photos)
  }
}
