import Foundation
import HONOMEAPI
import HONOMEStore

/// The last path reported by the system. Before its first report the worker can try the network.
public enum RecordSyncNetworkPath: Equatable, Sendable {
  case unreported, available, offline, requiresConnection
}

/// Display reasons from transport results, before those results become retry intervals.
public enum RecordSyncFailureReason: Equatable, Sendable {
  case offline, service, unknown

  static func classify(_ error: any Error) -> Self? {
    if let url = error as? URLError {
      switch url.code {
      case .cancelled: return nil
      case .notConnectedToInternet: return .offline
      default: return .unknown
      }
    }
    if error is CancellationError { return nil }
    if let account = error as? AccountOperationError {
      return account == .stale ? nil : .unknown
    }
    if let record = error as? RecordSyncError {
      switch record {
      case .reset, .sessionChanged: return nil
      default: return .unknown
      }
    }
    if let store = error as? RecordStoreError {
      return store == .invalidOriginal ? .unknown : nil
    }
    guard let failure = error as? HTTPFailure else { return .unknown }
    guard failure.update == nil, failure.syncReset == nil, failure.status != 401 else { return nil }
    switch failure.problem?.code {
    case .serverError, .unavailable, .busy, .rateLimited: return .service
    case .accessTokenInvalid, .sessionExpired, .sessionRevoked, .ownerMismatch, .syncReset,
      .clientTooOld, .photoMissing, .photoCorrupt, .retired, .photoErased, .previewUnavailable:
      return nil
    default: return failure.status == 429 ? .service : .unknown
    }
  }

  static func combined(_ reasons: some Sequence<Self>) -> Self? {
    var result: Self?
    for reason in reasons {
      if let result, result != reason { return .unknown }
      result = reason
    }
    return result
  }
}

/// Live transport state to use alongside the account phase and the persisted pending counts.
public struct RecordSyncActivity: Equatable, Sendable {
  public let isSyncing: Bool
  public let reason: RecordSyncFailureReason?
  public let photoReasons: [UUID: RecordSyncFailureReason]
  public let unavailablePhotoReasons: [UUID: RecordSyncFailureReason]
  public let passInProgress: Bool
  public let completedPasses: UInt64
  public let outgoingReceipts: UInt64
  public let path: RecordSyncNetworkPath
  public let readProgress: RecordSyncReadProgress?

  /// Use for a photo whose local state already indicates that it is waiting for the network.
  public func reason(forWaitingPhoto id: UUID) -> RecordSyncFailureReason? {
    switch path {
    case .offline: return .offline
    case .requiresConnection: return .unknown
    case .available, .unreported: return photoReasons[id]
    }
  }
}

public enum RecordSyncRetryResult: Equatable, Sendable {
  case scheduled, alreadySyncing
  case serverDelay(until: Int64)
  case offline, signInRequired, unavailable
}

extension RecordSync {
  struct DeferredReason {
    let epoch: String
    let code: String
    let repair: Bool
    var reason: RecordSyncFailureReason?
  }

  /// Reads the synchronization state for the worker's current session.
  public func syncActivity() async -> RecordSyncActivity {
    if stopped { return activity(for: nil) }
    return activity(for: try? await readActivityWork())
  }

  private func readActivityWork(atMs: Int64? = nil) async throws -> RecordSyncActivityWork {
    try await storage.syncActivityWork(
      originals: Set(originalReasons.keys), previews: Set(previewReasons.keys), deadlineAtMs: atMs)
  }

  private func activity(for work: RecordSyncActivityWork?) -> RecordSyncActivity {
    guard !stopped else {
      return RecordSyncActivity(
        isSyncing: false, reason: nil, photoReasons: [:], unavailablePhotoReasons: [:],
        passInProgress: false, completedPasses: completedPasses, outgoingReceipts: outgoingReceipts,
        path: .unreported, readProgress: nil)
    }
    var reasons =
      work?.deferred.compactMap { operation -> RecordSyncFailureReason? in
        if let evidence = outgoingReasons[operation.op], evidence.epoch == work?.epoch,
          evidence.code == operation.code, evidence.repair == operation.repair
        {
          return evidence.reason
        }
        return ["retryAfter", "photoRetryAfter", "http429"].contains(operation.code)
          ? .service : .unknown
      } ?? []
    if let readReason { reasons.append(readReason) }
    var photos: [UUID: RecordSyncFailureReason] = [:]
    for id in work?.missingOriginals ?? [] { photos[id] = originalReasons[id] }
    for id in work?.missingPreviews ?? [] {
      if let preview = previewReasons[id] {
        photos[id] = RecordSyncFailureReason.combined([photos[id], preview].compactMap { $0 })
      }
    }
    let reason: RecordSyncFailureReason? =
      switch networkPath {
      case .offline: .offline
      case .requiresConnection: .unknown
      case .available, .unreported: RecordSyncFailureReason.combined(reasons)
      }
    let sendingOriginals = uploads.values.contains {
      $0.task != nil || ($0.failure == nil && (pendingWake || runner != nil))
    }
    return RecordSyncActivity(
      isSyncing: (running && sendingRecordsInPass) || sendingOriginals,
      reason: reason, photoReasons: photos,
      unavailablePhotoReasons: photos.filter { work?.notDisplayable.contains($0.key) == true },
      passInProgress: running, completedPasses: completedPasses, outgoingReceipts: outgoingReceipts,
      path: networkPath,
      readProgress: readProgress?.epoch == work?.epoch ? readProgress : nil)
  }

