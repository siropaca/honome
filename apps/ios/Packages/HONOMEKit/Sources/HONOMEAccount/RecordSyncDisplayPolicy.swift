/// Selects the shared synchronization presentation from persisted and transport state.
public struct RecordSyncDisplayPolicy: Sendable {
  public struct Input: Sendable {
    var unsynced: Int
    var removed: Int
    var days: Int
    var waitDays: Int
    var expired: Bool
    var restoring: Bool
    var hasRecords: Bool
    var reason: RecordSyncFailureReason?
    var elapsedLoadingMs: Int64
    var running: Bool
    var manualRunning: Bool
    var path: RecordSyncNetworkPath
    var serverWaiting: Bool
    var unreadable: Bool
    var photoDelay: RecordSyncFailureReason?
    var otherPhone: Bool

    public init(
      unsynced: Int = 0, removed: Int = 0, days: Int = 0, waitDays: Int = 0, expired: Bool = false,
      restoring: Bool = false, hasRecords: Bool = false, reason: RecordSyncFailureReason? = nil,
      elapsedLoadingMs: Int64 = 0, running: Bool = false, manualRunning: Bool = false,
      path: RecordSyncNetworkPath = .unreported,
      serverWaiting: Bool = false, unreadable: Bool = false,
      photoDelay: RecordSyncFailureReason? = nil, otherPhone: Bool = false
    ) {
      self.unsynced = unsynced
      self.removed = removed
      self.days = days
      self.waitDays = waitDays
      self.expired = expired
      self.restoring = restoring
      self.hasRecords = hasRecords
      self.reason = reason
      self.elapsedLoadingMs = elapsedLoadingMs
      self.running = running
      self.manualRunning = manualRunning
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

  private var stalled: Bool { input.unsynced > 0 && max(input.days, input.waitDays) >= 3 }

  public var progress: Progress {
    if !input.expired, input.manualRunning, cause != .offline,
      input.restoring || input.unsynced > 0 || input.removed > 0
    {
      return .running
    }
    if input.unsynced == 0 && input.removed == 0 {
      return input.restoring ? .restoring : .done
    }
    if !input.expired, input.running, cause == nil { return .running }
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

  public var offersRetry: Bool {
    !input.expired && !input.running && !input.manualRunning && progress != .done
      && cause == .unknown
  }

  public var saysSyncLater: Bool {
    progress == .waiting && (cause == .offline || cause == .service)
  }
}

/// Bridges the time between a manual retry request and the worker's first published pass result.
public struct RecordSyncManualDisplay: Sendable {
  private var pass: UInt64?
  private var initialReason: RecordSyncFailureReason?
  public private(set) var deadline: Int64?
  public var isPending: Bool { pass != nil }

  public init() {}

  public mutating func begin(pass: UInt64, reason: RecordSyncFailureReason?, atMs: Int64) {
    self.pass = pass
    initialReason = reason
    deadline = atMs + 10_000
  }

  public mutating func update(
    completedPasses: UInt64, reason: RecordSyncFailureReason?, running: Bool, atMs: Int64
  ) {
    guard let pass else { return }
    if completedPasses != pass || (reason != nil && reason != initialReason)
      || (deadline.map { atMs >= $0 } == true && !running)
    {
      self = .init()
    }
  }
}
