import Foundation
import HONOMEAPI
import HONOMEStore

/// The network interface reported by the scene's connectivity monitor.
public enum RecordSyncNetworkInterface: Equatable, Sendable {
  case wifi, cellular, wiredEthernet, other
}

extension RecordSync {
  struct UploadJob: Sendable {
    let id: UUID
    let request: RecordsCommitRequest
    let photoID: String
    var task: Task<Void, Never>?
    var leaseID: UUID?
    var putting = false
    var failure: (any Error)?
    var execution: RecordSyncExecution?
  }

  private struct PutTimeout: Error {}

  // Two workers and one additional result or replay head. The window bounds
  // memory only; completed jobs do not occupy a network slot.
  static let uploadWindow = 3

  /// Only jobs still running prepare or PUT occupy a network slot.
  var hasUploadSlot: Bool {
    !stopped && !uploadExecutionExpired
      && (sessionObserver == nil || (online && (foreground || passHasExecution)))
      && uploads.values.lazy.filter { $0.task != nil }.count < uploadLimit
  }

  /// Starts an independently asserted worker while the current pass still owns execution.
  func launchUpload(_ input: PhotosPrepareRequest, request: RecordsCommitRequest) async {
    guard hasUploadSlot, !Task.isCancelled else { return }
    let key = input.saveId
    let id = UUID()
    let execution = await RecordSyncExecution { [weak self] in
      Task { await self?.expireUpload(save: key, id: id) }
    }
    let granted = await execution.isActive
    guard hasUploadSlot, !Task.isCancelled, sessionObserver == nil || foreground || granted
    else {
      await execution.end()
      return
    }
    if uploads.count >= Self.uploadWindow {
      // An earlier replay became due while later results were parked. Reclaim a
      // result; its unchanged outbox and any uploaded bytes remain available.
      guard
        let cached = uploads.first(where: { $0.value.task == nil && $0.value.failure == nil })
          ?? uploads.first(where: { $0.value.task == nil })
      else {
        await execution.end()
        return
      }
      discardUpload(cached.key)
    }
    let task = Task { [self] in
      await runUpload(input, execution: granted ? execution : nil)
    }
    uploads[key] = .init(id: id, request: request, photoID: input.photoId, task: task)
    sendingRecordsInPass = true
    signalActivityChange()
  }

  /// Owns the transfer lease and hands its assertion to the serial exchange on completion.
  private func runUpload(_ input: PhotosPrepareRequest, execution: RecordSyncExecution?) async {
    let key = input.saveId
    var lease: RecordSyncPhotoWork?
    var failure: (any Error)?
    do {
      try Task.checkCancellation()
      guard let (registered, file) = try await storage.beginSyncUpload(input, atMs: nowMs)
      else { throw RecordStoreError.invalidOriginal }
      lease = registered
      uploads[key]?.leaseID = registered.id
      let reply = try await authorized { [remote] token in
        try await remote.prepareRecordPhoto(input, accessToken: token, purpose: .record)
      }
      guard reply.owner == input.owner, reply.epoch == input.epoch, reply.high >= 0 else {
        throw RecordSyncError.invalidReply
      }
      switch reply.state {
      case .ready: break
      case .upload:
        guard let file else {
          try await storage.noteUnrecoverableSyncUpload(registered)
          throw RecordStoreError.invalidOriginal
        }
        try await storage.checkSyncPhotoWork(registered)
        try Task.checkCancellation()
        uploads[key]?.putting = true
        try await authorized { [remote] token in
          do {
            try await remote.putRecordPhoto(input, file: file, accessToken: token)
          } catch let error as URLError where error.code == .timedOut {
            throw PutTimeout()
          }
        }
      case .unknown:
        throw RecordSyncError.invalidReply
      }
    } catch is PutTimeout {
      if !Task.isCancelled { uploadLimit = 1 }
      failure = URLError(.timedOut)
    } catch {
      failure = error
    }
    uploads[key]?.putting = false
    if let lease { try? await storage.endSyncPhotoWork(lease) }
    if stopped || Task.isCancelled {
      await execution?.end()
      uploads[key] = nil
    } else {
      uploads[key]?.leaseID = nil
      uploads[key]?.task = nil
      uploads[key]?.failure = failure
      uploads[key]?.execution = execution
    }
    if sessionObserver != nil { wake(.timer) }
    signalActivityChange()
  }

  /// A finished worker may wake the main pass while its OS assertion still covers the handoff.
  var hasUploadHandoff: Bool {
    !uploadExecutionExpired && uploads.values.contains { $0.execution != nil }
  }

  /// Gives back the finished workers' assertions after the main pass has acquired its own.
  func endUploadHandoffs() async {
    let handoffs = uploads.compactMap { key, job in job.execution.map { (key, $0) } }
    for (key, _) in handoffs { uploads[key]?.execution = nil }
    for (_, execution) in handoffs { await execution.end() }
  }

  /// Drops finished work or cancels workers whose outbox rows have become obsolete.
  func discardObsoleteUploads() async throws {
    for (key, job) in uploads {
      do {
        try await storage.checkSyncCommit(job.request)
      } catch RecordSyncError.sessionChanged {
        discardUpload(key)
      }
    }
  }

  /// Shuts down work while keeping running slots occupied until their leases close.
  func discardUploads() {
    for key in Array(uploads.keys) { discardUpload(key) }
  }

  /// Finishes work affected by a local tombstone without interrupting unrelated originals.
  func discardRemovedUploads(_ workIDs: [UUID]) -> Bool {
    var other = Set(workIDs)
    for (key, job) in uploads {
      if let leaseID = job.leaseID, other.remove(leaseID) != nil { discardUpload(key) }
    }
    return !other.isEmpty
  }

  /// Cancels active workers on reachability loss, keeping receipts already handed back.
  func interruptRunningUploads() {
    for job in uploads.values { job.task?.cancel() }
  }

  /// Restarts PUTs that were already using the old interface.
  func interruptPuts() {
    for job in uploads.values where job.putting { job.task?.cancel() }
  }

  /// Defers further upload starts until a foreground event supplies execution time again.
  func expireUpload(save: String, id: UUID) {
    guard let job = uploads[save], job.id == id, job.task != nil || job.execution != nil else {
      return
    }
    if !foreground { uploadExecutionExpired = true }
    job.task?.cancel()
    uploads[save]?.execution = nil
    if let execution = job.execution { Task { await execution.end() } }
  }

  /// A cancelled worker closes its own lease before releasing its slot.
  private func discardUpload(_ key: String) {
    if let task = uploads[key]?.task {
      task.cancel()
    } else if let job = uploads.removeValue(forKey: key), let execution = job.execution {
      Task { await execution.end() }
    }
  }
}
