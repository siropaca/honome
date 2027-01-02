import Darwin
import Foundation
import os

/// Atomically publishes files after checking and flushing their temporary bytes.
enum DurableRecordFiles {
  private static let log = Logger(subsystem: "HONOME", category: "RecordStorage")
  private static let unsupported = [EINVAL, ENOTTY, ENOTSUP, EOPNOTSUPP, ENOSYS]

  /// Creates a directory whose children inherit the account store's file protection.
  static func directory(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try protect(url)
  }

  /// Applies protection independently of the directory's inherited setting.
  static func protect(_ url: URL) throws {
    #if os(iOS)
      try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: url.path)
    #endif
  }

  /// Flushes a directory entry after an atomic rename where the filesystem supports it.
  static func syncDirectory(_ url: URL) throws {
    let descriptor = open(url.path, O_RDONLY)
    guard descriptor >= 0 else { throw posix() }
    defer { _ = close(descriptor) }
    if fsync(descriptor) != 0, !unsupported.contains(errno) { throw posix() }
  }

  /// Writes and protects a temporary file, validates it, then flushes and atomically publishes it.
  static func replace(
    _ data: Data, at destination: URL,
    validate: (URL) throws -> Void = { _ in },
    beforeRename: () throws -> Void = {}
  ) throws {
    try replace(at: destination, validate: validate, beforeRename: beforeRename) { temporary in
      try data.write(to: temporary, options: .withoutOverwriting)
    }
  }

  static func replace(
    at destination: URL,
    validate: (URL) throws -> Void = { _ in },
    beforeRename: () throws -> Void = {},
    write: (URL) throws -> Void
  ) throws {
    let directory = destination.deletingLastPathComponent()
    let temporary = directory.appending(path: ".\(UUID().uuidString.lowercased()).pending")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try write(temporary)
    try protect(temporary)
    try validate(temporary)
    let handle = try FileHandle(forWritingTo: temporary)
    var closed = false
    defer { if !closed { try? handle.close() } }
    if fcntl(handle.fileDescriptor, F_FULLFSYNC) == -1 {
      guard unsupported.contains(errno) else { throw posix() }
      log.notice("F_FULLFSYNC unavailable for a record file, falling back to fsync")
      guard fsync(handle.fileDescriptor) == 0 else { throw posix() }
    }
    try handle.close()
    closed = true
    try beforeRename()
    try renameFile(temporary, to: destination)
    try syncDirectory(directory)
  }

  static func renameFile(_ source: URL, to destination: URL, exclusive: Bool = false) throws {
    let result =
      exclusive
      ? renamex_np(source.path, destination.path, UInt32(RENAME_EXCL))
      : rename(source.path, destination.path)
    guard result == 0 else { throw posix() }
  }

  static func readChunks(of file: URL, consume: (Data) throws -> Void) throws {
    let input = try FileHandle(forReadingFrom: file)
    defer { try? input.close() }
    while let bytes = try input.read(upToCount: 1 << 20), !bytes.isEmpty {
      try consume(bytes)
    }
  }

  /// Captures the current POSIX error without attaching private paths.
  private static func posix() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }

  /// Removes a path if it exists while propagating permission and I/O errors.
  static func remove(_ url: URL) throws {
    do { try FileManager.default.removeItem(at: url) } catch let error as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    {}
  }

  /// Lists the directory, treating a missing directory as empty.
  static func contents(_ url: URL) throws -> [URL] {
    do {
      return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
    } catch let error as CocoaError
      where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    { return [] }
  }
}
