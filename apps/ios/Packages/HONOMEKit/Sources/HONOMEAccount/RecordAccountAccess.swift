import HONOMEDomain
import HONOMEStore

extension SessionManager {
  /// Binds records to the already-open account database and its current session.
  public func recordStorage(version: String, expected: SessionTicket? = nil) -> RecordStorage? {
    guard let ticket = sessionTicket, expected == nil || ticket == expected else { return nil }
    return recordStorage(for: ticket, version: version)
  }

  /// Binds local record work to the remembered owner even when the network session has expired.
  public func recordLocalStorage(version: String, expected: SessionTicket) -> RecordStorage? {
    guard state.account?.ticket == expected else { return nil }
    return recordStorage(for: expected, version: version)
  }

  /// Reads only the remembered owner's local work before signing out.
  public func recordSignOutStorage(version: String, expected: SessionTicket) -> RecordStorage? {
    recordLocalStorage(version: version, expected: expected)
  }

  /// Prevents a delayed confirmation from signing out a replacement account.
  public func signOut(expected ticket: SessionTicket) throws {
    guard state.account?.ticket == ticket else { throw AccountOperationError.stale }
    try signOut()
  }

  /// Rechecks the presented summary in the same transaction that invalidates local access.
  public func signOut(expected ticket: SessionTicket, confirming summary: RecordSignOutSummary)
    throws
  {
    guard state.account?.ticket == ticket else { throw AccountOperationError.stale }
    try signOut(confirming: (ticket, summary))
  }

  /// Shares the storage actor between location, receipt application, and the signed-in screens.
  private func recordStorage(for ticket: SessionTicket, version: String) -> RecordStorage? {
    if let cached = recordStorageCache, cached.ticket == ticket, cached.version == version {
      return cached.storage
    }
    guard let database = database as? SQLiteAccountDatabase else { return nil }
    let storage = database.recordStorage(
      ticket: ticket, build: .init(version: version, number: build))
    recordStorageCache = (ticket, version, storage)
    return storage
  }
}