  /// Publishes only changed values, including resolution by a database write outside this worker.
  public func observeSyncActivity() -> AsyncStream<RecordSyncActivity> {
    let id = UUID()
    let (stream, continuation) = AsyncStream<RecordSyncActivity>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    activityObservers[id] = continuation
    continuation.onTermination = { [weak self] _ in Task { await self?.removeActivityObserver(id) }
    }
    if activitySignal == nil { startActivityObservation() }
    if let lastActivity { continuation.yield(lastActivity) }
    signalActivityChange()
    return stream
  }

  private func startActivityObservation() {
    let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    activitySignal = signal
    activityObservation = Task { [weak self, storage] in
      await withTaskGroup(of: Void.self) { group in
        group.addTask {
          guard let events = try? await storage.syncActivityChanges() else { return }
          for await _ in events { signal.yield(()) }
        }
        group.addTask {
          let events = await storage.recordPreviewChanges()
          for await _ in events { signal.yield(()) }
        }
        for await _ in changes {
          guard let self, !Task.isCancelled else { break }
          let value = await self.syncActivity()
          if !Task.isCancelled { await self.publishActivity(value) }
        }
        group.cancelAll()
      }
    }
  }

  private func publishActivity(_ value: RecordSyncActivity) {
    guard value != lastActivity else { return }
    lastActivity = value
    for observer in activityObservers.values { observer.yield(value) }
  }

  private func removeActivityObserver(_ id: UUID) {
    activityObservers[id] = nil
    guard activityObservers.isEmpty else { return }
    activityObservation?.cancel()
    activityObservation = nil
    activitySignal?.finish()
    activitySignal = nil
    lastActivity = nil
  }

  func signalActivityChange() { activitySignal?.yield(()) }

  func setActivityPath(_ path: RecordSyncNetworkPath) {
    guard networkPath != path else { return }
    networkPath = path
    if path == .available {
      if readReason == .offline { readReason = .unknown }
      for key in outgoingReasons.keys where outgoingReasons[key]?.reason == .offline {
        outgoingReasons[key]?.reason = .unknown
      }
      originalReasons = originalReasons.mapValues { $0 == .offline ? .unknown : $0 }
      previewReasons = previewReasons.mapValues { $0 == .offline ? .unknown : $0 }
    }
    signalActivityChange()
  }

  func noteReadProgress(
    epoch: String, high: Int, completedThrough: Int? = nil, missingCheckedThrough: Int? = nil
  ) {
    let previous = readProgress?.epoch == epoch ? readProgress : nil
    readProgress = RecordSyncReadProgress(
      epoch: epoch, highestKnownSequence: max(previous?.highestKnownSequence ?? 0, high),
      completedThrough: completedThrough ?? previous?.completedThrough,
      missingCheckedThrough: missingCheckedThrough ?? previous?.missingCheckedThrough)
    signalActivityChange()
  }

  func resetActivityEvidence() {
    readProgress = nil
    outgoingReasons.removeAll()
    originalReasons.removeAll()
    previewReasons.removeAll()
    readReason = nil
    signalActivityChange()
  }

  func recordActivityReadFailure(_ error: any Error) {
    guard !stopped, !Task.isCancelled else { return }
    if let reason = RecordSyncFailureReason.classify(error) {
      readReason = reason
      signalActivityChange()
    }
  }

  /// Releases only local waits and admits a single pass for this authenticated worker.
  public func retryNow() async -> RecordSyncRetryResult {
    guard !admittingManualRetry else { return .alreadySyncing }
    admittingManualRetry = true
    defer { admittingManualRetry = false }
    guard await sessions.syncSessionIsActive(ticket) else { return .signInRequired }
    guard !stopped else { return .unavailable }
    guard online else { return networkPath == .offline ? .offline : .unavailable }
    guard foreground else { return .unavailable }
    guard !hasActiveRetryWork else { return .alreadySyncing }

    let precedingRequest = lastRecordRequest
    let work: RecordSyncActivityWork
    do {
      work = try await readActivityWork(atMs: nowMs)
    } catch {
      return await sessions.syncSessionIsActive(ticket) ? .unavailable : .signInRequired
    }
    guard await sessions.syncSessionIsActive(ticket) else { return .signInRequired }
    guard !stopped, foreground else { return .unavailable }
    guard online else { return networkPath == .offline ? .offline : .unavailable }
    guard !hasActiveRetryWork, precedingRequest == lastRecordRequest else { return .alreadySyncing }
    if let deadline = serverRetryDeadline(persisted: work.serverRetryDeadline) {
      return .serverDelay(until: deadline)
    }
    switch activity(for: work).reason {
    case .offline: return .offline
    case .unknown: break
    default: return .unavailable
    }
    recordWake(.manual, preferredPhotos: [])
    return launchPendingPass() ? .scheduled : .alreadySyncing
  }

  private var hasActiveRetryWork: Bool {
    running || runner != nil || pendingWake || activeRecordRequests > 0
      || uploads.values.contains { $0.task != nil }
  }

  private func serverRetryDeadline(persisted: Int64?) -> Int64? {
    let now = nowMs
    var deadlines = [persisted].compactMap { $0 }
    if let until = readWaitUntil, let window = readWaitWindow {
      deadlines.append(min(until, now + window))
    }
    for wait in [originalRateWait, previewRateWait].compactMap({ $0 }) {
      if wait.serverDirected { deadlines.append(min(wait.until, now + wait.window)) }
    }
    return deadlines.filter { $0 > now }.max()
  }
}
