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
  private var loadingSince: Int64?
  @ObservationIgnored private var storage: RecordStorage?
  @ObservationIgnored private var worker: RecordSync?
  @ObservationIgnored private var observation: Task<Void, Never>?
  @ObservationIgnored private var activityObservation: Task<Void, Never>?
  @ObservationIgnored private var clock: Task<Void, Never>?

  var status: RecordSyncStatus? { rows?.status }
  var pending: [RecordSyncDisplayRows.Item] { rows?.pending ?? [] }

  func bind(_ storage: RecordStorage) {
    guard self.storage !== storage else { return }
    self.storage = storage
    loadingSince = RecordClock.milliseconds()
    observation?.cancel()
    observation = Task { [weak self] in
      _ = try? await storage.refreshSyncTiming(atMs: RecordClock.milliseconds())
      await RecordObservationRetry.run { [weak self] in
        for try await next in try await storage.observeSyncDisplayRows() {
          guard let self, self.storage === storage, !Task.isCancelled else { return }
          rows = next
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

  func unbind() {
    observation?.cancel()
    clock?.cancel()
    storage = nil
    rows = nil
    loadingSince = nil
    observeActivity(of: nil)
  }

  func observeActivity(of worker: RecordSync?) {
    activityObservation?.cancel()
    self.worker = worker
    activity = nil
    serverDeadline = nil
    retrying = false
    guard let worker else { return }
    activityObservation = Task { [weak self] in
      for await next in await worker.observeSyncActivity() {
        guard let self, self.worker === worker, !Task.isCancelled else { return }
        activity = next
      }
    }
  }

  func resumeClock() async {
    guard let storage else { return }
    _ = try? await storage.refreshSyncTiming(atMs: RecordClock.milliseconds())
    guard self.storage === storage else { return }
    tick()
  }

  func retry() async {
    guard !retrying, let worker else { return }
    retrying = true
    let result = await worker.retryNow()
    guard self.worker === worker else { return }
    if case .serverDelay(let until) = result {
      serverDeadline = until
    }
    // Read the result's latest transport state even if the observation has not delivered it yet.
    let next = await worker.syncActivity()
    guard self.worker === worker else { return }
    activity = next
    retrying = false
    tick()
  }

  struct MuteRequest {
    fileprivate let storage: RecordStorage
    fileprivate let photos: Set<UUID>
  }

  func waitingPhotosToMute() async -> MuteRequest? {
    guard let storage, let photos = try? await storage.firstUploadPhotos(),
      self.storage === storage
    else { return nil }
    let pending = photos.waitingElsewhere.subtracting(photos.quietElsewhere)
    return pending.isEmpty ? nil : .init(storage: storage, photos: pending)
  }

  func mute(_ request: MuteRequest) async {
    guard storage === request.storage else { return }
    try? await request.storage.quietFirstUploadPhotos(request.photos)
  }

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

  func photoDelay(path: RecordSyncNetworkPath) -> DaysPhoto.State? {
    if path == .offline {
      return rows?.awaitsIncomingOriginal == true || activity?.photoReasons.isEmpty == false
        ? .offline : nil
    }
    guard path != .requiresConnection, let activity else { return nil }
    if activity.photoReasons.values.contains(.offline) { return .offline }
    if activity.photoReasons.values.contains(.service) { return .down }
    return nil
  }

  func presentation(
    expired: Bool, path: RecordSyncNetworkPath, photoDelay: DaysPhoto.State? = nil
  ) -> RecordSyncPresentation? {
    guard status != nil || expired else { return nil }
    let start = expired ? status?.timing.expiredAt : status?.timing.waitSince
    let days =
      start.map {
        let (interval, overflow) = now.subtractingReportingOverflow(min(now, $0))
        return Int((overflow ? Int64.max : interval) / 86_400_000)
      } ?? 0
    let input = RecordSyncDisplayPolicy.Input(
      unsynced: status?.unsyncedItemCount ?? 0, removed: status?.removedPendingCount ?? 0,
      days: days, expired: expired, restoring: status?.restoring ?? true,
      hasRecords: (status?.totalCount ?? 0) > 0,
      reason: activity?.reason, elapsedLoadingMs: loadingSince.map { now - $0 } ?? 0,
      running: activity?.isSyncing == true, path: path, serverWaiting: (serverDeadline ?? 0) > now,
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
    result.allowsRetry = policy.offersRetry && !retrying
    result.liveNotice = policy.notice
    result.saysSyncLater = policy.saysSyncLater
    return result
  }

  private func tick() {
    now = RecordClock.milliseconds()
    clock?.cancel()
    let current = now
    let nextPending = pending.lazy.compactMap { item -> Int64? in
      let (boundary, overflow) = item.firstPendingAt.addingReportingOverflow(8_000)
      return !overflow && boundary > current ? boundary : nil
    }.min()
    let next = [
      status?.timing.nextChange(after: now),
      loadingSince.map { $0 + RecordSyncDisplayPolicy.initialListDelayMs },
      nextPending, serverDeadline,
    ].compactMap { $0 }.filter { $0 > now }.min()
    guard let next else { return }
    clock = Task { [weak self, delay = next - now] in
      do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
      self?.tick()
    }
  }
}
