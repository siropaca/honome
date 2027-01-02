import Foundation
import HONOMEAPI
import os

public enum PickedPhotoFailure: Error, Equatable, Sendable {
  case outOfSpace
  case unreadable
  case receptionFailed
  case receptionStalled
  case storageFailed

  static func from(_ error: any Error, otherwise failure: Self) -> Self {
    StoreError.isOutOfSpace(error) ? .outOfSpace : failure
  }
}

public struct PickedPhoto: Sendable {
  public struct ConversionSource: Sendable {
    public let sha256: String
    public let type: String
  }

  public let id: UUID
  public let original: OriginalPhoto
  public let metadata: RecordImageMetadata
  public let conversionSource: ConversionSource?
}

struct PickedPhotoFiles: Sendable {
  typealias Copy = @Sendable (URL, URL, () throws -> Void) throws -> Void

  private let root: URL
  let directory: URL

  init(root: URL, owner: UUID) {
    self.root = root
    directory = root.appending(path: "picked", directoryHint: .isDirectory)
      .appending(path: owner.recordKey, directoryHint: .isDirectory)
  }

  func original(_ id: UUID) -> URL {
    directory.appending(path: id.recordKey + ".original")
  }

  func thumbnail(_ id: UUID) -> URL {
    directory.appending(path: id.recordKey + ".jpg")
  }

  func stage() -> Staging {
    .init(
      directory: directory.appending(
        path: ".\(UUID().recordKey).pending", directoryHint: .isDirectory))
  }

  func receive(
    _ source: URL, in staging: Staging, checkCurrent: @escaping @Sendable () throws -> Void,
    copy: Copy
  ) throws {
    try DurableRecordFiles.directory(staging.directory)
    try DurableRecordFiles.excludeSyncBackup(staging.directory, excluded: true)
    try DurableRecordFiles.replace(
      at: staging.original, beforeRename: checkCurrent,
      write: { temporary in
        try copy(source, temporary, checkCurrent)
        try DurableRecordFiles.excludeSyncBackup(temporary, excluded: false)
      })
    let picked = directory.deletingLastPathComponent()
    for ancestor in [directory, picked, root] {
      try DurableRecordFiles.syncDirectory(ancestor)
    }
  }

  static func copyBytes(_ source: URL, to destination: URL, checkCurrent: () throws -> Void) throws
  {
    try Data().write(to: destination, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: destination)
    do {
      try DurableRecordFiles.readChunks(of: source) { bytes in
        try checkCurrent()
        try output.write(contentsOf: bytes)
      }
    } catch {
      try? output.close()
      throw error
    }
    try output.close()
  }

  // The original is the last entry published. An existing copy may be held by a draft or record.
  func publish(_ staging: Staging, for id: UUID) throws {
    let thumbnail = thumbnail(id)
    let original = original(id)
    try DurableRecordFiles.renameFile(staging.thumbnail, to: thumbnail, exclusive: true)
    var originalRenamed = false
    do {
      try DurableRecordFiles.renameFile(staging.original, to: original, exclusive: true)
      originalRenamed = true
      try DurableRecordFiles.syncDirectory(directory)
    } catch {
      Self.discard(thumbnail)
      if originalRenamed { Self.discard(original) }
      try? DurableRecordFiles.syncDirectory(directory)
      throw error
    }
  }

  private static func discard(_ file: URL) {
    do {
      try DurableRecordFiles.remove(file)
    } catch {
      Logger(subsystem: "HONOME", category: "PickedPhotoFiles")
        .error("Could not remove an abandoned picked photo file")
    }
  }

  func discardUnclaimed(_ id: UUID) {
    Self.discard(original(id))
    Self.discard(thumbnail(id))
    try? DurableRecordFiles.syncDirectory(directory)
  }

  struct Staging: Sendable {
    let directory: URL
    var original: URL { directory.appending(path: "image.original") }
    var thumbnail: URL { directory.appending(path: "thumbnail.jpg") }

    func discard() {
      PickedPhotoFiles.discard(directory)
    }
  }
}

// Image I/O work is serialized even when a card and a selection have separate loaders.
private actor PickedPhotoReducer {
  static let shared = PickedPhotoReducer()
  private static let thumbnailSize = RecordImageFile.ThumbnailSize.shortEdge(700, maxLongEdge: 2048)

  func prepare(_ staging: PickedPhotoFiles.Staging, id: UUID) throws -> PickedPhoto {
    let file = staging.original
    try Task.checkCancellation()
    let input = try read(file)
    let metadata = input.metadata
    let inputDigest = try OriginalPhoto.digest(file: file)
    var conversionSource: PickedPhoto.ConversionSource?
    var output = input
    var outputDigest = inputDigest

    if input.needsConversion(byteCount: inputDigest.byteCount) {
      guard let conversion = input.converted() else { throw PickedPhotoFailure.unreadable }
      try Task.checkCancellation()
      try DurableRecordFiles.replace(
        conversion.bytes, at: file,
        validate: { try DurableRecordFiles.excludeSyncBackup($0, excluded: false) })
      conversionSource = .init(
        sha256: inputDigest.sha256, type: input.type.preferredMIMEType ?? input.type.identifier)
      output = try read(file)
      outputDigest = try OriginalPhoto.digest(file: file)
    }

    try Task.checkCancellation()
    guard let mediaType = output.originalMediaType,
      let thumbnail = autoreleasepool(invoking: {
        output.thumbnail(Self.thumbnailSize).flatMap(RecordImageFile.previewJPEG)
      })
    else { throw PickedPhotoFailure.unreadable }

    try DurableRecordFiles.replace(
      thumbnail, at: staging.thumbnail,
      validate: { try DurableRecordFiles.excludeSyncBackup($0, excluded: true) })
    return .init(
      id: id,
      original: .init(
        sha256: outputDigest.sha256, byteCount: outputDigest.byteCount, mediaType: mediaType,
        pixelWidth: output.pixelWidth, pixelHeight: output.pixelHeight,
        orientation: output.orientation),
      metadata: metadata, conversionSource: conversionSource)
  }

  private func read(_ file: URL) throws -> RecordImageFile {
    guard let image = RecordImageFile(file), image.pixelWidth > 0, image.pixelHeight > 0,
      (1...8).contains(image.orientation)
    else { throw PickedPhotoFailure.unreadable }
    return image
  }
}

extension PickedPhotoFiles.Staging {
  func prepare(id: UUID) async throws -> PickedPhoto {
    try await PickedPhotoReducer.shared.prepare(self, id: id)
  }
}
