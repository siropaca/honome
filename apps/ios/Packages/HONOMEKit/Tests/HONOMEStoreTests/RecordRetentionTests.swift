import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

@Suite("Record original retention")
struct RecordRetentionTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  /// A confirmed original can be released and becomes opt-in for download after eviction.
  @Test func evictsOnlyOnDemandAfterConfirmation() async throws {
    let (storage, photo, file, epoch) = try await confirmedOriginal()
    let bytes = try Data(contentsOf: file)
    let size = bytes.count
    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == size)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(try await storage.syncDownloadCandidates().isEmpty)
    let candidate = try #require(
      try await storage.syncDownloadCandidates(preferred: [photo]).first)
    #expect(candidate.id == photo.recordKey)
    let work = try #require(
      try await storage.beginSyncDownload(candidate, epoch: epoch, atMs: fixtureTime))
    try await storage.setVisibleOriginals([photo])
    try await storage.finishSyncDownload(
      work,
      photo: .init(
        owner: ticket.accountId, epoch: epoch, photoID: candidate.id, saveID: candidate.saveID,
        mediaType: candidate.original.mediaType, byteCount: size, bytes: bytes))
    #expect(try Data(contentsOf: await storage.syncOriginalURL(photoID: photo)) == bytes)
    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
    try await storage.setVisibleOriginals([])
    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == size)
    #expect(try await storage.syncDownloadCandidates().isEmpty)
  }

  /// A complete head and change list do not prove that R2 inspected these bytes.
  @Test func listAloneCannotReleaseOriginal() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let file = try await storage.originalURL(for: capture)
    _ = try await confirmSaves(storage, receipt: false)
    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  /// A sweep already planned cannot overtake a paginated check or a restart before its last page.
  @Test func interruptedMissingCheckClosesRetentionAcrossReopen() async throws {
    let (storage, photo, file, epoch) = try await confirmedOriginal()
    let size = try Data(contentsOf: file).count
    let gate = try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) {
      _ = try await storage.beginSyncMissingPhotoCheck()
      try await storage.acceptSyncHead(
        .init(
          owner: ticket.accountId, epoch: epoch, high: 1, needPhotoIds: [photo.recordKey],
          more: false))
    }
    #expect(gate == 0)
    let reopened = try await storage.access { store in
      let directory = store.root.deletingLastPathComponent()
      let files = SQLiteAccountFiles(folder: directory)
      guard case .ready(let opened) = try files.openExisting(),
        let db = opened as? SQLiteAccountDatabase
      else { throw RecordStoreError.unavailable }
      return db.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    }
    _ = try await reopened.recoverOnLaunch()
    #expect(try await reopened.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)

    let check = try await reopened.beginSyncMissingPhotoCheck()
    try await reopened.finishSyncMissingPhotoCheck(check, epoch: epoch)
    #expect(try await reopened.trimConfirmedOriginals(budget: 0, reserve: 0) == size)
    #expect(try await reopened.syncDownloadCandidates(preferred: [photo]).count == 1)
  }

  /// A checked epoch and its in-flight scan are discarded even when a reset retains the epoch ID.
  @Test(arguments: [false, true]) func missingCheckCannotSurviveReset(reuseEpoch: Bool) async throws
  {
    let (storage, _, _, epoch) = try await confirmedOriginal()
    let next = reuseEpoch ? epoch : UUID().recordKey
    try await storage.resetSync(epoch: next)
    let cleared = try await storage.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT missing_checked_epoch FROM sync_state WHERE account_id = ?",
        arguments: [owner])
    }
    #expect(cleared == nil)
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.resetSync(epoch: next)
    await #expect(throws: RecordSyncError.sessionChanged) {
      try await storage.finishSyncMissingPhotoCheck(check, epoch: next)
    }
  }

  enum Protection: CaseIterable, Sendable {
    case unconfirmed, previousEpoch, repair, transfer, roll, hold, comparison, zoom, draft,
      outboxItem, outboxSave,
      isolated, initial, retained, unavailable, removed
  }

  /// Installs a new protection after the sweep finds a candidate and before it can remove bytes.
  @Test(arguments: Protection.allCases)
  func rechecksAfterPlanning(_ protection: Protection) async throws {
    let (storage, photo, file, _) = try await confirmedOriginal()
    let evicted = try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) {
      if protection == .zoom {
        try await storage.setVisibleOriginals([photo])
      } else if protection == .isolated {
        try await storage.access { store in
          let tree = store.root.deletingLastPathComponent().appending(
            path: "honome.unreadable-fixture.records")
          try DurableRecordFiles.directory(store.captureFolder(in: tree))
        }
      } else {
        try await storage.write { db, owner in
          let key = photo.recordKey
          switch protection {
          case .unconfirmed:
            try db.execute(
              sql: "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ?",
              arguments: [owner])
          case .previousEpoch:
            try db.execute(
              sql: "UPDATE local_photos SET confirmed_epoch = ? WHERE account_id = ?",
              arguments: [UUID().recordKey, owner])
          case .repair:
            try db.execute(
              sql: "UPDATE local_photos SET needs_upload = 1 WHERE account_id = ?",
              arguments: [owner])
          case .transfer:
            try db.execute(
              sql: "INSERT INTO transfers VALUES (?, ?, 'upload', ?, 1, ?)",
              arguments: [owner, key, UUID().recordKey, fixtureTime])
          case .roll:
            try db.execute(
              sql: """
                INSERT OR REPLACE INTO roll_jobs
                  (account_id, photo_id, install_id, intent, state, submitted, uncertain)
                VALUES (?, ?, ?, 'save', 'pending', 0, 0)
                """, arguments: [owner, key, install.recordKey])
          case .hold:
            try db.execute(
              sql:
                "INSERT INTO inbox (account_id, seq, op, kind, applied) VALUES (?, 9, ?, 'future', 0)",
              arguments: [owner, try rid().recordKey])
          case .comparison:
            try db.execute(
              sql: "UPDATE sync_state SET mode = 'compare' WHERE account_id = ?",
              arguments: [owner])
          case .draft:
            try db.execute(
              sql: "INSERT INTO drafts VALUES (?, ?, ?, 0, ?, 'recovered')",
              arguments: [owner, try rid().recordKey, key, Data()])
          case .outboxItem, .outboxSave:
            try db.execute(
              sql: """
                INSERT INTO outbox (account_id, op, kind, save_id, body, enqueued_at, attempts, next_at, build)
                SELECT account_id, op, 'save', CASE WHEN ? THEN op END, raw, 0, 0, 0, 478
                FROM inbox WHERE account_id = ?
                """, arguments: [protection == .outboxSave, owner])
            if protection == .outboxItem {
              try db.execute(
                sql: """
                  INSERT INTO outbox_items SELECT account_id, save_id, item_id FROM item_photos
                  WHERE account_id = ?
                  """, arguments: [owner])
            }
          case .initial:
            try db.execute(
              sql: "UPDATE sync_state SET initial_done = 0 WHERE account_id = ?", arguments: [owner]
            )
          case .retained:
            try db.execute(
              sql: "INSERT INTO retained_changes VALUES (?, ?, 'future', ?, NULL, 'dependency')",
              arguments: [owner, try rid().recordKey, Data()])
          case .unavailable:
            try db.execute(
              sql: "UPDATE local_photos SET state = 'corrupt' WHERE account_id = ?",
              arguments: [owner])
          case .removed:
            try db.execute(
              sql: """
                INSERT INTO removed_items (account_id, item_id, op, removed_at, photo_id)
                SELECT account_id, item_id, ?, ?, photo_id FROM item_photos WHERE account_id = ?
                """, arguments: [try rid().recordKey, fixtureTime, owner])
          case .zoom, .isolated: break
          }
        }
      }
    }
    #expect(evicted == 0)
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  /// Saves in separate meals and evicts the older meal first even with a later access date.
  @Test func latestMealIsLast() async throws {
    let storage = try openStorage()
    let older = try cap()
    let newer = try cap(fixtureTime + 20_000_000)
    for capture in [older, newer] { _ = try await take(storage, capture) }
    let oldFile = try await storage.originalURL(for: older)
    let newFile = try await storage.originalURL(for: newer)
    let size = try Data(contentsOf: oldFile).count
    _ = try await confirmSaves(storage)
    try await storage.setVisibleOriginals([older.photoID])
    try await storage.setVisibleOriginals([])
    #expect(try await storage.trimConfirmedOriginals(budget: Int64(size), reserve: 0) == size)
    #expect(!FileManager.default.fileExists(atPath: oldFile.path))
    #expect(FileManager.default.fileExists(atPath: newFile.path))
  }

  /// Waits for an older original's proof before using the newest meal to meet the budget.
  @Test func oldProofDoesNotDisplaceNewlyConfirmedOriginal() async throws {
    let storage = try openStorage()
    let older = try cap()
    let latest = try cap(fixtureTime + 20_000_000)
    for capture in [older, latest] { _ = try await take(storage, capture) }
    let newestURL = try await storage.originalURL(for: latest)
    let budget = Int64(try Data(contentsOf: newestURL).count)
    _ = try await confirmSaves(storage)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE local_photos SET confirmed_epoch = ? WHERE account_id = ? AND photo_id = ?",
        arguments: [UUID().recordKey, owner, older.photoID.recordKey])
    }
    #expect(try await storage.trimConfirmedOriginals(budget: budget, reserve: 0) == 0)
    #expect(FileManager.default.fileExists(atPath: newestURL.path))
    let checks = try await storage.retentionChecks(
      budget: budget, reserve: 0, limit: 2, waiting: [])
    #expect(checks.map(\.id) == [older.photoID.recordKey])
  }

  /// Checks the disk high/low marks and that a warning releases decoded frames.
  @Test func limitsRegenerableThumbnails() async throws {
    let root = workspace.directory
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appending(path: "source.jpg")
    try jpeg().write(to: source)
    let folder = root.appending(path: "small")
    let sizing = RecordThumbnailCache(
      directory: folder, diskHigh: .max, diskLow: 0, memoryLimit: .max)
    let sample = try rid()
    #expect(await sizing.image(photoID: sample, size: .band) { source } != nil)
    let first = try #require(
      try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil
      ).first)
    let bytes = try #require(try first.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    let cache = RecordThumbnailCache(
      directory: folder, diskHigh: 2 * bytes, diskLow: bytes, memoryLimit: .max)
    try FileManager.default.setAttributes(
      [.modificationDate: Date.distantPast], ofItemAtPath: first.path)
    let middle = try rid()
    let newest = try rid()
    #expect(await cache.image(photoID: middle, size: .band) { source } != nil)
    #expect(await cache.image(photoID: newest, size: .band) { source } != nil)
    let remaining = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil)
    #expect(remaining.map(\.lastPathComponent) == ["\(newest.recordKey)-256.jpg"])
    #expect(await cache.image(photoID: middle, size: .band) { nil } != nil)
    await cache.clearMemory()
    #expect(await cache.image(photoID: middle, size: .band) { nil } == nil)
  }

  /// Saves through the capture path and confirms through the real signed stream projection.
  private func confirmedOriginal() async throws -> (RecordStorage, UUID, URL, String) {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let file = try await storage.originalURL(for: capture)
    let epoch = try await confirmSaves(storage)
    return (storage, capture.photoID, file, epoch)
  }

  /// Uses full receive pages to establish confirmation, including synchronizing the head.
  private func confirmSaves(_ storage: RecordStorage, receipt: Bool = true) async throws -> String {
    let entries = try await storage.write { db, owner in
      let rows = try Row.fetchAll(
        db,
        sql:
          "SELECT op, body FROM outbox WHERE account_id = ? AND kind = 'save' ORDER BY enqueued_at",
        arguments: [owner])
      try db.execute(sql: "DELETE FROM roll_jobs WHERE account_id = ?", arguments: [owner])
      return rows.enumerated().map { offset, row in
        RecordSyncPerformanceTests.entry(offset + 1, row["op"], "save", row["body"])
      }
    }
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(
        owner: ticket.accountId, epoch: epoch, high: entries.count, needPhotoIds: [], more: false))
    if receipt {
      for entry in entries {
        let body = try #require(entry.body)
        let digest = try #require(entry.digest)
        let wire = RecordsCommitRequestOperationsItem(
          op: entry.op, kind: .save, body: body, digest: digest)
        let accepted = RecordsCommitResponseResultsItemEntry(
          seq: entry.seq, op: entry.op, kind: entry.kind, body: body, digest: digest)
        try await storage.acceptSyncCommit(
          .init(
            owner: ticket.accountId, epoch: epoch, high: entries.count,
            results: [.init(op: entry.op, result: .committed, entry: accepted, photoId: nil)]),
          request: .init(owner: ticket.accountId, epoch: epoch, operations: [wire]),
          atMs: fixtureTime)
      }
    }
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: entries.count, entries: entries, more: false),
      through: entries.count)
    try await storage.finishSyncRead(through: entries.count, atMs: fixtureTime)
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(check, epoch: epoch)
    return epoch
  }
}
