import HONOMEStore
import Observation

/// Serializes changes to one revision-checked writing draft.
@MainActor @Observable
final class RecordWriteSession {
  private let storage: RecordStorage
  private let queue = RecordDraftWriteQueue<RecordWriteDraftPayload>()
  private(set) var payload: RecordWriteDraftPayload
  private(set) var revision: Int64
  private var writeFailure: (any Error)?

  #if INTERNAL && targetEnvironment(simulator)
    private var checkpointedName: String?
    var nameCheckpointed: Bool {
      checkpointedName?.utf8.elementsEqual(payload.items[0].name.utf8) == true
    }
  #endif

  init(storage: RecordStorage, payload: RecordWriteDraftPayload, revision: Int64) {
    self.storage = storage
    self.payload = payload
    self.revision = revision
  }

  func change(_ edit: (inout RecordWriteDraftPayload) -> Void) {
    var next = payload
    edit(&next)
    guard next != payload || !next.items[0].name.utf8.elementsEqual(payload.items[0].name.utf8)
    else { return }
    payload = next
    enqueue()
  }

  /// Makes the most recent input durable, retrying a failed draft write at its accepted revision.
  func checkpoint() async throws {
    if writeFailure != nil { enqueue() }
    await queue.flush()
    if let writeFailure { throw writeFailure }
  }

  func complete(atMs: Int64, usage: RecordEditUsageConsent?) async throws -> RecordWriteCompletion {
    try await checkpoint()
    return try await storage.completeWriteDraft(
      expectedRevision: revision, atMs: atMs, usage: usage)
  }

  /// Waits out accepted writes so no obsolete edit can recreate the discarded draft.
  func discard() async throws {
    await queue.flush()
    try await storage.discardWriteDraft(
      expectedRevision: revision, atMs: RecordClock.milliseconds())
  }

  private func enqueue() {
    queue.submit(payload) { [self] input in
      do {
        revision = try await storage.updateWriteDraft(
          input, expectedRevision: revision, updatedAt: RecordClock.milliseconds())
        writeFailure = nil
        #if INTERNAL && targetEnvironment(simulator)
          checkpointedName = input.items[0].name
        #endif
      } catch {
        writeFailure = error
      }
    }
  }
}
