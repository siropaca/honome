import CoreGraphics
import Darwin
import Foundation
import GRDB
import HONOMEDomain
import ImageIO
import Testing

@testable import HONOMEStore

@Suite("Record storage")
struct RecordStorageTests {
  private static let owner = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))
  private static let ticket = SessionTicket(
    accountId: owner.uuidString.lowercased(), sessionId: "fixture-session", generation: 1)

  /// Verifies per-connection durability, foreign keys, and the released schema.
  @Test func databaseSettings() throws {
    let database = try SQLiteAccountDatabase.inMemory()
    try database.queue.read { (db: Database) throws -> Void in
      #expect(try Int.fetchOne(db, sql: "PRAGMA foreign_keys") == 1)
      #expect(try Int.fetchOne(db, sql: "PRAGMA synchronous") == 2)
      #expect(try Int.fetchOne(db, sql: "PRAGMA fullfsync") == 1)
      for table in [
        "items", "photos", "item_photos", "meals", "memberships", "item_locations", "shops",
        "place_decisions", "removed_items", "roll_results", "usage_events", "drafts",
        "pending_fixes", "local_photos", "roll_jobs", "outbox", "outbox_items", "sync_state",
        "inbox", "transfers", "superseded",
      ] {
        #expect(try db.tableExists(table))
      }
    }
  }

  /// Reopens durable files at every interruption point and compares exact original bytes.
  @Test(arguments: [
    CaptureWritePoint.beforeSidecarWrite, .afterSidecarWrite, .beforeOriginalWrite,
    .afterOriginalWrite, .beforeOriginalRename, .afterOriginalRename, .beforeDraftCommit,
    .afterDraftCommit,
  ])
  func interruption(point: CaptureWritePoint) throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let store = try db.records(ticket: Self.ticket) { found in
      if found == point { throw CancellationError() }
    }
    #expect(throws: CancellationError.self) { try store.protect(bytes, capture: capture) }
    try db.queue.close()

    guard case .ready(let account) = try files.openExisting() else {
      Issue.record("Database did not reopen")
      return
    }
    let next = try #require(account as? SQLiteAccountDatabase).records(ticket: Self.ticket)
    let result = try next.recoverOnLaunch()
    switch point {
    case .afterOriginalRename, .beforeDraftCommit, .afterDraftCommit:
      #expect(result.drafts.map(\.capture.context.itemID) == [capture.itemID])
      let draft = try #require(result.drafts.first)
      #expect(draft.capture.context == capture)
      #expect(try Data(contentsOf: next.originalURL(for: draft.capture.context)) == bytes)
    default:
      #expect(result.drafts.isEmpty)
      let retry = try next.protect(bytes, capture: capture)
      #expect(retry.capture.context == capture)
      #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
    }
  }

  /// Retains the original while SQLite is full and restores it after space is available.
  @Test func fullDatabase() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    try db.queue.writeWithoutTransaction { connection in
      let pages = try #require(try Int.fetchOne(connection, sql: "PRAGMA page_count"))
      try connection.execute(sql: "PRAGMA max_page_count = \(pages)")
    }
    #expect(throws: DatabaseError.self) {
      try store.protect(bytes, capture: capture, preview: Data(repeating: 1, count: 50000))
    }
    try db.queue.writeWithoutTransaction { try $0.execute(sql: "PRAGMA max_page_count = 1000000") }
    let rescue = try store.recoverOnLaunch()
    #expect(rescue.drafts.first?.capture.context.itemID == capture.itemID)
    #expect(try Data(contentsOf: store.originalURL(for: capture)) == bytes)
  }

  /// A missing database starts empty and makes old captures available after a full receive.
  @Test func databaseLost() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let old = try db.records(ticket: Self.ticket)
    let oldCapture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try old.protect(bytes, capture: oldCapture)
    try db.queue.close()
    try FileManager.default.removeItem(at: files.file)
    let staleJournal = folder.appending(path: "honome.sqlite-wal")
    try Data("fixture journal".utf8).write(to: staleJournal)
    guard case .missing = try files.openExisting() else {
      Issue.record("A missing database should require sign-in")
      return
    }
    #expect(!FileManager.default.fileExists(atPath: staleJournal.path))
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
    let current = try Self.capture()
    _ = try next.protect(bytes, capture: current)
    guard let batch = try next.recoveryBatches().first else {
      Issue.record("Expected an isolated recovery batch")
      return
    }
    try Self.completeReceive(next)
    let result = try next.reconcile(batch)
    #expect(result.drafts.map(\.capture.context.itemID) == [current.itemID, oldCapture.itemID])
    #expect(try next.reconcile(batch).drafts == result.drafts)
    #expect(try Data(contentsOf: next.originalURL(for: oldCapture)) == bytes)
  }

  /// Requires the initial receive before an isolated original is ever visible.
  @Test func recoveryWaitsForFullReceive() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    _ = try store.protect(Self.jpeg(), capture: Self.capture())
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    #expect(throws: RecordStoreError.recoveryNotReady) { try next.reconcile(batch) }
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
  }

  /// A corrupt database is isolated, the remembered owner can keep recording, and old drafts stay separate.
  @Test func databaseCorrupt() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let old = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try old.protect(bytes, capture: capture)
    try db.queue.close()
    try Data("invalid database".utf8).write(to: files.file)
    guard case .unreadable("corruptDatabase") = try files.openExisting() else {
      Issue.record("The corrupt database should require isolation")
      return
    }
    try files.quarantine(at: .now)
    guard case .unreadable("interruptedRecovery") = try files.openExisting() else {
      Issue.record("The interrupted replacement should continue")
      return
    }
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
    let new = try Self.capture()
    _ = try next.protect(bytes, capture: new)
    #expect(try next.recoverOnLaunch().drafts.first?.capture.context == new)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(
      try next.reconcile(batch).drafts.map(\.capture.context.itemID) == [
        new.itemID, capture.itemID,
      ])
  }

  /// Keeps preview choices and revision in SQLite and rejects stale tickets.
  @Test func editsAndAccountBoundary() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    let before = try Data(contentsOf: capture.name.sidecar(in: store.captures))
    let changed = try store.updateDraft(
      itemID: capture.itemID, expectedRevision: 0, preview: Data([1, 2]))
    #expect(changed.revision == 1)
    #expect(try Data(contentsOf: capture.name.sidecar(in: store.captures)) == before)
    #expect(throws: RecordStoreError.staleRevision) {
      try store.updateDraft(itemID: capture.itemID, expectedRevision: 0, preview: nil)
    }
    #expect(try store.recoverOnLaunch().drafts == [changed])
    try db.saveSignOut(generation: 2, at: .now)
    #expect(throws: RecordStoreError.wrongSession) { try store.recoverOnLaunch() }
    #expect(throws: RecordStoreError.wrongSession) { try store.originalURL(for: capture) }
  }

  /// Recovers the original and the full pending save without changing IDs or outbound bytes.
  @Test func readableQueueRecovery() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let saveID = try Self.recordID()
    let save = saveID.uuidString.lowercased()
    let meal = UUID().uuidString.lowercased()
    let original = try store.protect(bytes, capture: capture)
    let raw = Data(
      """
      { "kind":"save", "owner":"\(Self.ticket.accountId)", "op":"\(save)", "saveId":"\(save)",
        "item":{"itemId":"\(capture.name.item)"},
        "photo":{"photoId":"\(capture.name.photo)", "sha256":"\(original.capture.photo.sha256)",
          "byteCount":\(bytes.count)}, "future":true }
      """.utf8)
    _ = try store.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: saveID) {
      db, owner, draft in
      try Self.savedRows(db, owner: owner, draft: draft, saveID: saveID)
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try db.execute(
        sql: """
          INSERT INTO memberships VALUES (?, ?, ?, ?, ?, 'new', 'automatic', 2, NULL, NULL, 'automatic', 1)
          """, arguments: [owner, capture.name.item, save, meal, save])
      try db.execute(
        sql: """
          INSERT INTO item_locations (account_id, item_id, op, save_id, state)
          VALUES (?, ?, ?, ?, 'pending')
          """, arguments: [owner, capture.name.item, save, save])
      try db.execute(
        sql: """
          INSERT INTO outbox (account_id, op, kind, save_id, meal_id, body, enqueued_at,
            attempts, next_at, build, accepted_seq)
          VALUES (?, ?, 'save', ?, ?, ?, 1, 1, 1, 478, 8)
          """, arguments: [owner, save, save, meal, raw])
      try db.execute(
        sql: "INSERT INTO outbox_items VALUES (?, ?, ?)",
        arguments: [owner, save, capture.name.item])
    }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
    let row = try next.read { db, owner in
      try Row.fetchOne(
        db,
        sql: """
          SELECT body, accepted_seq, replay_order FROM outbox WHERE account_id = ? AND op = ?
          """, arguments: [owner, save])
    }
    #expect(row?["body"] as Data? == raw)
    #expect(row?["accepted_seq"] as Int? == nil)
    #expect(row?["replay_order"] as Int? == 8)
  }

  /// Restores an independently queued place change after its meal is received.
  @Test func standalonePlaceRecovery() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let id = try Self.recordID().uuidString.lowercased()
    let meal = try Self.recordID().uuidString.lowercased()
    let capture = try Self.capture()
    let itemID = capture.name.item
    let raw = Data(
      """
      {"kind":"place","owner":"\(Self.ticket.accountId)","op":"\(id)","saveId":null,
       "decision":{"decisionId":"\(id)","mealId":"\(meal)"},"shop":null}
      """.utf8)
    try store.write { db, owner in
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try db.execute(
        sql: """
          INSERT INTO place_decisions (account_id, decision_id, meal_id, kind, origin, surface, selected_at, depth)
          VALUES (?, ?, ?, 'home', 'user', 'sheet', 1, 1)
          """, arguments: [owner, id, meal])
      try db.execute(
        sql: """
          INSERT INTO outbox (account_id, op, kind, meal_id, body, enqueued_at, attempts, next_at, build)
          VALUES (?, ?, 'place', ?, ?, 1, 0, 1, 478)
          """, arguments: [owner, id, meal, raw])
      try db.execute(
        sql: "INSERT INTO outbox_items VALUES (?, ?, ?)", arguments: [owner, id, itemID])
    }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let photo = try CaptureImage(Self.jpeg(), decode: false).photo
    let restored = RecordDraft(
      capture: .init(
        version: 1, ownerID: Self.owner, context: capture, photo: photo, savedID: nil))
    let saveID = try Self.recordID()
    let save = saveID.uuidString.lowercased()
    try next.write { db, owner in
      try Self.savedRows(db, owner: owner, draft: restored, saveID: saveID)
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, meal])
      try db.execute(
        sql: """
          INSERT INTO memberships VALUES (?, ?, ?, ?, ?, 'new', 'automatic', 2, NULL, NULL, 'automatic', 1)
          """, arguments: [owner, itemID, save, meal, save])
    }
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    let queued = try next.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [owner, id])
    }
    #expect(queued == raw)
  }

  /// Ensures deletion records precede recovery and a previously received save is only reattached.
  @Test func oldRemovalsAndExistingItems() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let deleted = try Self.capture()
    let arrived = try Self.capture()
    let saveID = try Self.recordID()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: deleted)
    try store.write { db, owner in
      try db.execute(
        sql: "INSERT INTO removed_items VALUES (?, ?, ?, 1, NULL, ?)",
        arguments: [owner, deleted.name.item, UUID().uuidString.lowercased(), deleted.name.photo])
      try db.execute(
        sql: "DELETE FROM drafts WHERE account_id = ? AND item_id = ?",
        arguments: [owner, deleted.name.item])
    }
    let existing = try store.protect(bytes, capture: arrived)
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    #expect(try next.recoveryRemovals(in: batch).map(\.itemID) == [deleted.name.item])
    try next.write { db, owner in
      try Self.savedRows(db, owner: owner, draft: existing, saveID: saveID)
      try db.execute(
        sql: "INSERT INTO removed_items VALUES (?, ?, ?, 1, 2, ?)",
        arguments: [owner, deleted.name.item, UUID().uuidString.lowercased(), deleted.name.photo])
    }
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.isEmpty)
    #expect(try Data(contentsOf: next.originalURL(for: arrived)) == bytes)
    #expect(try !FileManager.default.fileExists(atPath: next.originalURL(for: deleted).path))
    #expect(try next.recoveryBatches().isEmpty)
    #expect(try next.recoverOnLaunch().drafts.isEmpty)
  }

  /// Restores a complete isolated draft including remaining measurement and the prior roll job.
  @Test func completeDraftRecovery() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    let revised = try store.updateDraft(
      itemID: capture.itemID, expectedRevision: 0, preview: Data([7, 8]))
    try store.write { db, owner in
      try db.execute(
        sql: "INSERT INTO pending_fixes VALUES (?, ?, ?, 8000, ?, NULL)",
        arguments: [owner, capture.name.item, capture.atMs + 120000, capture.atMs + 2000])
      try db.execute(
        sql: "INSERT INTO roll_jobs VALUES (?, ?, ?, 'download', 'pending', 1, 0, NULL, NULL)",
        arguments: [owner, capture.name.photo, capture.installID?.uuidString.lowercased()])
    }
    try db.queue.close()
    try files.quarantine(at: .now)
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    #expect(try next.reconcile(batch).drafts.first == revised)
    let restored = try next.read { db, owner in
      let remaining = try Int.fetchOne(
        db, sql: "SELECT remaining_ms FROM pending_fixes WHERE account_id = ? AND item_id = ?",
        arguments: [owner, capture.name.item])
      let submitted = try Bool.fetchOne(
        db, sql: "SELECT submitted FROM roll_jobs WHERE account_id = ? AND photo_id = ?",
        arguments: [owner, capture.name.photo])
      return (remaining, submitted)
    }
    #expect(restored.0 == 8000)
    #expect(restored.1 == true)
  }

  /// Restores an orphan with neither a readable database nor a sidecar using file time.
  @Test func originalOnlyAndNoCameraRoll() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (files, db) = try Self.create(folder)
    let store = try db.records(ticket: Self.ticket)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    _ = try store.protect(bytes, capture: capture)
    try FileManager.default.removeItem(at: capture.name.sidecar(in: store.captures))
    try db.queue.close()
    try FileManager.default.removeItem(at: files.file)
    guard case .missing = try files.openExisting() else {
      Issue.record("Expected missing database")
      return
    }
    let (_, replacement) = try Self.create(folder)
    let next = try replacement.records(ticket: Self.ticket)
    let batch = try #require(next.recoveryBatches().first)
    try Self.completeReceive(next)
    let draft = try #require(next.reconcile(batch).drafts.first)
    #expect(draft.capture.context.itemID == capture.itemID)
    #expect(draft.capture.context.photoID == capture.photoID)
    #expect(draft.capture.context.clockSource == .file)
    #expect(draft.capture.context.offsetMinutes == nil)
    #expect(draft.suppressAutomaticRoll)
    #expect(try Data(contentsOf: next.originalURL(for: capture)) == bytes)
  }

  /// Verifies a file-system space failure leaves the original retryable in memory.
  @Test func fullFileSystem() throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let (_, db) = try Self.create(folder)
    let capture = try Self.capture()
    let bytes = try Self.jpeg()
    let failing = try db.records(ticket: Self.ticket) { reached in
      if reached == .beforeOriginalWrite { throw POSIXError(.ENOSPC) }
    }
    #expect(throws: POSIXError(.ENOSPC)) { try failing.protect(bytes, capture: capture) }
    #expect(try failing.recoverOnLaunch().drafts.isEmpty)
    let healthy = try db.records(ticket: Self.ticket)
    #expect(try healthy.protect(bytes, capture: capture).capture.context == capture)
    #expect(try Data(contentsOf: healthy.originalURL(for: capture)) == bytes)
    #expect(RecordStore.requiredCaptureCapacity(recentOriginalSizes: []) == 80 * 1024 * 1024)
  }

  #if os(macOS)
    /// Stops a separate test process without running any defer, closing, or rollback handlers.
    @Test(arguments: CaptureWritePoint.allCases)
    func processDeath(point: CaptureWritePoint) async throws {
      let folder: URL = try Self.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let capture: CaptureContext = try Self.capture()
      let bytes: Data = try Self.jpeg()
      let saveID: UUID = try Self.recordID()
      try await #require(processExitsWith: .signal(SIGKILL)) {
        [
          folder = folder as URL, capture = capture as CaptureContext, bytes = bytes as Data, point,
          saveID = saveID as UUID
        ] in
        let (_, database) = try RecordStorageTests.create(folder)
        let store = try database.records(ticket: RecordStorageTests.ticket) { reached in
          if point == reached {
            kill(getpid(), SIGKILL)
            while true { pause() }
          }
        }
        _ = try store.protect(bytes, capture: capture)
        switch point {
        case .beforeDiscardCommit, .afterDiscardCommit, .beforeDiscardFiles, .afterDiscardOriginal,
          .afterDiscardFiles, .beforeDiscardCleanupCommit, .afterDiscardCleanupCommit:
          try store.discard(capture: capture, expectedRevision: 0)
        default:
          _ = try store.commitProtectedDraft(capture: capture, expectedRevision: 0, saveID: saveID)
          {
            try RecordStorageTests.savedRows($0, owner: $1, draft: $2, saveID: saveID)
          }
        }
      }
      let files = SQLiteAccountFiles(folder: folder)
      guard case .ready(let account) = try files.openExisting() else {
        Issue.record("Expected a readable database after SIGKILL")
        return
      }
      let store = try #require(account as? SQLiteAccountDatabase).records(ticket: Self.ticket)
      let result = try store.recoverOnLaunch()
      let saved = try store.read { db, _ in try store.savedID(db, name: capture.name) }
      switch point {
      case .beforeSidecarWrite, .beforeSidecarRename, .afterSidecarWrite, .beforeOriginalWrite,
        .afterOriginalWrite, .beforeOriginalRename, .afterDiscardCommit, .beforeDiscardFiles,
        .afterDiscardOriginal, .beforeDiscardCleanupCommit, .afterDiscardCleanupCommit,
        .afterDiscardFiles:
        #expect(result.drafts.isEmpty)
        #expect(saved == nil)
        #expect(try !FileManager.default.fileExists(atPath: store.originalURL(for: capture).path))
      case .afterSaveCommit, .beforeSavedSidecar, .afterSavedSidecar:
        #expect(result.drafts.isEmpty)
        #expect(saved == saveID)
        #expect(try store.readSidecar(capture.name, in: store.captures)?.savedID == saveID)
        #expect(try Data(contentsOf: store.originalURL(for: capture)) == bytes)
      case .afterOriginalRename, .beforeDraftCommit, .afterDraftCommit, .beforeSaveCommit,
        .beforeDiscardCommit:
        #expect(result.drafts.map(\.capture.context) == [capture])
        #expect(saved == nil)
        #expect(try Data(contentsOf: store.originalURL(for: capture)) == bytes)
      }
    }
  #endif

  /// Writes the item, photo, and link that the save transaction requires.
  private static func savedRows(
    _ db: Database, owner: String, draft: RecordDraft, saveID: UUID
  ) throws {
    let capture = draft.capture.context
    let photo = draft.capture.photo
    let name = capture.name
    let save = saveID.uuidString.lowercased()
    try db.execute(
      sql: """
        INSERT INTO items (account_id, item_id, save_id, at, offset_min, clock_source,
          saved_at, method, platform, app_version, build, install_id)
        VALUES (?, ?, ?, ?, ?, 'capture', ?, 'camera', 'ios', '1', 478, ?)
        """,
      arguments: [
        owner, name.item, save, capture.atMs, capture.offsetMinutes,
        capture.atMs, capture.installID?.uuidString.lowercased(),
      ])
    try db.execute(
      sql: """
        INSERT INTO photos (account_id, photo_id, at, offset_min, clock_source, sha256,
          byte_count, media_type, pixel_w, pixel_h, orientation)
        VALUES (?, ?, ?, ?, 'capture', ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, name.photo, capture.atMs, capture.offsetMinutes, photo.sha256,
        photo.byteCount, photo.mediaType, photo.pixelWidth, photo.pixelHeight,
        photo.orientation,
      ])
    try db.execute(
      sql: "INSERT INTO item_photos VALUES (?, ?, ?, 0, ?)",
      arguments: [owner, name.item, name.photo, save])
  }

  /// Marks the fixture's complete receive without using a transport.
  private static func completeReceive(_ store: RecordStore) throws {
    try store.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO sync_state (account_id, decoder_version, initial_done) VALUES (?, 1, 1)
          ON CONFLICT (account_id) DO UPDATE SET initial_done = 1
          """, arguments: [owner])
    }
  }

  /// Creates a remembered account and opens its ordinary application database.
  private static func create(_ folder: URL) throws -> (SQLiteAccountFiles, SQLiteAccountDatabase) {
    let files = SQLiteAccountFiles(folder: folder)
    let db = try files.create(
      build: 478, at: .now,
      restoring: .init(
        ticket: ticket, subject: "fixture-subject", email: "fixture@example.invalid",
        signedInAt: .now))
    return (files, try #require(db as? SQLiteAccountDatabase))
  }

  /// Allocates an isolated fixture directory.
  private static func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// Creates a capture input without reading device state.
  private static func capture() throws -> CaptureContext {
    try CaptureContext(
      itemID: recordID(), photoID: recordID(), atMs: 1_800_000_000_000, offsetMinutes: 540,
      timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
  }

  /// Generates a valid record identifier for the fixtures.
  private static func recordID() throws -> UUID {
    let random = withUnsafeBytes(of: UUID().uuid) { Array($0.prefix(10)) }
    return try uuidV7(timestampMs: 1_800_000_000_000, randomBytes: random)
  }

  /// Encodes a real JPEG for decoding, hashing and byte comparison.
  private static func jpeg() throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 32,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let bytes = NSMutableData()
    let encoder = try #require(
      CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil))
    try CGImageDestinationAddImage(encoder, #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(encoder))
    return bytes as Data
  }
}
