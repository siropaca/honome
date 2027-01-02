#if targetEnvironment(simulator)
  import Foundation
  import GRDB

  extension RecordStorage {
    @_spi(RecordTests)
    public func corruptEditDraftForTest(_ item: UUID) throws {
      let payload = RecordEditDraftPayload(start: try itemEditContext(item))
      let revision = try itemEditDraftRevision(item)
      _ = try writeItemEditDraft(payload, expectedRevision: revision, updatedAt: 1)
      try access { store in
        try store.write { db, owner in
          try db.execute(
            sql: "UPDATE edit_drafts SET payload = ? WHERE account_id = ? AND item_id = ?",
            arguments: [Data(), owner, item.recordKey])
        }
      }
    }
  }

  extension SQLiteAccountFiles {
    /// Creates an isolated v2 fixture without applying v3. The next normal open does the upgrade.
    @_spi(RecordTests)
    public func createV2RecordFixture(account: RememberedAccount, atMs: Int64, photo: Data)
      async throws
    {
      guard !FileManager.default.fileExists(atPath: file.path) else { return }
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let queue = try SQLiteAccountDatabase.connect(path: file.path)
      _ = try SQLiteAccountDatabase.make(
        queue: queue, build: 1, at: .now, restoring: account, through: "v2")
      // Lend the current save path newer columns and arrangement tables while building the v2 data.
      let arranged = try SQLiteAccountDatabase.sql(named: "v8")
        .replacing("ALTER TABLE item_edits ADD COLUMN pair_op TEXT;", with: "")
      try await queue.write { db in
        try db.execute(sql: arranged)
        try db.execute(
          sql: """
            ALTER TABLE sync_state ADD COLUMN wait_since INTEGER;
            ALTER TABLE sync_state ADD COLUMN expired_at INTEGER;
            ALTER TABLE local_photos ADD COLUMN first_upload TEXT;
            ALTER TABLE drafts ADD COLUMN notified_at INTEGER;
            ALTER TABLE memberships ADD COLUMN counts_as_latest INTEGER NOT NULL DEFAULT 1
            """)
      }
      let database = SQLiteAccountDatabase(
        queue: queue, recovered: true, recordsFolder: recordsDirectory)
      let storage = database.recordStorage(
        ticket: account.ticket, build: .init(version: "1", number: 1))
      let item = try UUID.recordID(atMs: atMs)
      let photoID = try UUID.recordID(atMs: atMs)
      let offset =
        TimeZone.current.secondsFromGMT(
          for: Date(timeIntervalSince1970: Double(atMs) / 1000)) / 60
      let capture = CaptureContext(
        itemID: item, photoID: photoID, atMs: atMs, offsetMinutes: offset,
        timeZone: nil, position: nil, appVersion: "1", build: 1,
        installID: try await storage.recordInstallID())
      let draft = try await storage.protect(photo, capture: capture, intent: .init())
      let shown = RecordSaveView(
        itemID: item, revision: draft.revision, mealID: item, action: .new,
        basis: .automatic, count: 1, place: nil, shownDecisionID: nil, choice: .automatic)
      _ = try await storage.access { try $0.save(capture: capture, shown: shown, atMs: atMs) }
      try await queue.write { db in
        try db.execute(
          sql: """
            ALTER TABLE sync_state DROP COLUMN wait_since;
            ALTER TABLE sync_state DROP COLUMN expired_at;
            ALTER TABLE local_photos DROP COLUMN first_upload;
            ALTER TABLE drafts DROP COLUMN notified_at;
            ALTER TABLE memberships DROP COLUMN counts_as_latest;
            DROP VIEW record_meal_items;
            DROP VIEW record_memberships;
            DROP TABLE arranged_items;
            DROP TABLE arrangements
            """)
        try db.execute(
          sql: """
            INSERT OR REPLACE INTO sync_state (account_id, epoch, cursor, anchor, decoder_version,
              retry_build, initial_done) VALUES (?, ?, 1, ?, 1, 1, 1)
            """,
          arguments: [
            account.ticket.accountId, UUID().recordKey, String(repeating: "0", count: 64),
          ])
      }
      try queue.close()
    }
  }
#endif
