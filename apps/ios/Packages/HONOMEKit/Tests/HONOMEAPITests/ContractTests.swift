import Foundation
import Testing

@testable import HONOMEAPI

@Suite("Generated API contract")
struct ContractTests {
  // Matches the deployed four-value reader. It has no key for the new marker.
  private struct LegacyEditFields: Decodable {
    struct Feeling: Decodable {
      enum Value: String, Decodable { case love, like, okay, notForMe }
      let value: Value?
      let answeredAt: Date
      let surface: String

      private enum CodingKeys: String, CodingKey { case value, answeredAt, surface }

      init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = try container.decode(Value?.self, forKey: .value)
        answeredAt = try container.decode(Date.self, forKey: .answeredAt)
        surface = try container.decode(String.self, forKey: .surface)
      }
    }
    let name: EditRecordBodyName?
    let memo: EditRecordBodyMemo?
    let feeling: Feeling?
  }

  @Test func legacyEditReadsNameAndMemoWithDeclinedMarker() throws {
    let edit = EditRecordBody(
      owner: UUID().uuidString.lowercased(), op: "00000000-0000-7000-8000-000000000001",
      changedAt: Date(timeIntervalSince1970: 1), itemId: "00000000-0000-7000-8000-000000000002",
      installId: UUID().uuidString.lowercased(), build: 862, offsetMin: 0,
      name: .init(value: "fixture"), memo: .init(value: " fixture memo\n"),
      feeling: .init(
        value: nil, answeredAt: Date(timeIntervalSince1970: 1), surface: "card", declined: true))
    let data = try APICodec.encoder().encode(edit)
    let old = try APICodec.decoder().decode(LegacyEditFields.self, from: data)
    #expect(old.name?.value == edit.name?.value)
    #expect(old.memo?.value == edit.memo?.value)
    let oldFeeling = try #require(old.feeling)
    #expect(oldFeeling.value == nil)
    #expect(oldFeeling.answeredAt == edit.feeling?.answeredAt)
    #expect(oldFeeling.surface == edit.feeling?.surface)
    #expect(try APICodec.decoder().decode(EditRecordBody.self, from: data) == edit)
  }

  @Test(arguments: ["true", "false", "null", "1", "\"true\"", "{}"])
  func ignoresInvalidDeclinedMarker(_ marker: String) throws {
    let decoder = APICodec.decoder()
    for value in ["\"like\"", "null"] {
      let data = Data(
        """
        {"value":\(value),"declined":\(marker),"answeredAt":"2026-12-29T01:00:00.000Z","surface":"card"}
        """.utf8)
      let answer = try decoder.decode(EditRecordBodyFeeling.self, from: data)
      #expect(answer.value == (value == "null" ? nil : .like))
      #expect(answer.declined == (value == "null" && marker == "true" ? true : nil))
    }
  }

  @Test(arguments: [
    "health", "app-status", "auth-attempts", "auth-google", "auth-refresh",
    "auth-revoke", "me", "diagnostics-reports", "problems",
    "records-head", "records-changes", "records-questions", "records-commit", "photos-prepare",
    "photos-content",
    "photos-read", "usage-events",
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

  @Test func firstArrivalFieldsKeepOmissionDistinct() throws {
    let owner = "00000000-0000-4000-8000-000000000001"
    let epoch = "00000000-0000-4000-8000-000000000002"
    let photo = "00000000-0000-7000-8000-000000000003"
    let encoder = APICodec.encoder()
    let decoder = APICodec.decoder()
    for pending: [String]? in [nil, [], [photo]] {
      let head = RecordsHeadResponse(
        owner: owner, epoch: epoch, high: 0, needPhotoIds: [photo],
        pendingPhotoIds: pending, more: false)
      let bytes = try encoder.encode(head)
      let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
      #expect((object["pendingPhotoIds"] != nil) == (pending != nil))
      #expect(try decoder.decode(RecordsHeadResponse.self, from: bytes) == head)
    }
    for first: Bool? in [nil, false, true] {
      let request = RecordsCommitRequest(
        owner: owner, epoch: epoch, recordFirst: first,
        operations: [
          .init(op: photo, kind: .save, body: "{}", digest: String(repeating: "0", count: 64))
        ])
      let bytes = try encoder.encode(request)
      let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
      #expect((object["recordFirst"] != nil) == (first != nil))
      #expect(try decoder.decode(RecordsCommitRequest.self, from: bytes) == request)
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

  /// Verifies that a future operation and extra fields cannot block the surrounding entries.
  @Test func forwardCompatibleRecordPage() throws {
    let folder = try Self.apiFolder().appending(path: "examples/records-changes.json")
    let bytes = try Data(contentsOf: folder)
    let examples = try #require(JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
    let response = try #require(examples.first?["response"])
    let page = try APICodec.decoder().decode(
      RecordsChangesResponse.self, from: JSONSerialization.data(withJSONObject: response))
    #expect(page.entries.map(\.kind) == ["futureBefore", "remove", "futureAfter"])
    #expect(page.entries.first?.body == " { \"futureField\" : [true] } ")
    #expect(page.entries.last?.seq == 3)
    let known = try #require(page.entries[1].body)
    let record = try APICodec.decoder().decode(RemoveRecordBody.self, from: Data(known.utf8))
    #expect(record.op == page.entries[1].op)
    #expect(record.owner == page.owner)
  }

  /// Confirms that changing a body enum does not affect the rest of a decoded page.
  @Test func unknownRecordBodyEnum() throws {
    let sample = Data(
      #"{"owner":"00000000-0000-4000-8000-000000000001","op":"00000000-0000-7000-8000-000000000001","kind":"roll","changedAt":"2026-12-25T10:00:00.001Z","photoId":"00000000-0000-7000-8000-000000000002","saveId":"00000000-0000-7000-8000-000000000003","installId":"00000000-0000-4000-8000-000000000001","state":"future","localId":null,"cloudId":null,"finishedAt":"2026-12-25T10:00:00.999Z"}"#
        .utf8)
    #expect(throws: DecodingError.self) {
      try APICodec.decoder().decode(RollRecordBody.self, from: sample)
    }
  }

  /// Verifies exact UTC milliseconds on both sides of a second boundary.
  @Test(arguments: [
    "1969-12-31T23:59:59.999Z", "1970-01-01T00:00:00.001Z",
    "2026-12-25T23:59:59.999Z", "2026-12-26T00:00:00.001Z",
  ])
  func wireMilliseconds(text: String) throws {
    let encoded = try JSONEncoder().encode(text)
    let date = try APICodec.decoder().decode(Date.self, from: encoded)
    #expect(try APICodec.encoder().encode(date) == encoded)
  }

  @Test(arguments: ["  fixture\n ", nil] as [String?])
  func mealMemoContract(value: String?) throws {
    let body = MealMemoRecordBody(
      owner: UUID().uuidString.lowercased(), op: "00000000-0000-7000-8000-000000000001",
      changedAt: Date(timeIntervalSince1970: 1), mealId: "00000000-0000-7000-8000-000000000002",
      installId: UUID().uuidString.lowercased(), build: 862, offsetMin: 0, memo: .init(value: value)
    )
    let encoder = APICodec.encoder()
    let data = try encoder.encode(body)
    let decoded = try APICodec.decoder().decode(MealMemoRecordBody.self, from: data)
    #expect(decoded == body)
    let encodedMemo = try #require(
      (JSONSerialization.jsonObject(with: data) as? [String: Any])?["memo"] as? [String: Any])
    if value == nil { #expect(encodedMemo["value"] is NSNull) }
    let operation = RecordsCommitRequestOperationsItem(
      op: body.op, kind: .mealMemo, body: String(decoding: data, as: UTF8.self),
      digest: String(repeating: "0", count: 64))
    #expect(
      try APICodec.decoder().decode(
        RecordsCommitRequestOperationsItem.self, from: encoder.encode(operation)) == operation)
  }

  @Test func arrangeContract() throws {
    let folder = try Self.apiFolder().appending(path: "examples/records-changes.json")
    let examples = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: folder)) as? [[String: Any]])
    let example = try #require(
      examples.first {
        $0["name"] as? String == "arrangements and pair edit keep their exact bodies"
      })
    let response = try #require(example["response"])
    let decoder = APICodec.decoder()
    let page = try decoder.decode(
      RecordsChangesResponse.self, from: JSONSerialization.data(withJSONObject: response))
    let encoder = APICodec.encoder()
    var actions: [String] = []
    var pairOp: String?
    for entry in page.entries {
      let original = try Data(#require(entry.body).utf8)
      let encoded: Data
      if entry.kind == "arrange" {
        let body = try decoder.decode(ArrangeRecordBody.self, from: original)
        switch body {
        case .split(let value): actions.append(value.action)
        case .move(let value): actions.append(value.action)
        case .merge(let value): actions.append(value.action)
        case .pair(let value):
          actions.append(value.action)
          pairOp = value.op
        case .apart(let value): actions.append(value.action)
        }
        encoded = try encoder.encode(body)
      } else {
        let edit = try decoder.decode(EditRecordBody.self, from: original)
        #expect(edit.pairOp == pairOp)
        encoded = try encoder.encode(edit)
      }
      let fields = try #require(JSONSerialization.jsonObject(with: original) as? NSDictionary)
      let result = try #require(JSONSerialization.jsonObject(with: encoded) as? NSDictionary)
      #expect(result == fields)
    }
    #expect(actions == ["split", "move", "merge", "pair", "apart"])
  }

  @Test func arrangeUsageNamesAreKnown() {
    let names: [UsageEventsRequestEventsItemName] = [
      .mealSplit, .dishMove, .mealMerge, .dishPair, .dishApart,
    ]
    #expect(
      names.map(\.rawValue) == ["mealSplit", "dishMove", "mealMerge", "dishPair", "dishApart"])
  }

  @Test func writtenSaveNameAllowsFutureForms() throws {
    let file = try Self.apiFolder().appending(path: "examples/records-changes.json")
    let examples = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    let example = try #require(
      examples.first { $0["name"] as? String == "written save and its paired place" })
    let decoder = APICodec.decoder()
    let page = try decoder.decode(
      RecordsChangesResponse.self,
      from: JSONSerialization.data(withJSONObject: try #require(example["response"])))
    let write = try #require(page.entries.first { $0.kind == "write" })
    #expect(RecordsCommitRequestOperationsItemKind(rawValue: write.kind) == .write)
    let data = try Data(#require(write.body).utf8)
    let known = try decoder.decode(WriteRecordBody.self, from: data)
    #expect(known.item.clockSource == .opened)
    #expect(known.name?.value != nil)
    #expect(
      try decoder.decode(WriteRecordBody.self, from: APICodec.encoder().encode(known)) == known)

    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    for name: Any? in [nil, NSNull(), ["value": NSNull()]] {
      fields["name"] = name
      let decoded = try decoder.decode(
        WriteRecordBody.self, from: JSONSerialization.data(withJSONObject: fields))
      #expect(decoded.name?.value == nil)
      let encoded = try APICodec.encoder().encode(decoded)
      let encodedFields = try #require(
        JSONSerialization.jsonObject(with: encoded) as? [String: Any])
      #expect(encodedFields["name"] != nil)
    }
  }

  /// Checks all known bodies independently and verifies the reset token can be sent back unchanged.
  @Test func knownRecordBodiesAndResetEpoch() throws {
    let folder = try Self.apiFolder().appending(path: "examples")
    let bytes = try Data(contentsOf: folder.appending(path: "records-changes.json"))
    let examples = try #require(JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
    let example = try #require(
      examples.first { $0["name"] as? String == "server correction and known payloads" })
    let sample = try #require(example["response"])
    let page = try APICodec.decoder().decode(
      RecordsChangesResponse.self, from: JSONSerialization.data(withJSONObject: sample))
    let types: [String: any Decodable.Type] = [
      "save": SaveRecordBody.self, "place": PlaceRecordBody.self, "locate": LocateRecordBody.self,
      "roll": RollRecordBody.self, "voidRemove": VoidRemoveRecordBody.self,
      "edit": EditRecordBody.self,
    ]
    #expect(Set(page.entries.map(\.kind)) == Set(types.keys))
    for entry in page.entries {
      let type = try #require(types[entry.kind])
      let body = try #require(entry.body)
      _ = try APICodec.decoder().decode(type, from: Data(body.utf8))
    }
    let text = "abcdef01-0000-4000-8000-000000000002"
    let reset = try APICodec.decoder().decode(
      SyncResetProblem.self, from: JSONEncoder().encode(["epoch": text]))
    let request = RecordsHeadRequest(owner: page.owner, epoch: reset.epoch, cursor: 0, anchor: nil)
    let wire = try JSONDecoder().decode(
      RecordsHeadRequest.self, from: APICodec.encoder().encode(request))
    #expect(wire.epoch == text)
  }

  @Test func selectedPhotoBodiesRoundTrip() throws {
    let file = try Self.apiFolder().appending(path: "examples/records-changes.json")
    let examples = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    let example = try #require(
      examples.first {
        $0["name"] as? String == "picked photos, paired place, attachments and pair names"
      })
    let decoder = APICodec.decoder()
    let encoder = APICodec.encoder()
    let page = try decoder.decode(
      RecordsChangesResponse.self,
      from: JSONSerialization.data(withJSONObject: try #require(example["response"])))
    for entry in page.entries {
      switch entry.kind {
      case "pick":
        let raw = try Data(#require(entry.body).utf8)
        let pick = try decoder.decode(PickRecordBody.self, from: raw)
        #expect(RecordsCommitRequestOperationsItemKind(rawValue: entry.kind) == .pick)
        #expect(pick.photo.saveId == entry.op)
        #expect(try decoder.decode(PickRecordBody.self, from: encoder.encode(pick)) == pick)
      case "attach":
        let raw = try Data(#require(entry.body).utf8)
        let attach = try decoder.decode(AttachRecordBody.self, from: raw)
        #expect(RecordsCommitRequestOperationsItemKind(rawValue: entry.kind) == .attach)
        #expect(attach.photo.saveId == entry.op)
        if attach.photo.clockSource == .unknown {
          #expect(attach.photo.at == nil)
          #expect(attach.photo.mediaType == .imagePng)
        }
        #expect(try decoder.decode(AttachRecordBody.self, from: encoder.encode(attach)) == attach)
      default: break
      }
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
        case "sync_reset": try roundTrip(SyncResetProblem.self, example)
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
      case "records-head":
        try roundTrip(RecordsHeadRequest.self, request)
        try roundTrip(RecordsHeadResponse.self, response)
      case "records-changes":
        try roundTrip(RecordsChangesRequest.self, request)
        try roundTrip(RecordsChangesResponse.self, response)
      case "records-questions":
        try roundTrip(RecordsQuestionsRequest.self, request)
        try roundTrip(RecordsQuestionsResponse.self, response)
      case "records-commit":
        try roundTrip(RecordsCommitRequest.self, request)
        try roundTrip(RecordsCommitResponse.self, response)
      case "photos-prepare":
        try roundTrip(PhotosPrepareRequest.self, request)
        try roundTrip(PhotosPrepareResponse.self, response)
      case "photos-content":
        #expect(request is NSNull)
        #expect(response is NSNull)
      case "photos-read":
        try roundTrip(PhotosReadRequest.self, request)
        #expect(response is NSNull)
      case "usage-events":
        try roundTrip(UsageEventsRequest.self, request)
        try roundTrip(UsageEventsResponse.self, response)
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
