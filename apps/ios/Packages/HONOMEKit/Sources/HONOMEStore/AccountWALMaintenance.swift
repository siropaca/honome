import Darwin
import Foundation
import GRDB
import SQLite3
import Synchronization
import os

#if canImport(UIKit)
  import UIKit
#endif

/// Schedules supplementary WAL durability work away from the SQLite writer and the UI.
final class AccountWALMaintenance: Sendable {
  private static let log = Logger(subsystem: "HONOME", category: "RecordStorage")
  private let file: URL
  private let worker: DispatchQueue
  private let flush: @Sendable (URL) -> Void
  private let pending = Mutex(false)
  private let observation = Mutex<AnyDatabaseCancellable?>(nil)
  #if canImport(UIKit)
    /// The token is opaque and only handed back to the notification center, which is thread safe.
    private struct ObserverToken: @unchecked Sendable {
      let value: any NSObjectProtocol
    }
    private let backgroundObserver = Mutex<ObserverToken?>(nil)
  #endif

  init(
    file: URL,
    worker: DispatchQueue = DispatchQueue(
      label: "HONOME.AccountWAL",  // check-literals: allow dispatch queue label
      qos: .utility),
    flush: @escaping @Sendable (URL) -> Void = AccountWALMaintenance.fullSync
  ) {
    self.file = file
    self.worker = worker
    self.flush = flush
  }

  deinit {
    stop()
  }

  func stop() {
    observation.withLock { $0 = nil }
    #if canImport(UIKit)
      backgroundObserver.withLock { observer in
        if let observer { NotificationCenter.default.removeObserver(observer.value) }
        observer = nil
      }
    #endif
  }

  func observe(_ writer: any DatabaseWriter) {
    let changes = DatabaseRegionObservation(
      tracking: Table("items"), Table("meals"), Table("memberships"), Table("place_decisions"),
      Table("item_edits"), Table("edit_drafts"), Table("removed_items"),
      Table("meal_memos"), Table("meal_memo_drafts"), Table("write_drafts"),
      Table("meal_questions"),
      Table("arrangements"), Table("arranged_items"))
    let token = changes.start(in: writer) { _ in
      Self.log.error("Could not observe record commits for WAL flushing")
    } onChange: { [weak self] _ in
      self?.scheduleFlush()
    }
    observation.withLock { $0 = token }
    #if canImport(UIKit)
      let observer = ObserverToken(
        value: NotificationCenter.default.addObserver(
          forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { [weak self] _ in
          self?.scheduleCheckpoint()
        })
      backgroundObserver.withLock { $0 = observer }
    #endif
  }

  private func scheduleFlush() {
    let alreadyPending = pending.withLock { value in
      let previous = value
      value = true
      return previous
    }
    guard !alreadyPending else { return }
    worker.async {
      // A commit during the flush schedules a new one for the newly appended frames.
      self.pending.withLock { $0 = false }
      guard self.observation.withLock({ $0 != nil }) else { return }
      self.flush(
        self.file.deletingLastPathComponent().appending(path: self.file.lastPathComponent + "-wal"))
    }
  }

  private func scheduleCheckpoint() {
    worker.async { [weak self] in
      guard let self, self.observation.withLock({ $0 != nil }) else { return }
      _ = self.checkpoint()
    }
  }

  /// A separate, noncreating connection avoids queuing behind the pool's writer.
  func checkpoint() -> Bool {
    var db: OpaquePointer?
    let opened = sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil)
    defer { if let db { sqlite3_close(db) } }
    guard opened == SQLITE_OK, let db,
      sqlite3_busy_timeout(db, 0) == SQLITE_OK,
      sqlite3_exec(db, "PRAGMA checkpoint_fullfsync = ON; PRAGMA schema_version", nil, nil, nil)
        == SQLITE_OK
    else { return false }
    var frames: Int32 = -1
    return sqlite3_wal_checkpoint_v2(db, "main", SQLITE_CHECKPOINT_TRUNCATE, &frames, nil)
      == SQLITE_OK && frames == 0
  }

  private static func fullSync(_ url: URL) {
    let descriptor = open(url.path, O_RDWR | O_CLOEXEC)
    guard descriptor >= 0 else {
      if errno != ENOENT { log.error("Could not open the WAL for full sync") }
      return
    }
    defer { _ = close(descriptor) }
    if fcntl(descriptor, F_FULLFSYNC) != 0 {
      log.error("Could not fully sync the WAL")
    }
  }
}
