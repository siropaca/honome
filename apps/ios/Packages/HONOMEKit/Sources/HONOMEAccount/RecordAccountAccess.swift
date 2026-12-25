import HONOMEStore

extension SessionManager {
  /// Binds records to the already-open account database and its current session.
  public func recordStorage(version: String) -> RecordStorage? {
    guard let ticket = sessionTicket, let database = database as? SQLiteAccountDatabase else {
      return nil
    }
    return database.recordStorage(ticket: ticket, build: .init(version: version, number: build))
  }
}
