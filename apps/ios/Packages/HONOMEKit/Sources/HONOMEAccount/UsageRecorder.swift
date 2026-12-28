import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

/// A verified privacy decision for this signed-in account. Unknown state pauses collection.
public enum UsageConsent: Equatable, Sendable {
  case unknown, denied
  case confirmed(privacyOrdinal: Int)

  /// Uses only the privacy decision and version verified for the current session.
  init(privacy: MeResponseConsentsPrivacy?) {
    guard let privacy else {
      self = .unknown
      return
    }
    if !privacy.allowed {
      self = .denied
    } else if let ordinal = privacy.confirmedOrdinal {
      self = .confirmed(privacyOrdinal: ordinal)
    } else {
      self = .unknown
    }
  }

  var permitsCollection: Bool {
    if case .confirmed(let ordinal) = self { return ordinal >= 1 }
    return false
  }
}

/// Only the kind of selected place is collected.
public enum UsagePlace: Sendable {
  case shop, home, region

  fileprivate var detail: UsageEventsRequestEventsItemDetail {
    switch self {
    case .shop: .shop
    case .home: .home
    case .region: .region
    }
  }
}

/// The common permission outcomes available from all system prompts.
public enum UsagePermissionAnswer: Sendable {
  case allowed, denied, restricted

  fileprivate var wire: UsageEventsRequestEventsItemAnswer {
    switch self {
    case .allowed: .allowed
    case .denied: .denied
    case .restricted: .restricted
    }
  }
}

/// Reduced accuracy can be recorded only for location.
public enum UsagePermission: Sendable {
  case camera(UsagePermissionAnswer)
  case location(LocationAnswer)
  case photoLibraryAdd(UsagePermissionAnswer)

  public enum LocationAnswer: Sendable {
    case decision(UsagePermissionAnswer)
    case reduced
  }

  fileprivate var fields: (UsageEventsRequestEventsItemDetail, UsageEventsRequestEventsItemAnswer) {
    switch self {
    case .camera(let answer): (.camera, answer.wire)
    case .location(.reduced): (.location, .reduced)
    case .location(.decision(let answer)): (.location, answer.wire)
    case .photoLibraryAdd(let answer): (.photoLibraryAdd, answer.wire)
    }
  }
}

