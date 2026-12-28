import Foundation
import HONOMEAPI
import Testing

@testable import HONOMEAccount

struct RecordPreviewTests {
  @Test func wireRequestAndPreviewMarkerAreRequired() throws {
    let input = RecordPreviewReadRequest(owner: "fixture", epoch: "epoch", photoId: "photo")
    let data = try APICodec.encoder().encode(input)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["size"] as? Int == 512)
    let bytes = Data([1, 2, 3])
    let url = try #require(URL(string: "https://example.invalid"))
    var headers = [
      "X-HONOME-Owner": "fixture", "X-HONOME-Epoch": "epoch", "X-HONOME-Photo-Id": "photo",
      "X-HONOME-Save-Id": "save", "X-HONOME-Preview": "512",
      "Content-Type": "image/jpeg", "Content-Length": "3", "Cache-Control": "no-store",
    ]
    let response = try #require(
      HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
    #expect(
      try RecordPreviewHTTPClient.preview(response, bytes: bytes, input: input).saveID == "save")
    headers["X-HONOME-Preview"] = nil
    let original = try #require(
      HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
    #expect(throws: URLError.self) {
      try RecordPreviewHTTPClient.preview(original, bytes: bytes, input: input)
    }
  }
}
