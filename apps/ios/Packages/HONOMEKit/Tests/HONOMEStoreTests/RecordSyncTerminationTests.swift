#if os(macOS)
  import Darwin
  import Foundation
  import GRDB
  import HONOMEAPI
  import Testing

  @testable import HONOMEStore

  extension RecordSyncStoreTests {
    /// Reopens the same SQLite file after SIGKILL before or after its receive transaction commits.
    @Test(arguments: [true, false])
    func syncReopensAfterKill(beforeCommit: Bool) async throws {
      let folder = try Fixture.folder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let (_, database) = try Fixture.create(folder)
      try database.queue.close()
      let owner = Fixture.ticket.accountId
      let epoch = UUID().recordKey
      let item = try Fixture.recordID().recordKey
      let op = try Fixture.recordID().recordKey
      let now = recordDate(1_798_195_200_001)
      let body = RemoveRecordBody(
        owner: owner, op: op, changedAt: now, itemId: item, removedAt: now, photoId: nil)
      let bytes = try APICodec.encoder().encode(body)
      let entry = RecordsChangesResponseEntriesItem(
        seq: 1, op: op, kind: "remove", body: String(decoding: bytes, as: UTF8.self),
        digest: OriginalPhoto.digest(bytes))
      let page = RecordsChangesResponse(
        owner: owner, epoch: epoch, high: 1, entries: [entry], more: false)

      _ = try await #require(processExitsWith: .signal(SIGKILL)) {
        [
          folder = folder as URL, owner = owner as String, epoch = epoch as String,
          page = page as RecordsChangesResponse, beforeCommit = beforeCommit as Bool
        ] in
        let storage = try Self.openTerminationFixture(folder)
        try await storage.acceptSyncHead(
          .init(owner: owner, epoch: epoch, high: 1, needPhotoIds: [], more: false))
        if beforeCommit {
          try await storage.write { db, _ in
            db.add(
              function: DatabaseFunction("fixture_halt", argumentCount: 0) { _ in
                Self.killTerminationFixture()
              })
            try db.execute(
              sql: """
                CREATE TEMP TRIGGER kill_sync_cursor BEFORE UPDATE OF cursor ON sync_state
                BEGIN SELECT fixture_halt(); END
                """)
          }
        }
        try await storage.receiveSyncPage(page, through: 1)
        if !beforeCommit { Self.killTerminationFixture() }
      }

      let reopened = try Self.openTerminationFixture(folder)
      #expect(try await reopened.syncPosition().cursor == (beforeCommit ? 0 : 1))
      #expect(try await reopened.syncStatus().removedItemIDs.count == (beforeCommit ? 0 : 1))
      if beforeCommit { try await reopened.receiveSyncPage(page, through: 1) }
      #expect(try await reopened.syncStatus().removedItemIDs.map(\.recordKey) == [item])
      #expect(try await reopened.syncPosition().anchor == op)
    }

    /// Keeps the child alive until the kernel delivers its own hard-stop signal.
    private static func killTerminationFixture() -> Never {
      _ = Darwin.kill(Darwin.getpid(), SIGKILL)
      while true { _ = Darwin.pause() }
    }

    /// Opens the prepared test database without creating or refreshing an account.
    private static func openTerminationFixture(_ folder: URL) throws -> RecordStorage {
      guard case .ready(let database) = try SQLiteAccountFiles(folder: folder).openExisting(),
        let sqlite = database as? SQLiteAccountDatabase
      else { throw RecordStoreError.unavailable }
      return sqlite.recordStorage(ticket: Fixture.ticket, build: .init(version: "1", number: 478))
    }
  }
#endif
