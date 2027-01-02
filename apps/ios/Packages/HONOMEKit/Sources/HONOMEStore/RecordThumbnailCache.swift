import CoreGraphics
import Foundation
import HONOMEAPI

#if os(iOS)
  import UIKit
#endif

/// Decoded thumbnails and the disposable sizes for one signed-in account.
public actor RecordThumbnailCache {
  public enum Size: Int, Sendable {
    case band = 256
    case days = 512
    case sheet = 1024
    case detailOriginal = 2560

    var thumbnailSize: RecordImageFile.ThumbnailSize {
      if self == .detailOriginal { return .longEdge(rawValue) }
      // Match the previous dimensions for a 4:3 camera image.
      return .shortEdge(rawValue * 3 / 4, maxLongEdge: rawValue * 2)
    }
  }

  private struct Frame {
    let image: CGImage
    var cost: Int { image.bytesPerRow * image.height }
  }

  private struct Load {
    let id: UUID
    let task: Task<Void, Never>
    var waiters: [UUID: CheckedContinuation<CGImage?, Never>]
  }

  private struct DiskEntry {
    let bytes: Int
    var touched: Date
  }

  private let directory: URL
  private let diskRoot: URL
  private let diskHigh: Int
  private let diskLow: Int
  private let memoryLimit: Int
  private var frames: [String: Frame] = [:]
  private var frameOrder: [String] = []
  private var memoryBytes = 0
  private var diskEntries: [URL: DiskEntry]?
  private var diskBytes = 0
  private var loading: [String: Load] = [:]
  private var memoryWarning: Task<Void, Never>?

  public init(account: UUID) {
    let root = URL.cachesDirectory.appending(path: "RecordThumbnails")
    diskRoot = root
    directory = root.appending(path: account.uuidString.lowercased())
    diskHigh = 256 << 20
    diskLow = 192 << 20
    memoryLimit = 48 << 20
  }

  init(directory: URL, diskHigh: Int, diskLow: Int, memoryLimit: Int) {
    self.directory = directory
    diskRoot = directory
    self.diskHigh = diskHigh
    self.diskLow = diskLow
    self.memoryLimit = memoryLimit
  }

  deinit { memoryWarning?.cancel() }

  /// Reads the durable preview through the supplied store; only the 256 and 1024 are disk-cached here.
  public func image(
    photoID: UUID, size: Size, preview: @escaping @Sendable () async throws -> URL? = { nil },
    repairPreview: @escaping @Sendable (URL) async throws -> URL? = { _ in nil },
    original: @escaping @Sendable () async throws -> URL?
  ) async -> CGImage? {
    observeMemoryWarnings()
    let key = key(photoID, size)
    if let frame = frames[key] {
      remember(frame.image, key: key)
      touch(directory.appending(path: key))
      return frame.image
    }
    let waiter = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled else {
          continuation.resume(returning: nil)
          return
        }
        if loading[key] == nil {
          let id = UUID()
          let task = Task { [weak self] in
            guard let self else { return }
            let value = await self.loadImage(
              photoID, size: size, key: key, id: id, preview: preview,
              repairPreview: repairPreview, original: original)
            await self.finish(key, id: id, image: value)
          }
          loading[key] = .init(id: id, task: task, waiters: [:])
        }
        loading[key]?.waiters[waiter] = continuation
      }
    } onCancel: {
      Task { await self.cancelWaiter(waiter, for: key) }
    }
  }

  private func finish(_ key: String, id: UUID, image: CGImage?) {
    guard loading[key]?.id == id, let load = loading.removeValue(forKey: key) else { return }
    for waiter in load.waiters.values { waiter.resume(returning: image) }
  }

  private func cancelWaiter(_ waiter: UUID, for key: String) {
    loading[key]?.waiters.removeValue(forKey: waiter)?.resume(returning: nil)
    if loading[key]?.waiters.isEmpty == true { cancelLoad(for: key) }
  }

  private func cancelLoad(for key: String) {
    guard let load = loading.removeValue(forKey: key) else { return }
    load.task.cancel()
    for waiter in load.waiters.values { waiter.resume(returning: nil) }
  }

  private func loadImage(
    _ photoID: UUID, size: Size, key: String, id: UUID,
    preview: @Sendable () async throws -> URL?,
    repairPreview: @Sendable (URL) async throws -> URL?,
    original: @Sendable () async throws -> URL?
  ) async -> CGImage? {
    let path = directory.appending(path: key)
    let disposable = size == .band || size == .sheet
    let thumbnailSize = size.thumbnailSize
    func readPreview(size: RecordImageFile.ThumbnailSize) async -> CGImage? {
      guard !Task.isCancelled, let local = try? await preview() else { return nil }
      if let image = await RecordPreviewImage.render(local, size: size) { return image }
      guard !Task.isCancelled, let repaired = try? await repairPreview(local) else { return nil }
      return await RecordPreviewImage.render(repaired, size: size)
    }
    var output: CGImage?
    var shouldWrite = false
    var needsLargerOriginal = false
    if disposable, FileManager.default.fileExists(atPath: path.path) {
      output = await RecordPreviewImage.render(path, size: thumbnailSize)
    }
    if output == nil, size == .days || size == .band {
      output = await readPreview(size: thumbnailSize)
      shouldWrite = size == .band
      if let output {
        // Allow for rounding the aspect ratio to whole preview pixels.
        needsLargerOriginal =
          thumbnailSize.longEdge(width: output.width, height: output.height)
          > RecordImageFile.previewLongEdge + 1
      }
    }
    if output == nil || needsLargerOriginal, !Task.isCancelled,
      let local = try? await original(),
      let rendered = await RecordPreviewImage.render(local, size: thumbnailSize)
    {
      output = rendered
      shouldWrite = disposable
      needsLargerOriginal = false
    }
    guard !Task.isCancelled, loading[key]?.id == id else { return nil }
    if let output {
      // An original arriving later can replace a narrow, lower-resolution preview.
      if size != .detailOriginal, !needsLargerOriginal { remember(output, key: key) }
      if shouldWrite, !needsLargerOriginal, let bytes = RecordImageFile.previewJPEG(output) {
        write(bytes, to: path)
      } else {
        touch(path)
      }
      return output
    }
    if size != .days,
      let small = await readPreview(
        size: .longEdge(min(size.rawValue, RecordImageFile.previewLongEdge)))
    {
      return loading[key]?.id == id ? small : nil
    }
    for fallback in [Size.band, .sheet] where fallback != size {
      let other = self.key(photoID, fallback)
      if let image = frames[other]?.image { return image }
      let url = directory.appending(path: other)
      if FileManager.default.fileExists(atPath: url.path),
        let image = await RecordPreviewImage.render(
          url, size: .longEdge(min(fallback.rawValue, size.rawValue)))
      {
        guard loading[key]?.id == id else { return nil }
        touch(url)
        return image
      }
    }
    return nil
  }

  private func key(_ photoID: UUID, _ size: Size) -> String {
    "\(photoID.recordKey)-\(size.rawValue).jpg"
  }

  public func remove(photoID: UUID) {
    for size in [Size.band, .days, .sheet, .detailOriginal] {
      let key = key(photoID, size)
      cancelLoad(for: key)
      forgetFrame(key)
      let file = directory.appending(path: key)
      try? DurableRecordFiles.remove(file)
      diskBytes -= diskEntries?.removeValue(forKey: file)?.bytes ?? 0
    }
  }

  public func clearMemory() {
    for key in Array(loading.keys) { cancelLoad(for: key) }
    discardFrames()
  }

  private func discardFrames() {
    frames.removeAll()
    frameOrder.removeAll()
    memoryBytes = 0
  }

  public func clear() {
    clearMemory()
    memoryWarning?.cancel()
    memoryWarning = nil
    try? DurableRecordFiles.remove(directory)
    diskBytes = 0
    diskEntries = nil
  }

  private func observeMemoryWarnings() {
    #if os(iOS)
      guard memoryWarning == nil else { return }
      memoryWarning = Task { @MainActor [weak self] in
        for await _ in NotificationCenter.default.notifications(
          named: UIApplication.didReceiveMemoryWarningNotification)
        {
          // A view may already be re-requesting this photo after the warning.
          await self?.discardFrames()
        }
      }
    #endif
  }

  private func forgetFrame(_ key: String) {
    if let frame = frames.removeValue(forKey: key) { memoryBytes -= frame.cost }
    frameOrder.removeAll { $0 == key }
  }

  private func remember(_ image: CGImage, key: String) {
    forgetFrame(key)
    let frame = Frame(image: image)
    frames[key] = frame
    frameOrder.append(key)
    memoryBytes += frame.cost
    while memoryBytes > memoryLimit, let oldest = frameOrder.first { forgetFrame(oldest) }
  }

  private func touch(_ file: URL) {
    let date = Date.now
    try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    diskEntries?[file]?.touched = date
  }

  private func write(_ data: Data, to file: URL) {
    if diskEntries == nil { readDiskUsage() }
    do {
      try DurableRecordFiles.directory(directory)
      try data.write(to: file, options: .atomic)
    } catch { return }
    diskBytes -=
      diskEntries?.updateValue(.init(bytes: data.count, touched: .now), forKey: file)?.bytes ?? 0
    diskBytes += data.count
    guard diskBytes > diskHigh, let entries = diskEntries else { return }
    let oldest = entries.sorted {
      ($0.value.touched, $0.key.path) < ($1.value.touched, $1.key.path)
    }
    for (file, entry) in oldest where diskBytes > diskLow {
      do {
        try DurableRecordFiles.remove(file)
        diskEntries?[file] = nil
        diskBytes -= entry.bytes
      } catch {}
    }
  }

  private func readDiskUsage() {
    let directories =
      diskRoot == directory ? [directory] : (try? DurableRecordFiles.contents(diskRoot)) ?? []
    var entries: [URL: DiskEntry] = [:]
    for folder in directories {
      for file in (try? DurableRecordFiles.contents(folder)) ?? [] where file.pathExtension == "jpg"
      {
        guard
          let info = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
          let bytes = info.fileSize
        else { continue }
        entries[file] = .init(bytes: bytes, touched: info.contentModificationDate ?? .distantPast)
      }
    }
    diskEntries = entries
    diskBytes = entries.values.reduce(0) { $0 + $1.bytes }
  }
}
