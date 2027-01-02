import Foundation
import GRDB
import Synchronization

/// Protects files across loader and storage actors, including the handoff to a draft.
final class PickedPhotoFileLease: Sendable {
  private static let counts = Mutex<[String: Int]>([:])
  private let paths: [String]

  init(_ paths: [String]) {
    self.paths = paths
    Self.counts.withLock { counts in
      for path in paths { counts[path, default: 0] += 1 }
    }
  }

  deinit {
    Self.counts.withLock { counts in
      for path in paths {
        let remaining = counts[path, default: 1] - 1
        counts[path] = remaining == 0 ? nil : remaining
      }
    }
  }

  static func removeIfUnleased(_ url: URL, key: String) throws -> Bool {
    try counts.withLock { counts in
      guard counts[key] == nil else { return false }
      try DurableRecordFiles.remove(url)
      return true
    }
  }
}

extension RecordStorage {
  /// Sweeps after launch or after a save, discard or selection change has been committed.
  public func pruneUnreferencedPickedPhotos() throws {
    try pruneUnreferencedPickedPhotos(beforeRecheck: {})
  }

  func pruneUnreferencedPickedPhotos(beforeRecheck: @Sendable () throws -> Void) throws {
    try accessUsage { store in
      let candidates = try store.pickedPhotoCleanupCandidates()
      guard !candidates.isEmpty else { return }
      try beforeRecheck()
      try store.pruneUnreferencedPickedPhotos(candidates)
    }
  }
}

private struct PickedPhotoCleanupCandidate {
  let url: URL
  let kind: PickedPhotoFiles.Entry
  let id: UUID
  let leaseKey: String
}

extension RecordStore {
  fileprivate func pickedPhotoCleanupCandidates() throws -> [String: [PickedPhotoCleanupCandidate]]
  {
    let picked = PickedPhotoFiles.directory(in: root)
    guard try pickedEntryType(picked) == .typeDirectory else { return [:] }
    var candidates: [String: [PickedPhotoCleanupCandidate]] = [:]
    for directory in try DurableRecordFiles.contents(picked) {
      let key = directory.lastPathComponent
      guard let id = UUID(uuidString: key), id.recordKey == key,
        try pickedEntryType(directory) == .typeDirectory
      else { continue }
      let files = PickedPhotoFiles(root: root, owner: id)
      let urls = try DurableRecordFiles.contents(directory)
      let entries = urls.compactMap { url -> PickedPhotoCleanupCandidate? in
        guard let entry = PickedPhotoFiles.Entry.identify(url) else { return nil }
        return .init(url: url, kind: entry.kind, id: entry.id, leaseKey: files.leaseKey(for: url))
      }
      if !entries.isEmpty { candidates[key] = entries }
    }
    return candidates
  }

  fileprivate func pruneUnreferencedPickedPhotos(
    _ candidates: [String: [PickedPhotoCleanupCandidate]]
  ) throws {
    try database.recordsLock.withLock {
      // Finish every database read before unlinking, and keep record writers out until the sweep ends.
      let unused: [PickedPhotoCleanupCandidate] = try read { db, owner in
        var knownOwners = try Set(
          String.fetchAll(db, sql: "SELECT DISTINCT account_id FROM sign_in_periods"))
        knownOwners.insert(owner)
        var unused: [PickedPhotoCleanupCandidate] = []
        for (key, entries) in candidates where knownOwners.contains(key) {
          guard let referenced = try pickedPhotoReferences(db, owner: key) else { continue }
          unused.append(
            contentsOf: entries.filter { $0.kind == .pending || !referenced.contains($0.id) })
        }
        return unused
      }
      let removable = try unused.filter { entry in
        try pickedEntryType(entry.url) == (entry.kind == .pending ? .typeDirectory : .typeRegular)
      }
      var changedDirectories: Set<URL> = []
      for entry in removable
      where try PickedPhotoFileLease.removeIfUnleased(entry.url, key: entry.leaseKey) {
        changedDirectories.insert(entry.url.deletingLastPathComponent())
      }
      for directory in changedDirectories { try DurableRecordFiles.syncDirectory(directory) }
    }
  }

  /// A missing result means the owner may have references that cannot be determined.
  private func pickedPhotoReferences(_ db: Database, owner: String) throws -> Set<UUID>? {
    guard
      try Bool.fetchOne(
        db, sql: "SELECT EXISTS (SELECT 1 FROM unreadable_drafts WHERE account_id = ?)",
        arguments: [owner]) == false
    else { return nil }
    var copies: Set<UUID> = []
    do {
      for table in recordDraftTables {
        try copies.formUnion(table.pickedPhotoCopyIDs(db, owner: owner))
      }
    } catch RecordEditError.unreadableDraft {
      return nil
    }
    let directory = PickedPhotoFiles.relativeDirectory(for: owner)
    let paths = try String.fetchCursor(
      db, sql: "SELECT path FROM local_photos WHERE account_id = ? AND path GLOB ?",
      arguments: [owner, directory + "*"])
    while let path = try paths.next() {
      let name = path.dropFirst(directory.count)
      guard !name.isEmpty, !name.contains("/"),
        let entry = PickedPhotoFiles.Entry.identify(root.appending(path: String(name))),
        entry.kind == .original
      else { return nil }
      copies.insert(entry.id)
    }
    return copies
  }
}

extension RecordDraftTable {
  fileprivate func pickedPhotoCopyIDs(_ db: Database, owner: String) throws -> [UUID] {
    let decode: (Row) throws -> [UUID]
    switch self {
    case .capture, .mealMemo, .write:
      return []
    case .itemEdit:
      decode = { row in try StoredItemEditDraft.read(row).payload.photo.map { [$0.copyID] } ?? [] }
    case .pick:
      decode = { row in try StoredPickDraft.read(row).payload.photos.map(\.copyID) }
    }
    let rows = try Row.fetchCursor(
      db, sql: "SELECT d.* \(activeRowsSQL)", arguments: ["owner": owner])
    var copies: [UUID] = []
    while let row = try rows.next() { copies.append(contentsOf: try decode(row)) }
    return copies
  }
}

private func pickedEntryType(_ url: URL) throws -> FileAttributeType? {
  do {
    return try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
  } catch let error as CocoaError
    where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
  { return nil }
}
