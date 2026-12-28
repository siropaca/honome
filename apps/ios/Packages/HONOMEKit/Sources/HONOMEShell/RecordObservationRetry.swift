/// Keeps a failed observation attached to its owner until the owner cancels it.
@MainActor public enum RecordObservationRetry {
  public static func run(
    delay: Duration = .seconds(1), _ observe: () async throws -> Void
  ) async {
    while !Task.isCancelled {
      do {
        try await observe()
        return
      } catch is CancellationError {
        return
      } catch {
        do { try await Task.sleep(for: delay) } catch { return }
      }
    }
  }
}
