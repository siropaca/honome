import Foundation
import HONOMEAPI

/// Stage-four boundary until the generated photo request accepts a preview size.
public struct RecordPreviewReadRequest: Encodable, Sendable {
  public let owner: String
  public let epoch: String
  public let photoId: String
  public let size = 512

  public init(owner: String, epoch: String, photoId: String) {
    self.owner = owner
    self.epoch = epoch
    self.photoId = photoId
  }
}

public enum RecordPreviewReadError: Error, Sendable {
  case previewUnavailable
}

public protocol RecordPreviewReadAPI: Sendable {
  func readRecordPreview(_ input: RecordPreviewReadRequest, accessToken: String) async throws
    -> DownloadedRecordPhoto
}

/// Confines the interim preview transport to a configured origin without redirects or caches.
public struct RecordPreviewHTTPClient: RecordPreviewReadAPI {
  private let endpoint: URL
  private let build: Int
  private let channel: Distribution
  private let session: URLSession

  public init?(base: URL, build: Int, channel: Distribution) {
    guard base.scheme == "https", base.host != nil, base.user == nil, base.password == nil,
      base.query == nil, base.fragment == nil, build > 0
    else { return nil }
    self.endpoint = base.appending(path: "/v1/photos/read")
    self.build = build
    self.channel = channel
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForResource = 35
    session = URLSession(
      configuration: configuration, delegate: NoHTTPRedirects(), delegateQueue: nil)
  }

  public func readRecordPreview(_ input: RecordPreviewReadRequest, accessToken: String) async throws
    -> DownloadedRecordPhoto
  {
    var request = URLRequest(
      url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
    request.httpMethod = "POST"
    request.httpBody = try APICodec.encoder().encode(input)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("image/jpeg, application/problem+json", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("ios", forHTTPHeaderField: "X-HONOME-Platform")
    request.setValue(String(build), forHTTPHeaderField: "X-HONOME-Build")
    request.setValue(channel.rawValue, forHTTPHeaderField: "X-HONOME-Channel")
    request.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "X-Request-Id")
    let (file, reply) = try await session.download(for: request)
    defer { try? FileManager.default.removeItem(at: file) }
    guard let response = reply as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    if response.statusCode != 200 {
      let handle = try FileHandle(forReadingFrom: file)
      defer { try? handle.close() }
      throw Self.failure(response, data: try handle.read(upToCount: 65_536) ?? Data())
    }
    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard (1...(2 << 20)).contains(size) else { throw URLError(.badServerResponse) }
    return try Self.preview(response, bytes: Data(contentsOf: file), input: input)
  }

  static func preview(_ response: HTTPURLResponse, bytes: Data, input: RecordPreviewReadRequest)
    throws
    -> DownloadedRecordPhoto
  {
    guard response.statusCode == 200,
      response.value(forHTTPHeaderField: "X-HONOME-Owner") == input.owner,
      response.value(forHTTPHeaderField: "X-HONOME-Epoch") == input.epoch,
      response.value(forHTTPHeaderField: "X-HONOME-Photo-Id") == input.photoId,
      let save = response.value(forHTTPHeaderField: "X-HONOME-Save-Id"),
      response.value(forHTTPHeaderField: "X-HONOME-Preview") == "512",
      response.value(forHTTPHeaderField: "Cache-Control") == "no-store",
      response.value(forHTTPHeaderField: "Content-Type") == "image/jpeg",
      response.value(forHTTPHeaderField: "Content-Length").flatMap(Int.init) == bytes.count,
      (1...(2 << 20)).contains(bytes.count)
    else { throw URLError(.badServerResponse) }
    return .init(
      owner: input.owner, epoch: input.epoch, photoID: input.photoId, saveID: save,
      mediaType: "image/jpeg", byteCount: bytes.count, bytes: bytes)
  }

  private static func failure(_ response: HTTPURLResponse, data: Data) -> any Error {
    let status = response.statusCode
    let decoder = APICodec.decoder()
    var problem: APIProblem?
    if response.value(forHTTPHeaderField: "Content-Type")?.split(separator: ";").first
      == "application/problem+json",
      let value = try? decoder.decode(APIProblem.self, from: data),
      value.status == status, value.type == "urn:honome:error:\(value.code.rawValue)"
    {
      if status == 422 && value.code.rawValue == "preview_unavailable" {
        return RecordPreviewReadError.previewUnavailable
      }
      problem = value
    }
    return HTTPFailure(
      status: status, problem: problem,
      update: status == 403 && problem?.code == .clientTooOld
        ? try? decoder.decode(ClientTooOldProblem.self, from: data) : nil,
      syncReset: status == 409 && problem?.code == .syncReset
        ? try? decoder.decode(SyncResetProblem.self, from: data) : nil,
      retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
  }
}
