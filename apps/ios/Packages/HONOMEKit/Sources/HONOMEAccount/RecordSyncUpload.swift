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
  }

  var allowsUploadStarts: Bool {
    !stopped && !uploadExecutionExpired && (sessionObserver == nil || (online && foreground))
  }

  /// Starts a bounded worker. The outbox remains the source of truth until commit.
  func launchUpload(_ input: PhotosPrepareRequest, request: RecordsCommitRequest) {
    let id = UUID()
    let task = Task { [weak self] in
      guard let self else { return }
      await self.runUpload(input, id: id)
    }
    uploads[input.saveId] = .init(id: id, request: request, photoID: input.photoId, task: task)
  }

  /// Owns the transfer lease and the OS assertion independently of the serial exchange.
  private func runUpload(_ input: PhotosPrepareRequest, id: UUID) async {
    let key = input.saveId
    let execution = await RecordSyncExecution { [weak self] in
      Task { await self?.expireUpload(save: key, id: id) }
    }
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
        guard let file else { throw RecordStoreError.invalidOriginal }
        try await storage.checkSyncPhotoWork(registered)
        try Task.checkCancellation()
        uploads[key]?.putting = true
        try await authorized { [remote] token in
          try await remote.putRecordPhoto(input, file: file, accessToken: token)
        }
      case .unknown:
        throw RecordSyncError.invalidReply
      }
    } catch {
      failure = error
    }
    uploads[key]?.putting = false
    if let lease { try? await storage.endSyncPhotoWork(lease) }
    await execution.end()
    if stopped || Task.isCancelled {
      uploads[key] = nil
    } else {
      uploads[key]?.task = nil
      uploads[key]?.failure = failure
    }
    if sessionObserver != nil { wake(.timer) }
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
    guard let job = uploads[save], job.id == id, job.task != nil else { return }
    if !foreground { uploadExecutionExpired = true }
    job.task?.cancel()
  }

  /// A cancelled worker closes its own lease before releasing its slot.
  private func discardUpload(_ key: String) {
    if let task = uploads[key]?.task { task.cancel() } else { uploads[key] = nil }
  }
}
