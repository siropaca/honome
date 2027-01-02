import Foundation
import Synchronization

struct PickedPhotoClock: Sendable {
  var now: @Sendable () -> ContinuousClock.Instant = { .now }
  var sleep: @Sendable (Duration) async throws -> Void = {
    try await ContinuousClock().sleep(for: $0)
  }
}

/// Receives one selection or card's photos without owning the caller's drafts.
public actor PickedPhotoLoader {
  private static let receiptLimit = 4
  private static let idleLimit = Duration.seconds(30)
  private static let progressInterval = Duration.seconds(1)

  private struct Attempt: Equatable, Sendable {
    let id: UUID
    let number: UInt64
  }

  private struct Job {
    let request: UUID
    let source: PickedPhotoSource
    let result: AsyncThrowingStream<PickedPhoto, any Error>.Continuation
    let lease: PickedPhotoFileLease
    var allowance = idleLimit
    var attempt: Attempt?
  }

  private struct Receipt {
    let attempt: Attempt
    let gate: ReceiptGate
    let progress: Progress
    var idleSince: ContinuousClock.Instant
    var fraction = 0.0
    var moved = false
    var indeterminate = true

    mutating func sample(at now: ContinuousClock.Instant) {
      let wasIndeterminate = indeterminate
      indeterminate = progress.isIndeterminate
      if indeterminate {
        if !wasIndeterminate, moved { idleSince = now }
        return
      }
      let value = progress.fractionCompleted
      guard value.isFinite, value != fraction else { return }
      fraction = value
      moved = true
      idleSince = now
    }

    func cancel() {
      gate.cancel()
      progress.cancel()
    }
  }

  private struct Work: Sendable {
    let attempt: Attempt
    let staging: PickedPhotoFiles.Staging
  }

  private let files: PickedPhotoFiles
  private let clock: PickedPhotoClock
  private let copy: PickedPhotoFiles.Copy
  private var jobs: [UUID: Job] = [:]
  private var deliveredLeases: [UUID: PickedPhotoFileLease] = [:]
  private var waiting: [UUID] = []
  private var deferred: [UUID] = []
  private var receipts: [UUID: Receipt] = [:]
  private var received: [Work] = []
  private var reducer: (work: Work, task: Task<Void, Never>)?
  private var timer: Task<Void, Never>?
  private var nextAttempt: UInt64 = 0
  private var inactiveAt: ContinuousClock.Instant?
  private var closed = false

  init(
    files: PickedPhotoFiles, clock: PickedPhotoClock = .init(),
    copy: @escaping PickedPhotoFiles.Copy = PickedPhotoFiles.copyBytes
  ) {
    self.files = files
    self.clock = clock
    self.copy = copy
  }

  public nonisolated func thumbnailURL(for id: UUID) -> URL { files.thumbnail(id) }

  /// Enqueue in selection order. Use a new ID to replace a copy already delivered to a draft.
  public func enqueue(id: UUID, from source: PickedPhotoSource) -> Task<PickedPhoto, any Error> {
    guard !closed else { return Task { throw CancellationError() } }
    let request = UUID()
    let (stream, result) = AsyncThrowingStream.makeStream(
      of: PickedPhoto.self, bufferingPolicy: .bufferingNewest(1))
    result.onTermination = { [weak self] termination in
      guard case .cancelled = termination else { return }
      Task { await self?.cancel(id, request: request) }
    }
    invalidate(id)
    jobs[id] = Job(request: request, source: source, result: result, lease: files.lease(id))
    waiting.append(id)
    pump()
    return Task {
      var iterator = stream.makeAsyncIterator()
      guard let photo = try await iterator.next() else { throw CancellationError() }
      return photo
    }
  }

  /// Stops work for a removed selection. Published files can still be held by a draft.
  public func remove(_ id: UUID) {
    invalidate(id)
    deliveredLeases[id] = nil
    pump()
  }

  /// Releases the loader's leases after the caller checkpoints or discards its selection.
  public func close() {
    closed = true
    for id in Array(jobs.keys) { invalidate(id) }
    deliveredLeases.removeAll()
    pump()
  }

  public func setForeground(_ foreground: Bool) {
    let now = clock.now()
    if !foreground {
      guard inactiveAt == nil else { return }
      for id in receiptOrder {
        receipts[id]?.sample(at: now)
        receipts[id]?.gate.setInactive(true)
      }
      inactiveAt = now
    } else {
      guard let inactiveAt else { return }
      let inactiveTime = inactiveAt.duration(to: now)
      self.inactiveAt = nil
      for id in receiptOrder {
        guard var receipt = receipts[id] else { continue }
        receipt.gate.setInactive(false)
        if receipt.progress.isCancelled, receipt.gate.stopWaiting() {
          requeue(receipt, yieldSlot: false)
        } else {
          receipt.idleSince += inactiveTime
          receipt.sample(at: now)
          receipts[id] = receipt
        }
      }
    }
    pump()
  }

  func checkProgress() {
    guard !closed, inactiveAt == nil else { return }
    let now = clock.now()
    var unmeasured: [Receipt] = []
    for id in receiptOrder {
      guard var receipt = receipts[id] else { continue }
      receipt.sample(at: now)
      receipts[id] = receipt
      let idleTime = receipt.idleSince.duration(to: now)
      if receipt.moved, !receipt.indeterminate {
        guard idleTime >= Self.idleLimit,
          receipt.gate.stopWaiting()
        else { continue }
        receipts[id] = nil
        receipt.cancel()
        jobs.removeValue(forKey: id)?.result.finish(throwing: PickedPhotoFailure.receptionStalled)
      } else if let job = jobs[id], idleTime >= job.allowance {
        unmeasured.append(receipt)
      }
    }
    pump()
    let demand = waiting.count + deferred.count
    var freed = 0
    for receipt in unmeasured {
      guard freed < demand else { break }
      guard receipt.gate.stopWaiting() else { continue }
      requeue(receipt, yieldSlot: true)
      freed += 1
    }
    pump()
  }

  private var receiptOrder: [UUID] {
    receipts.values.sorted { $0.attempt.number < $1.attempt.number }.map(\.attempt.id)
  }

  private func pump() {
    if !closed, inactiveAt == nil {
      while receipts.count < Self.receiptLimit {
        if !waiting.isEmpty {
          start(waiting.removeFirst())
        } else if !deferred.isEmpty {
          start(deferred.removeFirst())
        } else {
          break
        }
      }
    }
    startReduction()
    updateTimer()
  }

  private func start(_ id: UUID) {
    guard var job = jobs[id] else { return }
    nextAttempt += 1
    let attempt = Attempt(id: id, number: nextAttempt)
    job.attempt = attempt
    jobs[id] = job
    let work = Work(attempt: attempt, staging: files.stage())
    let gate = ReceiptGate()
    let now = clock.now()
    let progress = job.source.receive { [weak self, files, copy] result in
      guard let deliveredWhileInactive = gate.beginDelivery() else { return }
      let outcome = Self.stage(result, work: work, gate: gate, files: files, copy: copy)
      Task { [weak self] in
        guard let self else {
          work.staging.discard()
          return
        }
        await self.finishReceipt(
          work, outcome: outcome, deliveredWhileInactive: deliveredWhileInactive)
      }
    }
    var receipt = Receipt(attempt: attempt, gate: gate, progress: progress, idleSince: now)
    receipt.sample(at: clock.now())
    receipts[id] = receipt
  }

  private nonisolated static func stage(
    _ result: Result<URL, any Error>, work: Work, gate: ReceiptGate, files: PickedPhotoFiles,
    copy: PickedPhotoFiles.Copy
  ) -> Result<Void, PickedPhotoFailure> {
    switch result {
    case .failure(let error):
      return .failure(.from(error, otherwise: .receptionFailed))
    case .success(let source):
      do {
        try gate.checkCurrent()
        try files.receive(source, in: work.staging, checkCurrent: gate.checkCurrent, copy: copy)
        return .success(())
      } catch {
        work.staging.discard()
        return .failure(.from(error, otherwise: .storageFailed))
      }
    }
  }

  private func finishReceipt(
    _ work: Work, outcome: Result<Void, PickedPhotoFailure>, deliveredWhileInactive: Bool
  ) {
    let id = work.attempt.id
    guard receipts[id]?.attempt == work.attempt else {
      work.staging.discard()
      return
    }
    receipts[id] = nil
    switch outcome {
    case .success:
      received.append(work)
    case .failure(.receptionFailed) where inactiveAt != nil || deliveredWhileInactive:
      jobs[id]?.attempt = nil
      deferred.append(id)
    case .failure(let failure):
      jobs.removeValue(forKey: id)?.result.finish(throwing: failure)
    }
    pump()
  }

  private func startReduction() {
    guard reducer == nil, !received.isEmpty else { return }
    let work = received.removeFirst()
    let task = Task(priority: .utility) {
      let result: Result<PickedPhoto, any Error>
      do {
        result = .success(try await work.staging.prepare(id: work.attempt.id))
      } catch {
        result = .failure(error)
      }
      finishReduction(work, result: result)
    }
    reducer = (work, task)
  }

  private func finishReduction(_ work: Work, result: Result<PickedPhoto, any Error>) {
    defer {
      work.staging.discard()
      reducer = nil
      pump()
    }
    let id = work.attempt.id
    guard jobs[id]?.attempt == work.attempt, let job = jobs.removeValue(forKey: id) else { return }
    do {
      let photo = try result.get()
      try files.publish(work.staging, for: id)
      // A result can be delivered before the caller checkpoints it.
      deliveredLeases[id] = job.lease
      if case .terminated = job.result.yield(photo) {
        files.discardUnclaimed(id)
        deliveredLeases[id] = nil
      }
      job.result.finish()
    } catch let failure as PickedPhotoFailure {
      job.result.finish(throwing: failure)
    } catch {
      job.result.finish(throwing: PickedPhotoFailure.from(error, otherwise: .storageFailed))
    }
  }

  private func requeue(_ receipt: Receipt, yieldSlot: Bool) {
    let id = receipt.attempt.id
    receipts[id] = nil
    receipt.cancel()
    jobs[id]?.attempt = nil
    if yieldSlot {
      if let allowance = jobs[id]?.allowance { jobs[id]?.allowance = allowance * 2 }
    }
    deferred.append(id)
  }

  private func cancel(_ id: UUID, request: UUID) {
    guard jobs[id]?.request == request else { return }
    remove(id)
  }

  private func invalidate(_ id: UUID) {
    guard let job = jobs.removeValue(forKey: id) else { return }
    waiting.removeAll { $0 == id }
    deferred.removeAll { $0 == id }
    receipts.removeValue(forKey: id)?.cancel()
    if let index = received.firstIndex(where: { $0.attempt.id == id }) {
      received.remove(at: index).staging.discard()
    }
    if reducer?.work.attempt == job.attempt { reducer?.task.cancel() }
    job.result.finish(throwing: CancellationError())
  }

  private func updateTimer() {
    guard inactiveAt == nil, !receipts.isEmpty else {
      timer?.cancel()
      timer = nil
      return
    }
    guard timer == nil else { return }
    timer = Task { [weak self, clock] in
      do {
        try await clock.sleep(Self.progressInterval)
        try Task.checkCancellation()
      } catch {
        return
      }
      await self?.timerFired()
    }
  }

  private func timerFired() {
    guard !Task.isCancelled else { return }
    timer = nil
    checkProgress()
  }
}

private final class ReceiptGate: Sendable {
  private enum Phase { case waiting, delivering, cancelled }
  private struct State {
    var phase = Phase.waiting
    var inactive = false
  }
  private let state = Mutex(State())

  func setInactive(_ inactive: Bool) {
    state.withLock { $0.inactive = inactive }
  }

  func beginDelivery() -> Bool? {
    state.withLock {
      guard $0.phase == .waiting else { return nil }
      $0.phase = .delivering
      return $0.inactive
    }
  }

  func stopWaiting() -> Bool {
    state.withLock {
      guard $0.phase == .waiting else { return false }
      $0.phase = .cancelled
      return true
    }
  }

  func cancel() {
    state.withLock { $0.phase = .cancelled }
  }

  func checkCurrent() throws {
    guard state.withLock({ $0.phase == .delivering }) else { throw CancellationError() }
  }
}

extension RecordStorage {
  public func pickedPhotoLoader() throws -> PickedPhotoLoader {
    try access { .init(files: .init(root: $0.root, owner: $0.ownerID)) }
  }
}
