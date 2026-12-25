import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(iOS)
  import UIKit
#endif

/// Regenerable thumbnails. Use one instance for a signed-in account and clear it on sign-out.
public actor RecordThumbnailCache {
  public enum Size: Int, Sendable {
    case band = 256
    case sheet = 1024
  }

  private struct Frame {
    let image: CGImage
    let cost: Int
    var accessed: UInt64
  }

  private let directory: URL
  private let sharedDirectory: URL?
  private let diskHigh: Int
  private let diskLow: Int
  private let memoryLimit: Int
  private var frames: [String: Frame] = [:]
  private var accessOrder: UInt64 = 0
  private var generation: UInt64 = 0
  private var loading: [UUID: Set<UUID>] = [:]
  private var memoryWarning: Task<Void, Never>?

  /// Scopes the disk cache to a signed-in account using its opaque account UUID.
  public init(account: UUID) {
    let root = URL.cachesDirectory.appending(path: "RecordThumbnails")
    sharedDirectory = root
    directory = root.appending(path: account.uuidString.lowercased())
    diskHigh = 256 << 20
    diskLow = 192 << 20
    memoryLimit = 48 << 20
  }

  /// Sets small limits in the cache regression tests.
  init(directory: URL, diskHigh: Int, diskLow: Int, memoryLimit: Int) {
    self.directory = directory
    sharedDirectory = nil
    self.diskHigh = diskHigh
    self.diskLow = diskLow
    self.memoryLimit = memoryLimit
  }

  deinit { memoryWarning?.cancel() }

  /// Returns a cached thumbnail, or decodes a verified original supplied lazily by the caller.
  public func image(
    photoID: UUID, size: Size, original: @Sendable () async throws -> URL?
  ) async -> CGImage? {
    observeMemoryWarnings()
    let key = "\(photoID.recordKey)-\(size.rawValue).jpg"
    let file = directory.appending(path: key)
    let started = generation
    if let frame = frames[key] {
      remember(frame.image, key: key)
      touch(file)
      return frame.image
    }
    if let image = Self.decode(file, limit: size.rawValue) {
      remember(image, key: key)
      touch(file)
      return image
    }
    let request = UUID()
    loading[photoID, default: []].insert(request)
    defer {
      loading[photoID]?.remove(request)
      if loading[photoID]?.isEmpty == true { loading[photoID] = nil }
    }
    let image: CGImage?
    if let source = try? await original() {
      image = await Task.detached(priority: .utility) {
        Self.decode(source, limit: size.rawValue)
      }.value
    } else {
      image = nil
    }
    guard !Task.isCancelled, started == generation, loading[photoID]?.contains(request) == true
    else { return nil }
    guard let image else {
      return cachedFallback(photoID: photoID, size: size == .sheet ? .band : .sheet)
    }
    remember(image, key: key)
    if let bytes = Self.jpeg(image) {
      try? DurableRecordFiles.directory(directory)
      try? bytes.write(to: file, options: .atomic)
      trimDisk()
    }
    return image
  }

  /// Reuses the other print size without persisting it as a higher-resolution result.
  private func cachedFallback(photoID: UUID, size: Size) -> CGImage? {
    let key = "\(photoID.recordKey)-\(size.rawValue).jpg"
    let file = directory.appending(path: key)
    let image = frames[key]?.image ?? Self.decode(file, limit: size.rawValue)
    if let image {
      remember(image, key: key)
      touch(file)
    }
    return image
  }

  /// Invalidates both thumbnail sizes and rejects in-flight decodes after a record is removed.
  public func remove(photoID: UUID) {
    loading[photoID] = nil
    for size in [Size.band, .sheet] {
      let key = "\(photoID.recordKey)-\(size.rawValue).jpg"
      frames[key] = nil
      try? DurableRecordFiles.remove(directory.appending(path: key))
    }
  }

  /// Releases decoded pixels when the OS reports memory pressure.
  public func clearMemory() {
    generation &+= 1
    frames = [:]
  }

  /// Drops account thumbnails and any in-flight publications at sign-out.
  public func clear() {
    clearMemory()
    memoryWarning?.cancel()
    memoryWarning = nil
    try? DurableRecordFiles.remove(directory)
  }

  /// Listens for warnings once the cache is first used.
  private func observeMemoryWarnings() {
    #if os(iOS)
      guard memoryWarning == nil else { return }
      memoryWarning = Task { @MainActor [weak self] in
        for await _ in NotificationCenter.default.notifications(
          named: UIApplication.didReceiveMemoryWarningNotification)
        {
          await self?.clearMemory()
        }
      }
    #endif
  }

  /// Caps decoded bytes, dropping least-recently used frames until within budget.
  private func remember(_ image: CGImage, key: String) {
    accessOrder &+= 1
    frames[key] = .init(image: image, cost: image.bytesPerRow * image.height, accessed: accessOrder)
    var bytes = frames.values.reduce(0) { $0 + $1.cost }
    for (id, frame) in frames.sorted(by: { $0.value.accessed < $1.value.accessed })
    where bytes > memoryLimit {
      frames[id] = nil
      bytes -= frame.cost
    }
  }

  /// Maintains LRU ordering on disk using each thumbnail's last access by the cache.
  private func touch(_ file: URL) {
    try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
  }

  /// Drops the oldest generated files to the low-water mark when the cache grows too large.
  private func trimDisk() {
    let directories =
      sharedDirectory.map { (try? DurableRecordFiles.contents($0)) ?? [] } ?? [directory]
    let files = directories.flatMap { (try? DurableRecordFiles.contents($0)) ?? [] }
    let entries = files.compactMap { url -> (URL, Date, Int)? in
      guard url.pathExtension == "jpg",
        let info = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
        let bytes = info.fileSize
      else { return nil }
      return (url, info.contentModificationDate ?? .distantPast, bytes)
    }.sorted { ($0.1, $0.0.lastPathComponent) < ($1.1, $1.0.lastPathComponent) }
    var bytes = entries.reduce(0) { $0 + $1.2 }
    guard bytes > diskHigh else { return }
    for (url, _, size) in entries where bytes > diskLow {
      do {
        try DurableRecordFiles.remove(url)
        bytes -= size
      } catch {}
    }
  }

  /// Decodes a bounded, oriented frame without caching a full-size source image.
  private static func decode(_ file: URL, limit: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: limit,
      ] as CFDictionary)
  }

  /// Encodes only rendered pixels, dropping the source's embedded metadata.
  private static func jpeg(_ image: CGImage) -> Data? {
    let bytes = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        bytes, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? bytes as Data : nil
  }
}
