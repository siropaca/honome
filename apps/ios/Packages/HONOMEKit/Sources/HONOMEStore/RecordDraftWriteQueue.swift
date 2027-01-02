/// Retains only the latest input while the editor's current database write is in flight.
@MainActor
public final class RecordDraftWriteQueue<Snapshot> {
  private var pending: (snapshot: Snapshot, write: @MainActor (Snapshot) async -> Void)?
  private var task: Task<Void, Never>?

  public init() {}

  public func submit(_ snapshot: Snapshot, write: @escaping @MainActor (Snapshot) async -> Void) {
    pending = (snapshot, write)
    guard task == nil else { return }
    task = Task {
      while let next = pending {
        pending = nil
        await next.write(next.snapshot)
      }
      task = nil
    }
  }

  public func flush() async {
    await task?.value
  }
}
