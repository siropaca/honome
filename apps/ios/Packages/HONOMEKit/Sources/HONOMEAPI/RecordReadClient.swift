import Foundation

/// An original with its authenticated transfer identity and declared size.
public struct DownloadedRecordPhoto: Sendable {
  public let owner: String
  public let epoch: String
  public let photoID: String
  public let saveID: String
  public let mediaType: String
  public let byteCount: Int
  public let bytes: Data

  /// Carries the response bytes and transfer headers to the local integrity check.
  public init(
    owner: String, epoch: String, photoID: String, saveID: String, mediaType: String,
    byteCount: Int, bytes: Data
  ) {
    self.owner = owner
    self.epoch = epoch
    self.photoID = photoID
    self.saveID = saveID
    self.mediaType = mediaType
    self.byteCount = byteCount
    self.bytes = bytes
  }
}

/// The account-scoped record stream and original retrieval.
public protocol RecordReadAPI: Sendable {
  /// Reads the current head and a page of missing originals.
  func recordsHead(_ input: RecordsHeadRequest, accessToken: String) async throws
    -> RecordsHeadResponse
  /// Reads the next page of the bounded change stream.
  func recordsChanges(
    _ input: RecordsChangesRequest, accessToken: String
  ) async throws -> RecordsChangesResponse
  /// Retrieves a live original for the signed-in account.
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

  /// Retrieves the original without forwarding credentials or using the shared cache.
  public func readRecordPhoto(
    _ input: PhotosReadRequest, accessToken: String
  ) async throws -> DownloadedRecordPhoto {
    var request = try makeRequest(.photosRead, body: input, token: accessToken)
    request.setValue(
      "image/heic, image/jpeg, \(APIMediaType.problem)", forHTTPHeaderField: "Accept")
    let outgoing = request
    return try await boundedRequest(.photosRead) {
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
      return .init(
        owner: owner, epoch: epoch, photoID: photo, saveID: save,
        mediaType: type, byteCount: size, bytes: try Data(contentsOf: file, options: .mappedIfSafe))
    }
  }
}
