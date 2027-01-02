import Foundation
import HONOMEAPI
import HONOMEStore

/// Ordered demand from a single window. Near items cover at most half a screen.
public struct RecordPhotoPriority: Equatable, Sendable {
  public let expandedOriginals: [UUID]
  public let visiblePreviews: [UUID]
  public let openMealOriginals: [UUID]
  public let nearbyPreviews: [UUID]
  public let allowsNetwork: Bool

  public init(
    expandedOriginals: [UUID] = [], visiblePreviews: [UUID] = [], openMealOriginals: [UUID] = [],
    nearbyPreviews: [UUID] = [], allowsNetwork: Bool = true
  ) {
    self.expandedOriginals = expandedOriginals
    self.visiblePreviews = visiblePreviews
    self.openMealOriginals = openMealOriginals
    self.nearbyPreviews = nearbyPreviews
    self.allowsNetwork = allowsNetwork
  }
}

extension RecordSync {
  /// Replaces the demand for one window. Pass nil when it closes.
  public func setPhotoPriority(_ priority: RecordPhotoPriority?, for windowID: UUID) {
    guard !stopped, photoPriorities[windowID] != priority else { return }
    if photoPriorities[windowID] == nil && priority != nil { photoWindowOrder.append(windowID) }
    if priority == nil { photoWindowOrder.removeAll { $0 == windowID } }
    photoPriorities[windowID] = priority
    wake(.sheetOpened)
  }

  func downloadByWindow(preferredPhotos: Set<UUID>) async throws {
    if !previewUnsupported, await sessions.recordPreviewsUnsupported { previewUnsupported = true }
    let windows = photoWindowOrder.compactMap { photoPriorities[$0] }.filter(\.allowsNetwork)
    let expanded = uniquePhotos(
      windows.flatMap(\.expandedOriginals)
        + preferredPhotos.sorted { $0.uuidString < $1.uuidString })
    try await download(preferredPhotos: preferredPhotos, inOrder: expanded)
    guard !pendingWake, sessionObserver == nil || foreground else { return }
    let visible = uniquePhotos(windows.flatMap(\.visiblePreviews))
    try await downloadPreviews(ordered: visible, prefetch: false)
    guard !pendingWake else { return }
    // Older record screens explicitly request originals and do not display 512 files.
    let legacyVisible = photoPriorities.isEmpty ? (visiblePhotos ?? []) : []
    try await download(
      preferredPhotos: [],
      inOrder: uniquePhotos(
        windows.flatMap(\.openMealOriginals)
          + legacyVisible.sorted { $0.uuidString < $1.uuidString }))
    guard !pendingWake, !windows.isEmpty, !previewUnsupported else { return }
    switch networkInterface {
    case .wifi:
      try await downloadPreviews(ordered: nil, prefetch: true)
    case .cellular:
      try await downloadPreviews(
        ordered: uniquePhotos(windows.flatMap(\.nearbyPreviews)), prefetch: true)
    case .wiredEthernet, .other, nil: break
    }
  }

  private func uniquePhotos(_ photos: [UUID]) -> [UUID] {
    var seen: Set<UUID> = []
    return photos.filter { seen.insert($0).inserted }
  }

  private func downloadPreviews(ordered: [UUID]?, prefetch: Bool) async throws {
    if previewUnsupported {
      if !prefetch, let ordered { try await downloadVisibleWithoutPreviewSupport(ordered) }
      return
    }
    let at = nowMs
    if let wait = previewRateWait, wait.until > at {
      if wait.until > at + wait.window { previewRateWait?.until = at + wait.window }
      return
    }
    guard let epoch = try await storage.syncPosition().epoch else { return }
    let waits = previewWaits.filter { $0.value.until > at }.keys
    let ids = try await storage.missingRecordPreviews(ordered: ordered, excluding: Set(waits))
    var start = 0
    while start < ids.count {
      try Task.checkCancellation()
      guard !pendingWake, sessionObserver == nil || (online && foreground),
        (previewRateWait?.until ?? 0) <= nowMs
      else { return }
      if prefetch {
        if let lastPreviewPrefetch {
          try await ContinuousClock().sleep(until: lastPreviewPrefetch + .milliseconds(350))
        }
        guard !pendingWake,
          ordered == nil
            ? networkInterface == .wifi
            : networkInterface == .cellular
        else { return }
        lastPreviewPrefetch = .now
      }
      let reserve = prefetch ? Int64(512 << 20) : RecordStorage.diskWriteReserve
      let previewBytes = RecordStorage.previewByteLimit
      guard let capacity = try await downloadCapacity(), capacity >= reserve + previewBytes,
        !pendingWake, !previewUnsupported
      else { return }
      let slots = capacity >= reserve + 2 * previewBytes ? 2 : 1
      let batch = ids[start..<min(start + slots, ids.count)]
      start += batch.count
      previewTransferBytes += Int64(batch.count) * previewBytes
      try await withThrowingTaskGroup(of: Void.self) { group in
        for id in batch {
          group.addTask { try await self.downloadPreview(id, epoch: epoch, reserve: reserve) }
        }
        try await group.waitForAll()
      }
      if previewUnsupported {
        if !prefetch, let ordered { try await downloadVisibleWithoutPreviewSupport(ordered) }
        return
      }
    }
    if ids.count == 16, (previewRateWait?.until ?? 0) <= nowMs {
      previewContinuationNeeded = true
    }
  }

