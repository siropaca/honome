import Foundation
import Synchronization

public final class InMemoryAccountFiles: AccountDatabaseFiles {
  private let database = Mutex<SQLiteAccountDatabase?>(nil)

  public init() {}

  public func openExisting() -> DatabaseAccess {
    database.withLock { $0.map(DatabaseAccess.ready) ?? .missing }
  }

  public func create(
    build: Int, at: Date, restoring: RememberedAccount?
  ) throws -> any AccountDatabase {
    try database.withLock { current in
      let store = try SQLiteAccountDatabase.inMemory(build: build, at: at, restoring: restoring)
      current = store
      return store
    }
  }

  public func quarantine(at: Date) { database.withLock { $0 = nil } }
}
