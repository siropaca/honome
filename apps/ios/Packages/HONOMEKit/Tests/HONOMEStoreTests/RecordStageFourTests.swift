import CoreGraphics
import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import ImageIO
import Testing

@testable import HONOMEStore

struct RecordStageFourTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func savedPreviewIsReadableAndRemovalDeletesIt() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let picture = try #require(try await storage.recordPreviewURL(photoID: capture.photoID))
    let source = try #require(CGImageSourceCreateWithURL(picture as CFURL, nil))
    #expect(CGImageSourceCreateImageAtIndex(source, 0, nil) != nil)
    _ = try await storage.removeItem(capture.itemID, request: req(capture.atMs))
    #expect(!FileManager.default.fileExists(atPath: picture.path))
  }

  @Test func corruptPreviewIsRepairedOnlyAfterADecodeFails() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let picture = try #require(try await storage.recordPreviewURL(photoID: capture.photoID))
    let corrupt = Data([0, 1, 2, 3])
    try corrupt.write(to: picture, options: .atomic)

    let unverified = try await storage.recordPreviewURL(photoID: capture.photoID)
    #expect(unverified == picture)
    #expect(try Data(contentsOf: picture) == corrupt)
    let repaired = try await storage.repairRecordPreview(
      photoID: capture.photoID, failedURL: picture)
    #expect(repaired == picture)
    #expect(RecordImageFile(picture)?.isPreview(.local) == true)
  }

  @Test func aNarrowPreviewCanBeReplacedByALocallyAvailableOriginal() async throws {
    let root = workspace.directory
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let preview = root.appending(path: "preview.jpg")
    let original = root.appending(path: "original.jpg")
    let pixels = try #require(
      CGContext(
        data: nil, width: 1600, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(pixels.makeImage())
    let bytes = try #require(RecordImageFile.previewJPEG(image))
    try bytes.write(to: original)
    let small = try #require(RecordImageFile(bytes)?.thumbnail(.longEdge(512)))
    try #require(RecordImageFile.previewJPEG(small)).write(to: preview)

    let cache = RecordThumbnailCache(
      directory: root.appending(path: "cache"), diskHigh: .max, diskLow: 0, memoryLimit: .max)
    let photo = try rid()
    let fallback = try #require(
      await cache.image(photoID: photo, size: .days, preview: { preview }, original: { nil }))
    #expect(fallback.width == 512)
    let sharper = try #require(
      await cache.image(photoID: photo, size: .days, preview: { preview }, original: { original }))
    #expect(sharper.width == 1024)
    #expect(sharper.height > fallback.height)
  }

  @Test(arguments: ["public.jpeg", "public.heic"])
  func offlinePreviewDropsLocationAndSurvivesSignOut(mediaType: String) async throws {
    let database = try openDatabase()
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let capture = try cap()
    let pixels = try #require(
      CGContext(
        data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64 * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(pixels.makeImage())
    let encoded = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(
        encoded, mediaType as CFString, 1, nil))
    let metadata: [CFString: Any] = [
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 0.0,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 0.0,
        kCGImagePropertyGPSLongitudeRef: "E",
      ],
      kCGImagePropertyOrientation: 6,
    ]
    CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    let bytes = encoded as Data
    let original = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    let originalMetadata = try #require(
      CGImageSourceCopyPropertiesAtIndex(original, 0, nil) as? [CFString: Any])
    #expect(originalMetadata[kCGImagePropertyGPSDictionary] != nil)
    _ = try await storage.protect(bytes, capture: capture)
    let snapshot = try await storage.recordSnapshot(
      req(
        capture.atMs, preview: .init(capture: capture, newMealID: try rid())))
    let shown = try #require(snapshot.preview)
    let local = try await relocateOriginal(storage, capture: capture)
    #expect(try await storage.recoverOnLaunch().drafts.map(\.capture.context) == [capture])
    _ = try await storage.save(capture: capture, shown: shown, atMs: capture.atMs)
    let file = try #require(try await storage.recordPreviewURL(photoID: capture.photoID))
    let preview = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
    let previewMetadata = try #require(
      CGImageSourceCopyPropertiesAtIndex(preview, 0, nil) as? [CFString: Any])
    #expect(previewMetadata[kCGImagePropertyGPSDictionary] == nil)
    let oriented = try #require(CGImageSourceCreateImageAtIndex(preview, 0, nil))
    #expect(oriented.width == 48)
    #expect(oriented.height == 64)
    try database.saveSignOut(generation: ticket.generation + 1, at: .now)
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(try Data(contentsOf: local) == bytes)
    await #expect(throws: RecordStoreError.wrongSession) {
      _ = try await storage.recordPreviewURL(photoID: capture.photoID)
    }
    await #expect(throws: RecordStoreError.wrongSession) {
      _ = try await storage.syncOriginalURL(photoID: capture.photoID)
    }
    let nextTicket = SessionTicket(
      accountId: ticket.accountId, sessionId: "restored", generation: ticket.generation + 2)
    try database.saveSignIn(
      .init(ticket: nextTicket, subject: "fixture", email: "", signedInAt: .now))
    let next = database.recordStorage(ticket: nextTicket, build: .init(version: "1", number: 478))
    #expect(try await next.syncOriginalURL(photoID: capture.photoID) == local)
  }

  @Test func permanentPreviewCleanupIsScopedToTheDeletedAccount() throws {
    let directory = workspace.directory
    let files = SQLiteAccountFiles(folder: directory)
    let deleted = UUID()
    let retained = UUID()
    func seed(_ id: UUID) throws -> URL {
      let folder = RecordStore.previewDirectory(parent: directory, owner: id.recordKey)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let photo = folder.appending(path: "fixture.jpg")
      try jpeg().write(to: photo)
      return photo
    }
    let removed = try seed(deleted)
    let preserved = try seed(retained)
    try files.removeAccountPreviews(for: deleted)
    #expect(!FileManager.default.fileExists(atPath: removed.path))
    #expect(FileManager.default.fileExists(atPath: preserved.path))
  }

  @Test func signOutCountsOnlyNonemptyItemDrafts() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.memo = "fixture text"
    let revision = try await storage.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime)
    #expect(try await storage.recordSignOutSummary().hasDraft)
    try await storage.discardItemEditDraft(capture.itemID, expectedRevision: revision)
    #expect(try await !storage.recordSignOutSummary().hasDraft)
  }

  @Test func releaseRequiresAReadablePersistentPreview() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let original = try await storage.originalURL(for: capture)
    let preview = try #require(try await storage.recordPreviewURL(photoID: capture.photoID))
    _ = try await RecordRetentionTests().confirmSaves(storage, receipt: true)
    await storage.stopPreviewWork()
    let destination = preview.deletingLastPathComponent()
    try FileManager.default.removeItem(at: destination)
    try Data([0]).write(to: destination)

    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) == 0)
    #expect(FileManager.default.fileExists(atPath: original.path))
    try FileManager.default.removeItem(at: destination)

    #expect(try await storage.trimConfirmedOriginals(budget: 0, reserve: 0) > 0)
    #expect(RecordImageFile(preview)?.isPreview(.local) == true)
    #expect(!FileManager.default.fileExists(atPath: original.path))
  }

  @Test func anExistingPreviewUpdatesTheKnownSet() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await storage.protect(jpeg(), capture: capture, intent: .init())
    _ = try await storage.missingRecordPreviews(ordered: nil, excluding: [])
    let shown = try #require(
      try await storage.recordSnapshot(
        req(capture.atMs, preview: .init(capture: capture, newMealID: rid(capture.atMs)))
      ).preview)
    _ = try await storage.access { try $0.save(capture: capture, shown: shown, atMs: capture.atMs) }
    let url = try await storage.access { $0.previewURL(capture.photoID) }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try jpeg().write(to: url)
    #expect(try await storage.recordPreviewURL(photoID: capture.photoID) == url)
    #expect(try await storage.missingRecordPreviews(ordered: nil, excluding: []).isEmpty)
  }

  @Test func usageV4IsAvailableAfterV3() throws {
    let queue = try SQLiteAccountDatabase.connect()
    try SQLiteAccountDatabase.migrate(queue, through: "v3")
    try SQLiteAccountDatabase.migrate(queue)
    try queue.write { db in
      for kind in ["mealReview", "monthJump"] {
        try db.execute(
          sql: "INSERT INTO usage_events VALUES ('fixture', ?, ?, 10, NULL, NULL, 1, 10)",
          arguments: [kind, kind])
      }
    }
  }
}
