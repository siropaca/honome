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
    try entries().map { url in
      let group = url.deletingPathExtension().lastPathComponent
      guard syncID(group) else { throw RecordStoreError.invalidSave }
      return group
    }
  }

  func entries() throws -> [URL] {
    try DurableRecordFiles.contents(directory).filter { $0.pathExtension == "json" }.sorted {
      $0.lastPathComponent < $1.lastPathComponent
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

  /// Keeps file publication and rollback under the same lock as the database write.
  func writeWithSaveFiles<T>(
    _ body: (Database, String, inout Set<String>) throws -> T,
    beforeCommit: (T) throws -> Void = { _ in }
  ) throws -> T {
    try database.recordsLock.withLock {
      var groups: Set<String> = []
      var attempted: [String] = []
      do {
        return try authenticatedWrite { db, owner in
          let result = try body(db, owner, &groups)
          for group in groups.sorted() {
            attempted.append(group)
            try writeSaveFile(db, saveGroup: group)
          }
          try beforeCommit(result)
          return result
        }
      } catch {
        if !attempted.isEmpty {
          try? read { db, _ in
            for group in attempted { try? writeSaveFile(db, saveGroup: group) }
          }
        }
        throw error
      }
    }
  }

  func saveFileInstallID(_ db: Database) throws -> String {
    guard let install = try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1"),
      syncID(install, version: 4)
    else { throw RecordStoreError.invalidSave }
    return install
  }

  /// Call with the record lock held, using the same transaction that updates the save group.
  func writeSaveFile(_ db: Database, saveGroup: String) throws {
    guard syncID(saveGroup) else { throw RecordStoreError.invalidSave }
    let files = saveFiles
    let file = files.file(saveGroup)
    let previous = try? files.read(saveGroup)
    let snapshot = try saveFileSnapshot(db, saveGroup: saveGroup, previous: previous)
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
    let groups = try pendingSaveGroups(db)
    for group in groups.sorted() { try writeSaveFile(db, saveGroup: group) }
    try removeSettledSaveFiles(db, groups: saveFiles.groups(), pending: groups)
    try saveFiles.clearInterruptedWrites()
  }

  /// Checks once after sync settles meal work instead of rewriting files for each receipt.
  func pruneSettledSaveFiles() throws {
    try database.recordsLock.withLock {
      let groups = try saveFiles.groups()
      guard !groups.isEmpty else { return }
      try read { db, _ in
        try removeSettledSaveFiles(db, groups: groups, pending: pendingSaveGroups(db))
      }
    }
  }

  private func removeSettledSaveFiles(_ db: Database, groups: [String], pending: Set<String>) throws
  {
    let install = try saveFileInstallID(db)
    let files = saveFiles
    for group in groups where !pending.contains(group) {
      // A replacement database cannot decide which groups in an older file were committed.
      guard let value = try? files.read(group), value.databaseInstallID == install else { continue }
      try removeOriginalFile(files.file(group))
    }
  }

  // A repair needs its body again only when a new server generation may need the record replayed.
  private static let unsentSaveOperationSQL =
    "receipt_epoch IS NULL AND (repair = 0 OR replay_order IS NOT NULL)"
  private static let unconfirmedSavePhotoSQL = """
    l.path IS NOT NULL AND l.state <> 'cleanup'
      AND (l.needs_upload = 1 OR l.confirmed_epoch IS NULL OR l.confirmed_epoch IS NOT s.epoch)
    """

  private func pendingSaveGroups(_ db: Database) throws -> Set<String> {
    try Set(
      String.fetchAll(
        db,
        sql: """
          SELECT save_group FROM outbox WHERE account_id = ? AND save_group IS NOT NULL
            AND \(Self.unsentSaveOperationSQL)
          UNION SELECT l.save_group FROM local_photos l LEFT JOIN sync_state s USING (account_id)
          WHERE l.account_id = ? AND l.save_group IS NOT NULL AND \(Self.unconfirmedSavePhotoSQL)
          """, arguments: [owner, owner]))
  }

  private func saveFileSnapshot(
    _ db: Database, saveGroup: String, previous: RecordSaveFile?
  ) throws -> RecordSaveFile {
    let pending = try Row.fetchAll(
      db,
      sql: """
        SELECT op, body, paired_place_id, save_id, meal_id FROM outbox
        WHERE account_id = ? AND save_group = ?
          AND \(Self.unsentSaveOperationSQL)
        ORDER BY enqueued_at, rowid
        """, arguments: [owner, saveGroup])
    let operations = try saveFileOperations(db, pending: pending, previous: previous)
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT l.photo_id, l.path, p.item_id, p.save_id, f.sha256
        FROM local_photos l
        LEFT JOIN photos f USING (account_id, photo_id)
        LEFT JOIN item_photos p USING (account_id, photo_id)
        LEFT JOIN sync_state s USING (account_id)
        WHERE l.account_id = ? AND l.save_group = ? AND \(Self.unconfirmedSavePhotoSQL)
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

  private func saveFileOperations(
    _ db: Database, pending: [Row], previous: RecordSaveFile?
  ) throws -> [Data] {
    var included = Set(pending.map { $0["op"] as String })
    var operations = pending.map { $0["body"] as Data }
    for root in pending {
      guard let pair: String = root["paired_place_id"], included.insert(pair).inserted else {
        continue
      }
      // Stream comparison can settle or requeue the place independently of its root.
      let bytes = try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ? AND kind = 'place'",
        arguments: [owner, pair])
      let original =
        try bytes
        ?? Data.fetchOne(
          db,
          sql:
            "SELECT raw FROM inbox WHERE account_id = ? AND op = ? AND kind = 'place' AND applied = 1 AND raw IS NOT NULL",
          arguments: [owner, pair])
      func matches(_ raw: Data) -> Bool {
        guard
          case .place(let place) = try? SyncRecordBody(
            kind: "place", op: pair, body: raw, owner: owner)
        else { return false }
        return place.saveId == root["save_id"] as String?
          && place.decision.mealId == root["meal_id"] as String?
      }
      // Preserve the root even when neither the stream nor the last snapshot can supply its pair.
      if let original, matches(original) {
        operations.append(original)
      } else if let preserved = previous?.operations.first(where: matches) {
        operations.append(preserved)
      }
    }
    return operations
  }
}
