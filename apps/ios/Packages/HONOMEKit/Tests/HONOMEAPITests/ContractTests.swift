import Foundation
import Testing

@testable import HONOMEAPI

@Suite("Generated API contract")
struct ContractTests {
  @Test(arguments: [
    "health", "app-status", "auth-attempts", "auth-google", "auth-refresh",
    "auth-revoke", "me", "diagnostics-reports", "problems",
  ])
  func examples(route: String) throws {
    let folder = try Self.apiFolder().appending(path: "examples")
    try Self.readExamples(route: route, from: folder)
  }

  @Test func releasedExamples() throws {
    let released = try Self.apiFolder().appending(path: "released")
    let builds = try FileManager.default.contentsOfDirectory(atPath: released.path)
    for build in builds where build != ".gitkeep" {
      _ = try #require(Int(build))
      let folder = released.appending(path: build).appending(path: "examples")
      let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      #expect(!files.isEmpty)
      for file in files where file.hasSuffix(".json") {
        try Self.readExamples(route: String(file.dropLast(5)), from: folder)
      }
    }
  }

  @Test func requiredNullAndUnknownEnum() throws {
    let decoder = APICodec.decoder()
    let value = try decoder.decode(
      AppStatusResponse.self,
      from: Data(#"{"client":"future","minBuild":1,"updateUrl":null,"new":true}"#.utf8))
    #expect(value.client == .unknown("future"))
    let encoded = try APICodec.encoder().encode(value)
    #expect(String(decoding: encoded, as: UTF8.self).contains(#""updateUrl":null"#))
    #expect(throws: DecodingError.self) {
      try decoder.decode(AppStatusResponse.self, from: Data(#"{"client":"ok","minBuild":1}"#.utf8))
    }
  }

  private static func apiFolder() throws -> URL {
    var folder = URL(filePath: #filePath).deletingLastPathComponent()
    while folder.path != "/" {
      if FileManager.default.fileExists(atPath: folder.appending(path: "pnpm-workspace.yaml").path)
      {
        return folder.appending(path: "packages/api")
      }
      folder = folder.deletingLastPathComponent()
    }
    throw CocoaError(.fileNoSuchFile)
  }

  private static func readExamples(route: String, from folder: URL) throws {
    let data = try Data(contentsOf: folder.appending(path: "\(route).json"))
    let examples = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    #expect(!examples.isEmpty)
    for example in examples {
      if route == "problems" {
        try roundTrip(APIProblem.self, example)
        switch example["code"] as? String {
        case "client_too_old": try roundTrip(ClientTooOldProblem.self, example)
        case "other_account": try roundTrip(OtherAccountProblem.self, example)
        default: break
        }
        continue
      }
      let request = try #require(example["request"])
      let response = try #require(example["response"])
      switch route {
      case "health": try roundTrip(HealthResponse.self, response)
      case "app-status": try roundTrip(AppStatusResponse.self, response)
      case "auth-attempts":
        try roundTrip(AttemptRequest.self, request)
        try roundTrip(AuthAttemptsResponse.self, response)
      case "auth-google":
        try roundTrip(AuthGoogleRequest.self, request)
        try roundTrip(AuthGoogleResponse.self, response)
      case "auth-refresh":
        try roundTrip(AuthRefreshRequest.self, request)
        try roundTrip(AuthRefreshResponse.self, response)
      case "auth-revoke":
        try roundTrip(AuthRevokeRequest.self, request)
        #expect(response is NSNull)
      case "me": try roundTrip(MeResponse.self, response)
      case "diagnostics-reports":
        try roundTrip(DiagnosticsReportsRequest.self, request)
        try roundTrip(DiagnosticsReportsResponse.self, response)
      default: Issue.record("Generated reader missing for \(route)")
      }
    }
  }

  private static func roundTrip<T: Codable & Equatable>(_ type: T.Type, _ value: Any) throws {
    let bytes = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
    let decoder = APICodec.decoder()
    let object = try decoder.decode(type, from: bytes)
    #expect(try decoder.decode(type, from: APICodec.encoder().encode(object)) == object)
  }
}