/// Buffers a small, typed usage stream independently of record and photo transport.
public actor UsageRecorder {
  private let storage: RecordStorage
  private let ticket: SessionTicket
  private let clock: any AccountClock
  private let uptime: @Sendable () -> ContinuousClock.Instant
  private let build: Int
  private let send: @Sendable (UsageEventsRequest) async throws -> UsageEventsResponse
  private let isActive: @Sendable () async -> Bool
  private let recorder = UUID().uuidString.lowercased()
  private var consent: UsageConsent = .unknown
  private var consentRevision = 0
  private var stopped = false
  private var running = false
  private var idle: Task<Void, Never>?
  private let clockOrigin: ContinuousClock.Instant
  private var retryAt: ContinuousClock.Instant?

  /// Binds collection and acknowledgment to a single account generation.
  init(
    storage: RecordStorage, ticket: SessionTicket, clock: any AccountClock, build: Int,
    uptime: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
    send: @escaping @Sendable (UsageEventsRequest) async throws -> UsageEventsResponse,
    isActive: @escaping @Sendable () async -> Bool
  ) {
    self.storage = storage
    self.ticket = ticket
    self.clock = clock
    self.build = build
    self.uptime = uptime
    self.clockOrigin = uptime()
    self.send = send
    self.isActive = isActive
  }

  deinit { idle?.cancel() }

  /// Applies a verified decision. Withdrawal cancels the sender and discards queued rows.
  public func setConsent(_ consent: UsageConsent) async {
    guard !stopped else { return }
    consentRevision &+= 1
    self.consent = consent
    if !consent.permitsCollection { pauseUpload() }
    let discard: Bool
    if case .denied = consent { discard = true } else { discard = false }
    try? await storage.updateUsageConsent(
      recorder: recorder, revision: consentRevision, granted: consent.permitsCollection,
      discard: discard)
  }

  /// Records an authenticated app opening.
  public func appOpen() async { await append(.appOpen) }
  /// Records opening the record camera.
  public func cameraOpen() async { await append(.cameraOpen) }
  /// Records an accepted shutter action.
  public func shutter() async { await append(.shutter) }
  /// Records a successful local save.
  public func save() async { await append(.save) }
  /// Records a committed retake choice.
  public func retake() async { await append(.retake) }
  /// Records a locally committed place choice, including clearing the place.
  public func placeChange(_ place: UsagePlace?) async {
    await append(.placeChange, detail: place?.detail)
  }
  /// Records a successful local removal.
  public func remove() async { await append(.remove) }
  /// Records a successful explicit download to the camera roll.
  public func download() async { await append(.download) }
  /// Counts an explicitly opened meal review after it is displayed.
  public func mealReview() async { await append(.init(rawValue: "mealReview")) }
  /// Counts one completed jump to a different month.
  public func monthJump() async { await append(.init(rawValue: "monthJump")) }
  /// Records the system's result when a requested permission is answered.
  public func permission(_ result: UsagePermission) async {
    let (detail, answer) = result.fields
    await append(.permission, detail: detail, answer: answer)
  }

  /// Supplies permission for the store to count one local edit action in its transaction.
  public func editUsageConsent() async -> RecordEditUsageConsent? {
    let revision = consentRevision
    guard await isActive(), allows(revision) else { return nil }
    let (wall, uptimeMs) = sampleTime()
    return .init(recorder: recorder, revision: revision, wall: wall, uptimeMs: uptimeMs)
  }

  /// Starts at most one low-priority batch after record work is idle.
  func scheduleIdleUpload() {
    guard idle == nil, !stopped, consent.permitsCollection else { return }
    idle = Task(priority: .utility) { [weak self] in await self?.flushIdleUpload() }
  }

  /// Cancels usage network work when record activity resumes.
  func pauseUpload() { idle?.cancel() }

  /// Invalidates all work after leaving the owning session.
  func stop() {
    stopped = true
    pauseUpload()
  }

  /// Clears a finished idle task so a later record pass can initiate another batch.
  private func flushIdleUpload() async {
    defer { idle = nil }
    await flush()
  }

  /// Takes a stable batch, retaining original IDs and payload on transport errors.
  func flush() async {
    let revision = consentRevision
    guard !Task.isCancelled, await isActive(),
      !running, allows(revision), retryAt.map({ $0 <= uptime() }) ?? true
    else { return }
    running = true
    defer { running = false }
    let (wall, uptimeMs) = sampleTime()
    do {
      guard
        let request = try await storage.queuedUsage(
          wall: wall, uptimeMs: uptimeMs, recorder: recorder, revision: revision),
        request.owner == ticket.accountId, allows(revision), !Task.isCancelled
      else { return }
      let reply = try await send(request)
      guard !Task.isCancelled, await isActive(), allows(revision) else { return }
      try await storage.acknowledgeUsage(
        reply, request: request, recorder: recorder, revision: revision)
    } catch {
      guard !Task.isCancelled, allows(revision) else { return }
      let wait = RecordSyncRetry.schedule(attempt: 1, error: error, now: clock.now(), jitter: 0)
      retryAt = uptime().advanced(by: .seconds(wait.seconds))
    }
  }

  /// Enqueues without logging errors or requiring the originating action to succeed again.
  private func append(
    _ name: UsageEventsRequestEventsItemName,
    detail: UsageEventsRequestEventsItemDetail? = nil,
    answer: UsageEventsRequestEventsItemAnswer? = nil
  ) async {
    let revision = consentRevision
    guard await isActive(), allows(revision) else { return }
    let (wall, uptimeMs) = sampleTime()
    let event = UsageEventsRequestEventsItem(
      eventId: UUID.screenRecordID(atMs: wall).uuidString.lowercased(), name: name,
      occurredAt: Date(timeIntervalSince1970: Double(wall) / 1_000),
      detail: detail, answer: answer, build: build)
    try? await storage.enqueueUsage(
      event, wall: wall, uptimeMs: uptimeMs, recorder: recorder, revision: revision)
  }

  /// Checks that no consent change overtook work while the actor was suspended.
  private func allows(_ revision: Int) -> Bool {
    !stopped && consentRevision == revision && consent.permitsCollection
  }

  /// Separates the wire timestamp from the running queue age.
  private func sampleTime() -> (Int64, Int64) {
    let wall = Int64(min(253_402_300_799_999, max(0, clock.now().timeIntervalSince1970 * 1_000)))
    let parts = clockOrigin.duration(to: uptime()).components
    let uptimeMs = parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000
    return (wall, uptimeMs)
  }
}
