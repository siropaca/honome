import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import HONOMEAPI

private final class PhotoReply: URLProtocol, @unchecked Sendable {
  static let owner = UUID().uuidString.lowercased()
  static let epoch = UUID().uuidString.lowercased()
  static let photo = "00000000-0000-7000-8000-000000000001"
  static let save = "00000000-0000-7000-8000-000000000002"

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    do {
      let url = try #require(request.url)
      let variant = url.pathComponents[1]
      #expect(request.httpMethod == "POST")
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
      let input = try JSONDecoder().decode(PhotosReadRequest.self, from: requestBody())
      let original = variant == "original" || variant == "previewForOriginal"
      #expect(input.size == (original ? nil : 512))
      let bytes = try RecordPhotoPreviewTests.image(width: 512, type: .jpeg)
      var fields = [
        "X-HONOME-Owner": Self.owner, "X-HONOME-Epoch": Self.epoch,
        "X-HONOME-Photo-Id": Self.photo, "X-HONOME-Save-Id": Self.save,
        "Content-Type": "image/jpeg", "Content-Length": String(bytes.count),
        "Cache-Control": "no-store", "X-HONOME-Preview": "512",
      ]
      if variant == "original" { fields.removeValue(forKey: "X-HONOME-Preview") }
      if variant == "badLength" { fields["Content-Length"] = String(bytes.count + 1) }
      if let badHeader = [
        "badOwner": "X-HONOME-Owner", "badEpoch": "X-HONOME-Epoch",
        "badPhoto": "X-HONOME-Photo-Id", "badSave": "X-HONOME-Save-Id",
        "badMarker": "X-HONOME-Preview", "badType": "Content-Type",
        "badCache": "Cache-Control",
      ][variant] {
        fields[badHeader] = "unexpected"
      }
      let response = try #require(
        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: fields))
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: bytes)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}

  private func requestBody() throws -> Data {
    if let body = request.httpBody { return body }
    let stream = try #require(request.httpBodyStream)
    stream.open()
    defer { stream.close() }
    var bytes = [UInt8](repeating: 0, count: 1024)
    var body = Data()
    while true {
      let count = stream.read(&bytes, maxLength: bytes.count)
      if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
      if count == 0 { return body }
      body.append(contentsOf: bytes.prefix(count))
    }
  }
}

@Suite("Record photo preview")
struct RecordPhotoPreviewTests {
  @Test func previewRequestSizeIsOptional() throws {
    let original = PhotosReadRequest(owner: "owner", epoch: "epoch", photoId: "photo")
    let preview = PhotosReadRequest(owner: "owner", epoch: "epoch", photoId: "photo", size: 512)
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    #expect(try decoder.decode(PhotosReadRequest.self, from: encoder.encode(original)).size == nil)
    #expect(try decoder.decode(PhotosReadRequest.self, from: encoder.encode(preview)).size == 512)
  }

  @Test func requiresBoundedJPEGPixelsAndTheRequestedRepresentation() throws {
    let jpeg = try Self.image(width: 512, type: .jpeg)
    let tooWide = try Self.image(width: 513, type: .jpeg)
    let png = try Self.image(width: 2, type: .png)
    #expect(RecordPhotoPreview.matches(jpeg, size: 512, marker: "512", mediaType: "image/jpeg"))
    #expect(!RecordPhotoPreview.matches(tooWide, size: 512, marker: "512", mediaType: "image/jpeg"))
    #expect(!RecordPhotoPreview.matches(png, size: 512, marker: "512", mediaType: "image/jpeg"))
    #expect(
      !RecordPhotoPreview.matches(Data([0]), size: 512, marker: "512", mediaType: "image/jpeg"))
    #expect(!RecordPhotoPreview.matches(jpeg, size: 512, marker: nil, mediaType: "image/jpeg"))
    #expect(!RecordPhotoPreview.matches(jpeg, size: 512, marker: "512", mediaType: "image/heic"))
  }

  @Test(arguments: ["preview", "original"])
  func downloadsRequestedRepresentation(_ variant: String) async throws {
    let size = variant == "preview" ? 512 : nil
    let result = try await read(variant, size: size)
    #expect(result.owner == PhotoReply.owner)
    #expect(result.epoch == PhotoReply.epoch)
    #expect(result.photoID == PhotoReply.photo)
    #expect(result.saveID == PhotoReply.save)
    #expect(result.byteCount == result.bytes.count)
    #expect(result.previewSize == size)
  }

  @Test(arguments: [
    "badOwner", "badEpoch", "badPhoto", "badSave", "badLength", "badMarker", "badType", "badCache",
    "previewForOriginal",
  ])
  func refusesMismatchedDownloadHeaders(_ variant: String) async throws {
    do {
      _ = try await read(variant, size: variant == "previewForOriginal" ? nil : 512)
      Issue.record("Expected a bad response")
    } catch let error as URLError {
      #expect(error.code == .badServerResponse)
    }
  }

  private func read(_ variant: String, size: Int?) async throws -> DownloadedRecordPhoto {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [PhotoReply.self]
    let base = try #require(URL(string: "https://fixture.invalid/\(variant)"))
    let api = try #require(
      HTTPClient(base: base, build: 478, channel: .direct, configuration: config))
    return try await api.readRecordPhoto(
      .init(
        owner: PhotoReply.owner, epoch: PhotoReply.epoch, photoId: PhotoReply.photo, size: size),
      accessToken: "fixture")
  }

  fileprivate static func image(width: Int, type: UTType) throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(context.makeImage())
    let bytes = NSMutableData()
    let output = try #require(
      CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(output, image, nil)
    #expect(CGImageDestinationFinalize(output))
    return bytes as Data
  }
}
