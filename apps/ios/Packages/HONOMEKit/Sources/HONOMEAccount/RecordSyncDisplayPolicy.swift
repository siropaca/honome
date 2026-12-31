/// Selects the shared synchronization presentation from persisted and transport state.
public struct RecordSyncDisplayPolicy: Sendable {
  public struct Input: Sendable {
    var unsynced: Int
    var removed: Int
    var days: Int
    var expired: Bool
    var restoring: Bool
    var hasRecords: Bool
    var reason: RecordSyncFailureReason?
    var elapsedLoadingMs: Int64
    var running: Bool
    var path: RecordSyncNetworkPath
    var serverWaiting: Bool
    var unreadable: Bool
    var photoDelay: RecordSyncFailureReason?
    var otherPhone: Bool

    public init(
      unsynced: Int = 0, removed: Int = 0, days: Int = 0, expired: Bool = false,
      restoring: Bool = false, hasRecords: Bool = false, reason: RecordSyncFailureReason? = nil,
      elapsedLoadingMs: Int64 = 0, running: Bool = false, path: RecordSyncNetworkPath = .unreported,
      serverWaiting: Bool = false, unreadable: Bool = false,
      photoDelay: RecordSyncFailureReason? = nil, otherPhone: Bool = false
    ) {
      self.unsynced = unsynced
      self.removed = removed
      self.days = days
      self.expired = expired
      self.restoring = restoring
      self.hasRecords = hasRecords
      self.reason = reason
      self.elapsedLoadingMs = elapsedLoadingMs
      self.running = running
      self.path = path
      self.serverWaiting = serverWaiting
      self.unreadable = unreadable
      self.photoDelay = photoDelay
      self.otherPhone = otherPhone
    }
  }

  public enum Progress: Equatable, Sendable { case restoring, done, running, waiting, stuck }
  public enum Notice: Equatable, Sendable {
    case expired(caution: Bool)
    case stalled, update, photoDelay, otherPhone
  }

  public static let initialListDelayMs: Int64 = 8_000
  private let input: Input

  public init(_ input: Input) { self.input = input }

  public var cause: RecordSyncFailureReason? {
    if input.expired { return nil }
    if input.path == .offline { return .offline }
    if input.serverWaiting { return .service }
    if input.path == .requiresConnection { return .unknown }
    return input.reason
  }

  private var stalled: Bool { input.unsynced > 0 && input.days >= 3 }

  public var progress: Progress {
    if input.unsynced == 0 && input.removed == 0 {
      return input.restoring ? .restoring : .done
    }
    if !input.expired, input.running, cause != .offline { return .running }
    return stalled ? .stuck : .waiting
  }

  public var notice: Notice? {
    if input.expired { return .expired(caution: stalled) }
    if stalled { return .stalled }
    if input.unreadable { return .update }
    if input.photoDelay != nil, input.photoDelay != .unknown { return .photoDelay }
    if input.otherPhone { return .otherPhone }
    return nil
  }

  public var listDelay: RecordSyncFailureReason? {
    guard input.restoring, !input.hasRecords, input.elapsedLoadingMs >= Self.initialListDelayMs,
      cause == .offline || cause == .service
    else { return nil }
    return cause
  }

  public var offersRetry: Bool { !input.running && progress != .done && cause == .unknown }

  public var saysSyncLater: Bool {
    progress == .waiting && (cause == .offline || cause == .service)
  }
}
