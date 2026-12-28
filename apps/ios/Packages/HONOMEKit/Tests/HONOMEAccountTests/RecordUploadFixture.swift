#if os(macOS) && DEBUG
  import Foundation
  @testable import HONOMEAccount

  extension RecordSync {
    /// Drives detached uploads to their next serial pass for tests without a scene scheduler.
    func settleFixtureUploads(preferredPhotos: Set<UUID> = []) async throws {
      var initialFailure: (any Error)?
      while true {
        do {
          try await synchronize(preferredPhotos: preferredPhotos)
        } catch {
          try Task.checkCancellation()
          if initialFailure == nil { initialFailure = error }
        }
        let ids = Set(uploads.values.map(\.id))
        guard !ids.isEmpty else { break }
        let tasks = uploads.values.compactMap(\.task)
        if tasks.isEmpty {
          // Finished but uncommittable operations belong to a later retry window.
          do {
            try await synchronize(preferredPhotos: preferredPhotos)
          } catch {
            try Task.checkCancellation()
            if initialFailure == nil { initialFailure = error }
          }
          if ids == Set(uploads.values.map(\.id)) { break }
        } else {
          await withTaskCancellationHandler {
            for task in tasks { await task.value }
          } onCancel: {
            for task in tasks { task.cancel() }
          }
          try Task.checkCancellation()
        }
      }
      if let initialFailure { throw initialFailure }
      // The historical fixtures open every missing photo after the records have arrived.
      let visible = try await storage.syncDownloadCandidates().compactMap {
        UUID(uuidString: $0.id)
      }
      if !visible.isEmpty { try await download(preferredPhotos: [], inOrder: visible) }
    }
  }
#endif
