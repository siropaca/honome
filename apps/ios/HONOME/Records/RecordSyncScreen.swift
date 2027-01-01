import HONOMEAccount
import HONOMEDomain
import HONOMEShell
import HONOMEStore
import SwiftUI

/// Account-wide inputs for the status displays. The same storage survives session expiry.
@MainActor @Observable
final class RecordSyncScreen {
  private(set) var rows: RecordSyncDisplayRows?
  private(set) var activity: RecordSyncActivity?
  private(set) var now = RecordClock.milliseconds()
  private(set) var retrying = false
  private var serverDeadline: Int64?
  private var manualDisplay = RecordSyncManualDisplay()
  private var awaitsIncomingPhoto = false
  private var loadingSince: Int64?
  @ObservationIgnored private var storage: RecordStorage?
  @ObservationIgnored private var worker: RecordSync?
  @ObservationIgnored private var observation: Task<Void, Never>?
  @ObservationIgnored private var previewObservation: Task<Void, Never>?
  @ObservationIgnored private var activityObservation: Task<Void, Never>?
  @ObservationIgnored private var clock: Task<Void, Never>?

  var status: RecordSyncStatus? { rows?.status }
  var pending: [RecordSyncDisplayRows.Item] { rows?.pending ?? [] }

  /// Observes account-wide rows from the current record storage.
  func bind(_ storage: RecordStorage) {
    guard self.storage !== storage else { return }
    self.storage = storage
    loadingSince = RecordClock.milliseconds()
    observation?.cancel()
    awaitsIncomingPhoto = false
    observePreviews(of: storage)
    observation = Task { [weak self] in
      _ = try? await storage.refreshSyncTiming(atMs: RecordClock.milliseconds())
      await RecordObservationRetry.run { [weak self] in
        for try await next in try await storage.observeSyncDisplayRows() {
          guard let self, self.storage === storage, !Task.isCancelled else { return }
          if let previous = status,
            next.status.unsyncedItemCount < previous.unsyncedItemCount
              || next.status.removedPendingCount < previous.removedPendingCount
              || (next.status.timing.waitSince ?? 0) > (previous.timing.waitSince ?? Int64.max)
          {
            serverDeadline = nil
          }
          rows = next
          awaitsIncomingPhoto = next.awaitsIncomingOriginal
          if next.awaitsIncomingOriginal, let refreshed = try? await storage.awaitsIncomingPhoto(),
            !Task.isCancelled, self.storage === storage
          {
            awaitsIncomingPhoto = refreshed
          }
          guard !Task.isCancelled, self.storage === storage else { return }
          if !next.status.restoring {
            loadingSince = nil
          } else if loadingSince == nil {
            loadingSince = RecordClock.milliseconds()
          }
          tick()
          // Repair the wait clock for work restored without timing metadata.
          let hasPending = next.status.unsyncedItemCount > 0 || next.status.removedPendingCount > 0
          if hasPending != (next.status.timing.waitSince != nil) {
            _ = try? await storage.refreshSyncTiming(atMs: now)
          }
        }
      }
    }
    tick()
  }

  /// Refreshes the wait for incoming photos when their previews change.
  private func observePreviews(of storage: RecordStorage) {
    previewObservation?.cancel()
    previewObservation = Task { [weak self] in
      while !Task.isCancelled, self?.storage === storage {
        for await _ in await storage.recordPreviewChanges() {
          guard !Task.isCancelled, let self, self.storage === storage else { return }
          if let next = try? await storage.awaitsIncomingPhoto(),
            !Task.isCancelled, self.storage === storage, awaitsIncomingPhoto != next
          {
            awaitsIncomingPhoto = next
          }
        }
      }
    }
  }

  /// Releases the account’s observers and timers.
  func unbind() {
    observation?.cancel()
    previewObservation?.cancel()
    clock?.cancel()
    storage = nil
    rows = nil
    loadingSince = nil
    observeActivity(of: nil)
  }

  /// Swaps the transport observer when the account uses a different sync worker.
  func observeActivity(of worker: RecordSync?) {
    guard self.worker !== worker else { return }
    activityObservation?.cancel()
    self.worker = worker
    activity = nil
    serverDeadline = nil
    manualDisplay = .init()
    retrying = false
    guard let worker else { return }
    activityObservation = Task { [weak self] in
      for await next in await worker.observeSyncActivity() {
        guard let self, self.worker === worker, !Task.isCancelled else { return }
        accept(next)
      }
    }
  }

  /// Refreshes elapsed sync timing on return to the foreground.
  func resumeClock() async {
    guard let storage else { return }
    _ = try? await storage.refreshSyncTiming(atMs: RecordClock.milliseconds())
    guard self.storage === storage else { return }
    tick()
  }

  /// Asks the current worker to retry and reflects the resulting transport state.
  func retry() async {
    guard !retrying, !manualDisplay.isPending, let worker else { return }
    retrying = true
    let before = await worker.syncActivity()
    guard self.worker === worker else { return }
    let result = await worker.retryNow()
    guard self.worker === worker else { return }
    switch result {
    case .scheduled, .alreadySyncing:
      if before.reason == nil || before.reason == .unknown {
        manualDisplay.begin(
          pass: before.completedPasses, reason: before.reason, atMs: RecordClock.milliseconds())
      }
    case .serverDelay(let until):
      serverDeadline = until
    default: break
    }
    // Read the result's latest transport state even if the observation has not delivered it yet.
    let next = await worker.syncActivity()
    guard self.worker === worker else { return }
    retrying = false
    accept(next)
  }

