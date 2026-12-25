import Foundation
import HONOMEAPI
import HONOMEStore
import Synchronization

extension RecordSync {
  enum UploadInterruption: Error { case urgentWork, pathChanged, removed }

  /// Samples local URLSession progress without enqueueing an actor call for every callback.
  final class UploadProgress: Sendable {
    let latest = Mutex(ContinuousClock.now)

    /// Records a positive report of bytes handed to the network stack.
    func advance() { latest.withLock { $0 = .now } }
  }

  struct ActiveUpload {
    let save: String
    let progress: UploadProgress
    let task: Task<Void, any Error>
    let mayYield: Bool
    var interruption: UploadInterruption?
  }

  struct ProtectedUpload {
    let task: Task<Void, Never>
    let draft: Prepared
    var result: Prepared?
  }

  /// PUT cancellation is scoped to the upload and never becomes an outbox failure.
  func putOriginal(
    _ input: PhotosPrepareRequest, file: URL, lease: RecordSyncPhotoWork, mayYield: Bool
  ) async throws {
    try Task.checkCancellation()
    if sessionObserver != nil && !online { throw UploadInterruption.pathChanged }
    let progress = UploadProgress()
    let task = Task {
      try await self.authorized { [remote] token in
        try await remote.putRecordPhoto(
          input, file: file, accessToken: token, onProgress: progress.advance)
      }
    }
    activeUploads[lease.id] = .init(
      save: input.saveId, progress: progress, task: task, mayYield: mayYield)
    scheduleUploadYield()
    let outcome = await withTaskCancellationHandler {
      await task.result
    } onCancel: {
      task.cancel()
    }
    let interruption = activeUploads.removeValue(forKey: lease.id)?.interruption
    if activeUploads.isEmpty {
      uploadYieldTimer?.cancel()
      uploadYieldTimer = nil
    }
    try Task.checkCancellation()
    if let interruption { throw interruption }
    try outcome.get()
    protectedSaves.remove(input.saveId)
  }

  /// Cancels socket work tied to the previous network path.
  func interruptUploadsForPathChange() {
    for id in Array(activeUploads.keys) {
      interruptUpload(id, reason: .pathChanged)
    }
  }

  /// Stops exactly the removed photos, including one in the independent retry slot.
  func interruptRemovedUploads(_ workIDs: [UUID]) {
    for id in workIDs {
      interruptUpload(id, reason: .removed)
    }
  }

  /// Keeps the disposition even when Foundation reports cancellation as a URL error.
  private func interruptUpload(_ id: UUID, reason: UploadInterruption) {
    guard var active = activeUploads[id], active.interruption == nil else { return }
    active.interruption = reason
    activeUploads[id] = active
    active.task.cancel()
  }

  /// Schedules the first possible yield without extending it when more wakeups arrive.
  func scheduleUploadYield() {
    guard urgentUploadWork, !stopped, uploadYieldTimer == nil else { return }
    let next = activeUploads.values
      .filter { $0.mayYield && $0.interruption == nil && !protectedSaves.contains($0.save) }
      .map { $0.progress.latest.withLock { $0 } + uploadYieldInterval }
      .min()
    guard let next else { return }
    uploadYieldTimer = Task { [weak self] in
      do {
        try await ContinuousClock().sleep(until: next)
        await self?.yieldIdleUploads()
      } catch {}
    }
  }

  /// Lets a stalled first attempt yield once, then reserves a slot for its protected retry.
  private func yieldIdleUploads() {
    uploadYieldTimer = nil
    guard urgentUploadWork, !stopped else { return }
    let cutoff = ContinuousClock.now - uploadYieldInterval
    for (id, upload) in activeUploads {
      guard upload.mayYield, upload.interruption == nil, !protectedSaves.contains(upload.save),
        upload.progress.latest.withLock({ $0 }) <= cutoff
      else { continue }
      protectedSaves.insert(upload.save)
      priorityDeferredSaves.insert(upload.save)
      interruptUpload(id, reason: .urgentWork)
    }
    scheduleUploadYield()
  }

  /// Lets a protected retry keep one slot while the serial pass serves other work.
  func launchProtectedUpload(_ draft: Prepared) {
    let task = Task { [weak self] in
      guard let self else { return }
      let result = await self.prepare(draft)
      await self.finishProtectedUpload(result)
    }
    protectedUpload = .init(task: task, draft: draft)
  }

  /// Returns a finished upload to the serial commit path, or closes its lease on cancellation.
  private func finishProtectedUpload(_ result: Prepared) async {
    if stopped || Task.isCancelled || result.transferError is UploadInterruption {
      protectedUpload = nil
      await endUploadWork([result])
    } else {
      protectedUpload?.result = result
    }
    wake(.timer)
  }

  /// Cancels the separate slot on session stop, reset, or execution expiry.
  func cancelProtectedUpload() {
    guard let protectedUpload else { return }
    if let result = protectedUpload.result {
      self.protectedUpload = nil
      Task { await endUploadWork([result]) }
    } else {
      protectedUpload.task.cancel()
    }
  }
}
