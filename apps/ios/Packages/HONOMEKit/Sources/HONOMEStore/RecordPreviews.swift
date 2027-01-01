import CoreGraphics
import Foundation
import GRDB
import HONOMEAPI
import ImageIO
import Synchronization
import UniformTypeIdentifiers

package struct RecordPreviewWork: Sendable {
  package let photo: RecordSyncPhoto
  package let epoch: String?
  let revision: Int64?
}

enum RecordPreviewImage {
  private static let queue: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 2
    queue.qualityOfService = .utility
    return queue
  }()

  private static func decode<T: Sendable>(
    priority: Operation.QueuePriority, _ work: @escaping @Sendable () -> T?
  ) async -> T? {
    let operation = BlockOperation()
    operation.queuePriority = priority
    let result = Mutex<T?>(nil)
    operation.addExecutionBlock { [weak operation] in
      guard operation?.isCancelled == false else { return }
      let value = work()
      result.withLock { $0 = value }
    }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        operation.completionBlock = { [weak operation] in
          continuation.resume(
            returning: operation?.isCancelled == true ? nil : result.withLock { $0 })
        }
        queue.addOperation(operation)
      }
    } onCancel: {
      operation.cancel()
    }
  }

  static func render(_ file: URL, limit: Int) async -> CGImage? {
    await decode(priority: .high) { thumbnail(file, limit: limit) }
  }

  static func makePreview(_ file: URL, visible: Bool) async -> Data? {
    await decode(priority: visible ? .high : .low) { thumbnail(file, limit: 512).flatMap(jpeg) }
  }

  static func thumbnail(_ file: URL, limit: Int) -> CGImage? {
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

  static func jpeg(_ image: CGImage) -> Data? {
    let bytes = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        bytes, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? bytes as Data : nil
  }

  static func isPreview(_ source: CGImageSource) -> Bool {
    guard CGImageSourceGetType(source) == UTType.jpeg.identifier as CFString,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...512).contains(width),
      let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...512).contains(height),
      let image = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    else { return false }
    return (1...512).contains(image.width) && (1...512).contains(image.height)
  }

  static func isPreview(_ file: URL) -> Bool {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
    return isPreview(source)
  }

  static func isPreview(_ data: Data) -> Bool {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
    return isPreview(source)
  }
}