  /// Accepts the latest transport state and advances the display clock.
  private func accept(_ next: RecordSyncActivity) {
    guard next.completedPasses >= (activity?.completedPasses ?? 0) else { return }
    if (activity?.reason != nil && next.reason == nil)
      || next.outgoingReceipts > (activity?.outgoingReceipts ?? 0)
    {
      serverDeadline = nil
    }
    activity = next
    tick()
  }

  struct MuteRequest {
    fileprivate let storage: RecordStorage
    fileprivate let photos: Set<UUID>
  }

  /// Captures the current device’s eligible photos for the confirmation.
  func waitingPhotosToMute() async -> MuteRequest? {
    guard let storage, let photos = try? await storage.firstUploadPhotos(),
      self.storage === storage
    else { return nil }
    let pending = photos.waitingElsewhere.subtracting(photos.quietElsewhere)
    return pending.isEmpty ? nil : .init(storage: storage, photos: pending)
  }

  /// Applies the confirmed preference only to the storage that supplied the request.
  func mute(_ request: MuteRequest) async {
    guard storage === request.storage else { return }
    try? await request.storage.quietFirstUploadPhotos(request.photos)
  }

  /// Finds pending items in the requested meal after the display delay.
  func visiblePendingItems(in meal: RecordMealView, online: Bool) -> Set<UUID> {
    guard rows != nil else { return meal.visibleUnsentItemIDs }
    let ids = Set(meal.items.map(\.id))
    let waiting = pending.filter { ids.contains($0.id) }
    guard
      showsUnsent(
        firstPendingAtMs: waiting.map(\.firstPendingAt).min(), nowMs: now, online: online)
    else { return [] }
    return Set(waiting.map(\.id))
  }

  /// Explains why incoming photos cannot be read on the current connection.
  func photoDelay(path: RecordSyncNetworkPath) -> DaysPhoto.State? {
    let reasons = activity?.unavailablePhotoReasons ?? [:]
    if path == .offline { return awaitsIncomingPhoto || !reasons.isEmpty ? .offline : nil }
    guard path != .requiresConnection else { return nil }
    if reasons.values.contains(.offline) { return .offline }
    if reasons.values.contains(.service) { return .down }
    return nil
  }

  /// Projects the account’s sync policy into the state used by its screens.
  func presentation(
    expired: Bool, path: RecordSyncNetworkPath, photoDelay: DaysPhoto.State? = nil
  ) -> RecordSyncPresentation? {
    guard status != nil || expired else { return nil }
    let start = expired ? status?.timing.expiredAt : status?.timing.waitSince
    let days = elapsedDays(since: start)
    let input = RecordSyncDisplayPolicy.Input(
      unsynced: status?.unsyncedItemCount ?? 0, removed: status?.removedPendingCount ?? 0,
      days: days, waitDays: elapsedDays(since: status?.timing.waitSince), expired: expired,
      restoring: status?.restoring ?? true,
      hasRecords: (status?.totalCount ?? 0) > 0,
      reason: activity?.reason, elapsedLoadingMs: loadingSince.map { now - $0 } ?? 0,
      running: activity?.isSyncing == true, manualRunning: retrying || manualDisplay.isPending,
      path: path, serverWaiting: (serverDeadline ?? 0) > now,
      unreadable: (status?.unreadableItemCount ?? 0) > 0,
      photoDelay: photoDelay == .offline ? .offline : (photoDelay == .down ? .service : nil),
      otherPhone: (status?.visibleOtherPhonePhotoCount ?? 0) > 0)
    let policy = RecordSyncDisplayPolicy(input)
    var result = RecordSyncPresentation(
      total: status?.totalCount ?? 0,
      progress: .init(
        kind: .init(policy.progress), cause: policy.cause.map { .init($0) }, days: days),
      expired: expired ? .init(days: days) : nil,
      removed: status?.removedPendingCount,
      elsewhere: status.flatMap {
        $0.otherPhonePhotoCount > 0
          ? .init(
            count: $0.otherPhonePhotoCount, muted: $0.visibleOtherPhonePhotoCount == 0,
            visibleCount: $0.visibleOtherPhonePhotoCount) : nil
      },
      incompatible: status?.unreadableItemCount,
      listDelay: policy.listDelay.map { .init($0) },
      canChangePhone: !expired
        && status?.canRecommendDeviceChange(read: activity?.readProgress) == true)
    result.unsyncedCount = status?.unsyncedItemCount ?? 0
    result.allowsRetry = policy.offersRetry
    result.liveNotice = policy.notice
    result.saysSyncLater = policy.saysSyncLater
    return result
  }

  /// Converts elapsed milliseconds to whole days without overflowing.
  private func elapsedDays(since start: Int64?) -> Int {
    guard let start else { return 0 }
    let (interval, overflow) = now.subtractingReportingOverflow(min(now, start))
    return Int((overflow ? Int64.max : interval) / 86_400_000)
  }

  /// Schedules the next update when a visible sync state can change.
  private func tick() {
    now = RecordClock.milliseconds()
    if let serverDeadline, serverDeadline <= now { self.serverDeadline = nil }
    if let activity {
      manualDisplay.update(
        completedPasses: activity.completedPasses, reason: activity.reason,
        running: activity.passInProgress, atMs: now)
    }
    clock?.cancel()
    let current = now
    let nextPending = pending.lazy.compactMap { item -> Int64? in
      let (boundary, overflow) = item.firstPendingAt.addingReportingOverflow(8_000)
      return !overflow && boundary > current ? boundary : nil
    }.min()
    let next = [
      status?.timing.nextChange(after: now),
      loadingSince.map { $0 + RecordSyncDisplayPolicy.initialListDelayMs },
      nextPending, serverDeadline, manualDisplay.deadline,
    ].compactMap { $0 }.filter { $0 > now }.min()
    guard let next else { return }
    clock = Task { [weak self, delay = next - now] in
      do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
      self?.tick()
    }
  }
}
