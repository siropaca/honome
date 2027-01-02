import Foundation
import GRDB
import Synchronization
import Testing

@testable import HONOMEStore

struct AccountWALTests {
  @Test func onlyCommittedRecordChangesRequestAFullSync() throws {
    let workspace = ReviewWorkspace()
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let database = try #require(
      files.create(build: 478, at: .now, restoring: nil) as? SQLiteAccountDatabase)
    let calls = Mutex<[String]>([])
    let worker = DispatchQueue(label: "wal-test")  // check-literals: allow dispatch queue label
    let maintenance = AccountWALMaintenance(file: files.file, worker: worker) { url in
      calls.withLock { $0.append(url.lastPathComponent) }
    }
    maintenance.observe(database.queue)

    try database.queue.writeWithoutTransaction { db in
      try db.inTransaction {
        try db.execute(sql: "INSERT INTO meals VALUES ('fixture', 'discarded')")
        return .rollback
      }
    }
    worker.sync {}
    #expect(calls.withLock { $0.isEmpty })
    try database.queue.write { db in
      try db.execute(sql: "INSERT INTO meals VALUES ('fixture', 'one'), ('fixture', 'two')")
    }
    worker.sync {}
    #expect(calls.withLock { $0 == ["honome.sqlite-wal"] })
    try database.queue.write { db in
      try db.execute(
        sql: """
          INSERT INTO meal_questions (account_id, meal_id, asked_at, offset_min, asked_here, dirty)
          VALUES ('fixture', 'one', 100, 0, 1, 1)
          """)
    }
    worker.sync {}
    #expect(calls.withLock { $0.count } == 2)
  }

  @Test func checkpointSkipsBusyReadersAndWritersThenTruncates() throws {
    let workspace = ReviewWorkspace()
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let database = try #require(
      files.create(build: 478, at: .now, restoring: nil) as? SQLiteAccountDatabase)
    let maintenance = AccountWALMaintenance(file: files.file)
    try database.queue.write { db in
      try db.execute(sql: "INSERT INTO meals VALUES ('fixture', 'one')")
      #expect(!maintenance.checkpoint())
    }
    try database.queue.read { db in
      let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM meals")
      #expect(count == 1)
      #expect(!maintenance.checkpoint())
    }
    #expect(maintenance.checkpoint())
    let log = files.folder.appending(path: "honome.sqlite-wal")
    #expect(try log.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0)
    try database.queue.close()
    guard case .ready(let opened) = try files.openExisting() else {
      Issue.record("Database did not reopen after checkpoint")
      return
    }
    let reopened = try #require(opened as? SQLiteAccountDatabase)
    let meal = try reopened.queue.read { try String.fetchOne($0, sql: "SELECT meal_id FROM meals") }
    #expect(meal == "one")
    try reopened.queue.close()
  }

  /// The background checkpoint holds the write lock on its own connection for a moment.
  @Test func recordWritesWaitForAnotherConnectionToReleaseTheWriteLock() async throws {
    let workspace = ReviewWorkspace()
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let database = try #require(
      files.create(build: 478, at: .now, restoring: nil) as? SQLiteAccountDatabase)
    let other = try DatabaseQueue(path: files.file.path)
    let locked = AsyncStream<Void>.makeStream()
    let holder = Task {
      try await other.write { _ in
        locked.continuation.finish()
        Thread.sleep(forTimeInterval: 0.3)
      }
    }
    for await _ in locked.stream {}
    try await database.queue.write { db in
      try db.execute(sql: "INSERT INTO meals VALUES ('fixture', 'one')")
    }
    try await holder.value
    let count = try await database.queue.read { db in
      try Int.fetchOne(db, sql: "SELECT count(*) FROM meals")
    }
    #expect(count == 1)
  }

  @Test func heatAndLowPowerPausePreviewBackfill() {
    #expect(RecordStorage.permitsPreviewBackfill(lowPower: false, thermalState: .nominal))
    #expect(RecordStorage.permitsPreviewBackfill(lowPower: false, thermalState: .fair))
    #expect(!RecordStorage.permitsPreviewBackfill(lowPower: false, thermalState: .serious))
    #expect(!RecordStorage.permitsPreviewBackfill(lowPower: false, thermalState: .critical))
    #expect(!RecordStorage.permitsPreviewBackfill(lowPower: true, thermalState: .nominal))
  }
}
