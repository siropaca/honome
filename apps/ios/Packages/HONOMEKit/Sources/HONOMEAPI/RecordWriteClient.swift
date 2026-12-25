import Foundation

/// Distinguishes the ordinary record path from optional verification before eviction.
public enum PhotoPreparePurpose: Sendable {
  case record, retention
}

/// The authenticated record transport, including original reservation and commit.
public protocol RecordWriteAPI: RecordReadAPI {
  /// Reserves an original or verifies that it already exists.
  func prepareRecordPhoto(
    _ input: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose
  ) async throws -> PhotosPrepareResponse
  /// Uploads an unchanged original file to the same API origin.
  func putRecordPhoto(
    _ input: PhotosPrepareRequest, file: URL, accessToken: String,
    onProgress: (@Sendable () -> Void)?
  ) async throws
  /// Sends one operation or a primary operation and its paired place.
  func commitRecords(_ input: RecordsCommitRequest, accessToken: String) async throws
    -> RecordsCommitResponse
}

extension HTTPClient: RecordWriteAPI {
  /// Reserves the same save or allows the optional retention probe to wait for a full reread.
  public func prepareRecordPhoto(
    _ input: PhotosPrepareRequest, accessToken: String, purpose: PhotoPreparePurpose = .record
  ) async throws -> PhotosPrepareResponse {
    let timeout: TimeInterval? = purpose == .retention ? 255 : nil
    return try await json(.photosPrepare, body: input, token: accessToken, timeout: timeout)
  }

  /// Uses a file PUT and accepts both a newly created original and an existing one.
  public func putRecordPhoto(
    _ input: PhotosPrepareRequest, file: URL, accessToken: String,
    onProgress: (@Sendable () -> Void)? = nil
  ) async throws {
    // The peer can still be draining buffered bytes after the last local progress report.
    let idle = min(30, session.configuration.timeoutIntervalForRequest)
    let buffered = Double(min(max(0, input.byteCount), 4_000_000)) / 16_000
    var request = try makeRequest(.photosContent, token: accessToken, timeout: idle + buffered)
    request.setValue(input.owner, forHTTPHeaderField: APIHeader.owner)
    request.setValue(input.epoch, forHTTPHeaderField: APIHeader.epoch)
    request.setValue(input.photoId, forHTTPHeaderField: APIHeader.photoId)
    request.setValue(input.saveId, forHTTPHeaderField: APIHeader.saveId)
    request.setValue(input.mediaType.rawValue, forHTTPHeaderField: "Content-Type")
    request.setValue(String(input.byteCount), forHTTPHeaderField: "Content-Length")
    let outgoing = request
    let (data, response) = try await boundedRequest(.photosContent) {
      try await session.upload(
        for: outgoing, fromFile: file, delegate: NoHTTPRedirects(uploadProgress: onProgress))
    }
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    guard
      [APIRoute.photosContent.request.status, RecordTransferContract.alreadyPresentStatus].contains(
        http.statusCode)
    else { throw failure(http, data: data) }
    guard data.isEmpty else { throw URLError(.badServerResponse) }
  }

  /// Sends the exact operation strings and decodes their ordered receipts.
  public func commitRecords(
    _ input: RecordsCommitRequest, accessToken: String
  ) async throws -> RecordsCommitResponse {
    try await json(.recordsCommit, body: input, token: accessToken)
  }
}
