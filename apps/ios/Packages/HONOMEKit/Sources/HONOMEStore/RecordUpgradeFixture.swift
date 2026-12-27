#if targetEnvironment(simulator)
  import Foundation
  import GRDB

  extension SQLiteAccountFiles {
    /// Creates an isolated v2 fixture without applying v3. The next normal open does the upgrade.
    @_spi(RecordTests)
    public func createV2RecordFixture(account: RememberedAccount, atMs: Int64) throws {
      guard !FileManager.default.fileExists(atPath: file.path) else { return }
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let queue = try SQLiteAccountDatabase.connect(path: file.path)
      _ = try SQLiteAccountDatabase.make(
        queue: queue, build: 1, at: .now, restoring: account, through: "v2")
      let id = try UUID.recordID(atMs: atMs).recordKey
      let owner = account.ticket.accountId
      let offset =
        TimeZone.current.secondsFromGMT(
          for: Date(timeIntervalSince1970: Double(atMs) / 1000)) / 60
      try queue.write { db in
        let install = try String.fetchOne(db, sql: "SELECT install_id FROM install")
        try db.execute(
          sql: """
            INSERT INTO items VALUES (?, ?, ?, ?, ?, NULL, 'capture', NULL, ?, 'camera', 'ios',
              '1', 1, ?)
            """,
          arguments: [owner, id, id, atMs, offset, atMs, install])
        try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, id])
        try db.execute(
          sql: """
            INSERT INTO memberships VALUES (?, ?, ?, ?, ?, 'new', 'automatic', 1, NULL, NULL,
              'automatic', ?)
            """,
          arguments: [owner, id, id, id, id, atMs])
      }
      try queue.close()
    }
  }
#endif