  private func downloadVisibleWithoutPreviewSupport(_ ids: [UUID]) async throws {
    guard !ids.isEmpty else { return }
    let missing = try await storage.missingRecordPreviews(
      ordered: ids, excluding: [], limit: ids.count)
    try await download(preferredPhotos: [], inOrder: missing)
  }

  private func downloadPreview(_ id: UUID, epoch: String, reserve: Int64) async throws {
    defer { previewTransferBytes -= RecordStorage.previewByteLimit }
    let key = id.uuidString.lowercased()
    do {
      if try await storage.recordPreviewURL(photoID: id) != nil {
        previewReasons[id] = nil
        signalActivityChange()
        return
      }
      guard !pendingWake, !previewUnsupported,
        (previewRateWait?.until ?? 0) <= nowMs,
        let work = try await storage.previewWork(id, forNetwork: true), work.epoch == epoch
      else { return }
      let input = PhotosReadRequest(
        owner: ticket.accountId, epoch: epoch, photoId: key, size: RecordImageFile.previewLongEdge)
      do {
        let reply = try await authorized { [remote] token in
          try await remote.readRecordPhoto(input, accessToken: token)
        }
        try await storage.finishSyncPreview(work, response: reply)
      } catch let error as HTTPFailure where error.status == 400 {
        previewUnsupported = true
        previewReasons.removeAll()
        signalActivityChange()
        await sessions.markRecordPreviewsUnsupported()
        return
      } catch let error as HTTPFailure
        where error.status == 422 && error.problem?.code == .previewUnavailable
      {
        guard !pendingWake, sessionObserver == nil || (online && foreground) else { return }
        if let wait = originalRateWait, wait.until > nowMs {
          previewWaits[key] = wait
          previewReasons[id] = .service
          signalActivityChange()
          return
        }
        let bytes = Int64(work.photo.original.byteCount)
        guard let capacity = try await downloadCapacity(),
          capacity >= reserve + previewTransferBytes + bytes,
          !pendingWake, sessionObserver == nil || (online && foreground)
        else { throw RecordStoreError.insufficientSpace }
        previewTransferBytes += bytes
        defer { previewTransferBytes -= bytes }
        try await download(work.photo, epoch: epoch)
        // A fallback that could not finish should not re-request the thumbnail in a tight loop.
        guard try await storage.recordPreviewURL(photoID: id) != nil else {
          throw RecordStoreError.invalidOriginal
        }
      }
      previewWaits[key] = nil
      previewReasons[id] = nil
      signalActivityChange()
    } catch RecordSyncError.sessionChanged {
      return
    } catch {
      try propagateSyncStop(error)
      var failures = previewWaits[key]?.failures ?? .init()
      let attempt = failures.advance(error)
      let delay = RecordSyncRetry.schedule(
        attempt: attempt, error: error, now: clock.now(),
        jitter: Double.random(in: -0.2...0.2))
      let wait = PhotoWait(
        failures: failures, window: syncInterval(delay.seconds),
        until: syncDeadline(after: delay.seconds), serverDirected: delay.serverDirected)
      previewWaits[key] = wait
      if (error as? RecordStoreError) == .invalidOriginal, let reason = originalReasons[id] {
        previewReasons[id] = reason
      } else {
        previewReasons[id] = RecordSyncFailureReason.classify(error)
      }
      signalActivityChange()
      if delay.serverDirected, wait.until > (previewRateWait?.until ?? 0) { previewRateWait = wait }
    }
  }
}