extension RecordStorage {
  /// Each event follows a change to the local preview for this session.
  public func recordPreviewChanges() -> AsyncStream<UUID> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: UUID.self, bufferingPolicy: .bufferingNewest(64))
    previewObservers[id] = continuation
    continuation.onTermination = { [weak self] _ in Task { await self?.removePreviewObserver(id) } }
    return stream
  }

  private func removePreviewObserver(_ id: UUID) { previewObservers[id] = nil }

  /// Published previews were verified when written. Image consumers recover a failed decode.
  public func recordPreviewURL(photoID: UUID, visible: Bool = false) async throws -> URL? {
    let url = try access { store in store.previewURL(photoID) }
    if FileManager.default.fileExists(atPath: url.path) {
      knownPreviewIDs?.insert(photoID.recordKey)
      return url
    }
    let waiter = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        guard !Task.isCancelled else {
          continuation.resume(throwing: CancellationError())
          return
        }
        if previewTasks[photoID] == nil {
          let id = UUID()
          let task = Task(priority: .utility) {
            do {
              let url = try await makeRecordPreview(photoID: photoID, visible: visible)
              finishPreview(photoID: photoID, id: id, result: .success(url))
            } catch {
              finishPreview(photoID: photoID, id: id, result: .failure(error))
            }
          }
          previewTasks[photoID] = .init(id: id, task: task, waiters: [:])
        }
        previewTasks[photoID]?.waiters[waiter] = continuation
      }
    } onCancel: {
      Task { await self.cancelPreviewWaiter(waiter, photoID: photoID) }
    }
  }

  private func finishPreview(photoID: UUID, id: UUID, result: Result<URL?, Error>) {
    guard previewTasks[photoID]?.id == id,
      let load = previewTasks.removeValue(forKey: photoID)
    else { return }
    for waiter in load.waiters.values { waiter.resume(with: result) }
  }

  private func cancelPreviewWaiter(_ waiter: UUID, photoID: UUID) {
    let cancelled = previewTasks[photoID]?.waiters.removeValue(forKey: waiter)
    cancelled?.resume(throwing: CancellationError())
    if previewTasks[photoID]?.waiters.isEmpty == true {
      previewTasks.removeValue(forKey: photoID)?.task.cancel()
    }
  }

  /// Discards a corrupt preview only if it is still the file that failed decoding.
  public func repairRecordPreview(photoID: UUID, failedURL: URL) async throws -> URL? {
    let url = try access { $0.previewURL(photoID) }
    guard url == failedURL else { return nil }
    let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    let readable = await RecordPreviewImage.render(url, limit: 512) != nil
    try Task.checkCancellation()
    if readable { return url }
    let current = try? url.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    if current == date {
      try access { _ in try DurableRecordFiles.remove(url) }
      knownPreviewIDs?.remove(photoID.recordKey)
      for observer in previewObservers.values { observer.yield(photoID) }
    }
    return try await recordPreviewURL(photoID: photoID, visible: true)
  }

  private func makeRecordPreview(photoID: UUID, visible: Bool) async throws -> URL? {
    guard let work = try previewWork(photoID),
      let original = try await verifiedSyncOriginal(work.photo),
      let bytes = await RecordPreviewImage.makePreview(original, visible: visible)
    else { return nil }
    try Task.checkCancellation()
    return try publishPreview(work, bytes: bytes)
  }

  package func previewWork(_ id: UUID, forNetwork: Bool = false) throws -> RecordPreviewWork? {
    try access { store in
      try store.read { db, _ in
        guard let photo = try store.syncPhoto(db, id: id.recordKey) else { return nil }
        if forNetwork,
          try Bool.fetchOne(
            db,
            sql:
              "SELECT first_upload IS NOT NULL FROM local_photos WHERE account_id = ? AND photo_id = ?",
            arguments: [store.owner, photo.id]) == true
        {
          return nil
        }
        return try .init(
          photo: photo, epoch: store.syncPosition(db).epoch,
          revision: store.syncOriginalVersion(db, photo: photo.id))
      }
    }
  }

  /// Publishes an API-validated preview only for the matching local record.
  package func finishSyncPreview(_ work: RecordPreviewWork, response: DownloadedRecordPhoto) throws
  {
    guard response.previewSize == 512,
      response.epoch == work.epoch, response.photoID == work.photo.id,
      response.owner == (try access { $0.owner }), response.saveID == work.photo.saveID,
      response.bytes.count <= Self.previewByteLimit
    else { throw RecordStoreError.invalidOriginal }
    _ = try publishPreview(work, bytes: response.bytes)
  }

  private func publishPreview(_ work: RecordPreviewWork, bytes: Data) throws -> URL {
    try Task.checkCancellation()
    let key = work.photo.id
    guard let id = UUID(uuidString: key) else { throw RecordStoreError.invalidOriginal }
    let url = try access { store in
      try store.read { db, _ in
        guard try store.syncPosition(db).epoch == work.epoch,
          try store.syncPhoto(db, id: key) == work.photo,
          try store.liveItemSavedMeal(db, item: work.photo.itemID) != nil,
          try store.syncOriginalVersion(db, photo: key) == work.revision
        else { throw RecordSyncError.sessionChanged }
      }
      let url = store.previewURL(id)
      let folder = url.deletingLastPathComponent()
      try DurableRecordFiles.directory(folder)
      try DurableRecordFiles.excludeSyncBackup(folder, excluded: true)
      try DurableRecordFiles.replace(bytes, at: url)
      return url
    }
    knownPreviewIDs?.insert(key)
    for observer in previewObservers.values { observer.yield(id) }
    return url
  }

  /// Reads at most one page of live missing previews, preserving explicit window order.
  package func missingRecordPreviews(
    ordered: [UUID]?, excluding: Set<String>, localOnly: Bool = false, limit: Int = 16
  ) throws -> [UUID] {
    try access { store in
      if knownPreviewIDs == nil {
        let files = try DurableRecordFiles.contents(store.previewDirectory)
        knownPreviewIDs = Set(
          files.filter { $0.pathExtension == "jpg" }.map {
            $0.deletingPathExtension().lastPathComponent
          })
      }
      let skipped = (knownPreviewIDs ?? []).union(excluding)
      let missingOrder = ordered?.filter { !skipped.contains($0.recordKey) }
      if let missingOrder, missingOrder.isEmpty { return [] }
      let requested = missingOrder.map { $0.map(\.recordKey) }
      let input = try requested.map {
        String(decoding: try JSONEncoder().encode($0), as: UTF8.self)
      }
      let ignored = String(decoding: try JSONEncoder().encode(skipped.sorted()), as: UTF8.self)
      return try store.read { db, owner in
        try String.fetchAll(
          db,
          sql: """
            WITH ranked AS (
              SELECT p.photo_id, i.at, i.item_id, lead.meal_id, l.first_upload,
                min(i.at) OVER (PARTITION BY lead.meal_id) AS meal_at
              FROM item_photos p JOIN record_memberships m USING (account_id, item_id)
              JOIN record_memberships lead ON lead.account_id = m.account_id AND lead.item_id = m.lead_id
              JOIN items i USING (account_id, item_id)
              JOIN local_photos l USING (account_id, photo_id)
              WHERE p.account_id = :owner AND p.ordinal = 0
                AND (NOT :local OR l.state = 'available')
                AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = p.account_id AND r.item_id = p.item_id)
            )
            SELECT DISTINCT ranked.photo_id FROM ranked
            LEFT JOIN json_each(:requested) AS wanted ON wanted.value = ranked.photo_id
            WHERE (:requested IS NULL OR wanted.key IS NOT NULL)
              AND (:local OR ranked.first_upload IS NULL)
              AND ranked.photo_id NOT IN (SELECT value FROM json_each(:ignored))
            ORDER BY wanted.key, meal_at DESC, meal_id DESC, at, item_id LIMIT :limit
            """,
          arguments: [
            "owner": owner, "local": localOnly, "requested": input,
            "ignored": ignored, "limit": limit,
          ]
        ).compactMap(UUID.init(uuidString:))
      }
    }
  }

  package func requestPreviewBackfill() {
    guard previewBackfill == nil else { return }
    previewBackfill = Task(priority: .utility) { [weak self] in await self?.backfillRecordPreviews()
    }
  }

  private func backfillRecordPreviews() async {
    defer { previewBackfill = nil }
    var skipped: Set<String> = []
    while !Task.isCancelled, mayBackfillPreviews(),
      let ids = try? missingRecordPreviews(ordered: nil, excluding: skipped, localOnly: true),
      !ids.isEmpty
    {
      for id in ids {
        if Task.isCancelled || !mayBackfillPreviews() { return }
        if (try? await recordPreviewURL(photoID: id)) == nil { skipped.insert(id.recordKey) }
      }
      await Task.yield()
    }
  }

  private func mayBackfillPreviews() -> Bool {
    let process = ProcessInfo.processInfo
    guard
      Self.permitsPreviewBackfill(
        lowPower: process.isLowPowerModeEnabled, thermalState: process.thermalState),
      let capacity = try? access({ try $0.availableCaptureCapacity() })
    else { return false }
    return capacity >= (512 << 20)
  }

  static func permitsPreviewBackfill(
    lowPower: Bool, thermalState: ProcessInfo.ThermalState
  ) -> Bool {
    guard !lowPower else { return false }
    switch thermalState {
    case .nominal, .fair: return true
    case .serious, .critical: return false
    @unknown default: return false
    }
  }

  package func stopPreviewWork() async {
    let backfill = previewBackfill
    let loading = previewTasks.values.map(\.task)
    backfill?.cancel()
    for task in loading { task.cancel() }
    await backfill?.value
    for task in loading { _ = await task.result }
    for observer in previewObservers.values { observer.finish() }
    previewObservers.removeAll()
  }
}

extension RecordStore {
  var previewDirectory: URL {
    Self.previewDirectory(parent: root.deletingLastPathComponent(), owner: owner)
  }

  static func previewDirectory(parent: URL, owner: String) -> URL {
    parent.appending(path: "RecordPreviews", directoryHint: .isDirectory)
      .appending(path: owner, directoryHint: .isDirectory)
  }

  func hasReadableSyncPreview(_ photoID: UUID) -> Bool {
    // Previews are validated before publication. A failed decode removes the file.
    FileManager.default.isReadableFile(atPath: previewURL(photoID).path)
  }

  func previewURL(_ photoID: UUID) -> URL {
    previewDirectory.appending(path: photoID.recordKey + ".jpg")
  }

  func removeRecordThumbnails(_ photoID: UUID) throws {
    try DurableRecordFiles.remove(previewURL(photoID))
    let disposable = URL.cachesDirectory.appending(path: "RecordThumbnails").appending(path: owner)
    for edge in [256, 512, 1024] {
      try DurableRecordFiles.remove(disposable.appending(path: "\(photoID.recordKey)-\(edge).jpg"))
    }
  }
}
