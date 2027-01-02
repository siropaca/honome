import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo with its authenticated transfer identity and declared size.
public struct DownloadedRecordPhoto: Sendable {
  public let owner: String
  public let epoch: String
  public let photoID: String
  public let saveID: String
  public let mediaType: String
  public let byteCount: Int
  public let bytes: Data
  public let previewSize: Int?

  /// Carries the response bytes and transfer headers to the local integrity check.
  public init(
    owner: String, epoch: String, photoID: String, saveID: String, mediaType: String,
    byteCount: Int, bytes: Data, previewSize: Int? = nil
  ) {
    self.owner = owner
    self.epoch = epoch
    self.photoID = photoID
    self.saveID = saveID
    self.mediaType = mediaType
    self.byteCount = byteCount
    self.bytes = bytes
    self.previewSize = previewSize
  }
}

/// The account-scoped record stream and photo retrieval.
public protocol RecordReadAPI: Sendable {
  /// Reads the current head and a page of missing originals.
  func recordsHead(_ input: RecordsHeadRequest, accessToken: String) async throws
    -> RecordsHeadResponse
  /// Reads the next page of the bounded change stream.
  func recordsChanges(
    _ input: RecordsChangesRequest, accessToken: String
  ) async throws -> RecordsChangesResponse
  /// Retrieves a live original or the requested preview for the signed-in account.
  func readRecordPhoto(
    _ input: PhotosReadRequest, accessToken: String
  ) async throws -> DownloadedRecordPhoto
}

extension HTTPClient: RecordReadAPI {
  /// Checks the account's anchor and returns its current head.
  public func recordsHead(
    _ input: RecordsHeadRequest, accessToken: String
  ) async throws -> RecordsHeadResponse {
    try await json(.recordsHead, body: input, token: accessToken)
  }

  /// Downloads one capped page of the account's changes.
  public func recordsChanges(
    _ input: RecordsChangesRequest, accessToken: String
  ) async throws -> RecordsChangesResponse {
    try await json(.recordsChanges, body: input, token: accessToken)
  }

  /// Retrieves a photo without forwarding credentials or using the shared cache.
  public func readRecordPhoto(
    _ input: PhotosReadRequest, accessToken: String
  ) async throws -> DownloadedRecordPhoto {
    // Give the server's 30-second preview deadline time to return its problem response.
    let timeout: TimeInterval? = input.size == nil ? nil : 35
    var request = try makeRequest(.photosRead, body: input, token: accessToken, timeout: timeout)
    request.setValue(
      (RecordTransferContract.mediaTypes + [APIMediaType.problem]).joined(separator: ", "),
      forHTTPHeaderField: "Accept")
    let outgoing = request
    return try await boundedRequest(.photosRead, timeout: timeout) {
      let (file, response) = try await session.download(for: outgoing)
      defer { try? FileManager.default.removeItem(at: file) }
      guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
      if http.statusCode != 200 {
        let data =
          (try? FileHandle(forReadingFrom: file).read(upToCount: RecordLimits.operationBytes))
          ?? Data()
        throw failure(http, data: data)
      }
      guard let owner = http.value(forHTTPHeaderField: APIHeader.owner), owner == input.owner,
        let epoch = http.value(forHTTPHeaderField: APIHeader.epoch), epoch == input.epoch,
        let photo = http.value(forHTTPHeaderField: APIHeader.photoId), photo == input.photoId,
        let save = http.value(forHTTPHeaderField: APIHeader.saveId),
        let type = http.value(forHTTPHeaderField: "Content-Type"),
        RecordTransferContract.mediaTypes.contains(type),
        let header = http.value(forHTTPHeaderField: "Content-Length"), let size = Int(header),
        (1...RecordLimits.photoBytes).contains(size),
        try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == size
      else { throw URLError(.badServerResponse) }
      let preview = http.value(forHTTPHeaderField: APIHeader.preview)
      let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
      if let requestedSize = input.size {
        guard http.value(forHTTPHeaderField: "Cache-Control") == "no-store",
          save.range(
            of: "^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$",
            options: .regularExpression) != nil,
          RecordPhotoPreview.matches(bytes, size: requestedSize, marker: preview, mediaType: type)
        else { throw URLError(.badServerResponse) }
      } else if preview != nil {
        throw URLError(.badServerResponse)
      }
      return .init(
        owner: owner, epoch: epoch, photoID: photo, saveID: save,
        mediaType: type, byteCount: size, bytes: bytes, previewSize: input.size)
    }
  }
}

enum RecordPhotoPreview {
  /// Rejects oversized headers before asking Image I/O to decode the JPEG.
  static func matches(_ bytes: Data, size: Int, marker: String?, mediaType: String) -> Bool {
    guard size == 512, marker == String(size), mediaType == "image/jpeg",
      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      (1...size).contains(width), (1...size).contains(height),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { return false }
    return image.width == width && image.height == height
  }
}
