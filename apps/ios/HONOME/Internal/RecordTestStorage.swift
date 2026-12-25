#if INTERNAL && targetEnvironment(simulator)
  import Foundation
  import HONOMEDomain
  import HONOMEStore

  /// Opens only the simulator's named fixture database, retaining it across process restarts.
  enum RecordTestStorage {
    static var id: UUID? {
      let arguments = ProcessInfo.processInfo.arguments
      guard let flag = arguments.firstIndex(of: "-record-test"), flag + 1 < arguments.count
      else { return nil }
      return UUID(uuidString: arguments[flag + 1])
    }

    /// Prepares the real record tables without connecting the account fixture to a server.
    static func open(_ id: UUID) async -> RecordStorage? {
      await Task.detached {
        let folder = URL.applicationSupportDirectory.appending(path: "RecordUITests")
          .appending(path: id.uuidString)
        let files = SQLiteAccountFiles(folder: folder)
        let ticket = SessionTicket(
          accountId: id.uuidString.lowercased(), sessionId: id.uuidString.lowercased(),
          generation: 1)
        let fixture = RememberedAccount(
          ticket: ticket, subject: "fixture", email: "fixture@example.invalid", signedInAt: .now)
        let database: any AccountDatabase
        do {
          switch try files.openExisting() {
          case .ready(let existing): database = existing
          case .missing: database = try files.create(build: 1, at: .now, restoring: fixture)
          case .unreadable: return nil
          }
          return (database as? SQLiteAccountDatabase)?.recordStorage(
            ticket: ticket, build: RecordBuild(version: "1", number: 1))
        } catch {
          return nil
        }
      }.value
    }
  }
#endif
