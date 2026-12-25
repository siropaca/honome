import Foundation
import HONOMEAPI
import HONOMEDiagnostics
import HONOMEDomain
import Synchronization
import Testing

@testable import HONOMEAccount

private func sampleCrash(
  at: Date = testNow, name: String = "HONOME", frameCount: Int = 1
) -> CrashSample {
  let frame = CrashSample.Frame(
    binaryUUID: testSessionA, binaryName: name, offset: .max, architecture: "arm64")
  return CrashSample(
    occurrence: .init(occurredAt: at, startedAt: at, endedAt: at), deviceModel: "iPhone17,1",
    osVersion: "27.3", appVersion: "0.1", appBuild: 478, exceptionType: 1, exceptionCode: .max,
    signal: 5, terminationReason: nil,
    threads: [
      .init(attributed: false, frames: Array(repeating: frame, count: frameCount)),
      .init(attributed: true, frames: [frame]),
    ])
}

private struct SampleReader: CrashReportReader {
  func crash(from data: Data) -> CrashSample? {
    let at =
      String(decoding: data, as: UTF8.self) == "old"
      ? testNow.addingTimeInterval(-1) : testNow
    let text = String(decoding: data, as: UTF8.self)
    let name = ["old", "current"].contains(text) ? "HONOME" : text
    return sampleCrash(at: at, name: name)
  }
}

@Suite("Crash reports")
struct CrashReportsTests {
  @Test func allowlistAndUInt64Fields() throws {
    let report = try sampleCrash(name: "/example/private/HONOME").wire(crashedThreadOnly: false)
    let encoded = try APICodec.encoder().encode(report)
    let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(
      Set(json.keys) == [
        "reportId", "kind", "deviceModel", "osVersion", "appVersion", "appBuild", "occurredAt",
        "exceptionType", "exceptionCode", "signal", "terminationReason", "threads",
      ])
    #expect(report.exceptionCode == "18446744073709551615")
    #expect(report.threads.first?.frames.first?.offset == report.exceptionCode)
    #expect(report.threads.first?.frames.first?.binaryName == "HONOME")
    #expect(report.reportId.count == 64)
    #expect(try sampleCrash().wire(crashedThreadOnly: false).reportId == report.reportId)
  }

  /// Crash projection strips a synthetic private path and admits only frame metadata.
  @Test func crashOutputExcludesRecordFields() throws {
    let needles = [
      "fixture-photo", "fixture-coordinate", "fixture-shop", "fixture-region", "fixture-item",
    ]
    let name = "https://example.invalid/" + needles.joined(separator: "/") + "/HONOME"
    let bytes = try APICodec.encoder().encode(
      sampleCrash(name: name).wire(crashedThreadOnly: false))
    let wire = String(decoding: bytes, as: UTF8.self)
    for value in needles + ["example.invalid", "https://"] { #expect(!wire.contains(value)) }
    let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    let threads = try #require(object["threads"] as? [[String: Any]])
    for thread in threads {
      #expect(Set(thread.keys) == ["attributed", "frames"])
      let frames = try #require(thread["frames"] as? [[String: Any]])
      for frame in frames {
        #expect(Set(frame.keys) == ["binaryUUID", "binaryName", "offset", "architecture"])
      }
    }
  }

  @Test func onlyCrashThreadMayFitAndBatchesHaveBothLimits() throws {
    let large = sampleCrash(frameCount: 5_000)
    #expect(try !CrashBatch.fits([large.wire(crashedThreadOnly: false)]))
    let reduced = try large.wire(crashedThreadOnly: true)
    #expect(try CrashBatch.fits([reduced]))
    #expect(reduced.threads.map(\.attributed) == [true])
    #expect(reduced.threads.first?.frames.count == 1)
    #expect(reduced.reportId != (try large.wire(crashedThreadOnly: false)).reportId)
    let medium = sampleCrash(frameCount: 2_000)
    #expect(try CrashBatch.fits([medium.wire(crashedThreadOnly: false)]))
    #expect(
      try !CrashBatch.fits([
        medium.wire(crashedThreadOnly: false), medium.wire(crashedThreadOnly: false),
      ]))
    var batch = CrashBatch()
    for index in 0..<10 {
      #expect(
        try batch.append(
          sampleCrash(name: "Binary\(index)").wire(crashedThreadOnly: false),
          file: URL(filePath: "sample\(index).json")))
    }
    #expect(
      try !batch.append(
        sampleCrash().wire(crashedThreadOnly: false), file: URL(filePath: "overflow.json")))
  }

  @Test(arguments: [false, true])
  func sendsOwnedCrashesAndKeepsOtherFiles(success: Bool) async throws {
    let sent = Mutex<[DiagnosticsReportsRequest]>([])
    var api = StubAPI()
    api.onDiagnostics = { request, _ in
      sent.withLock { $0.append(request) }
      if !success { throw URLError(.notConnectedToInternet) }
      return .init(accepted: [], duplicate: request.reports.map(\.reportId), rejected: [])
    }
    let (app, _) = try await liveManager(api: api)
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DiagnosticStore(folder: folder)
    try store.save(Data("old".utf8), kind: "crash", occurredAt: testNow.addingTimeInterval(-1))
    try store.save(Data("current".utf8), kind: "hang", occurredAt: testNow)
    try store.save(Data("current".utf8), kind: "crash", occurredAt: testNow)
    await app.sendCrashReports(from: store, reader: SampleReader())
    #expect(sent.withLock { $0.first?.reports.count } == 2)
    #expect(try store.reports().count == (success ? 1 : 3))
  }

  @Test(arguments: [400, 413])
  func batchRejectionDoesNotBlockLaterReports(status: Int) async throws {
    let batches = Mutex<[[String]]>([])
    let refusedId = Mutex<String?>(nil)
    var api = StubAPI()
    api.onDiagnostics = { request, _ in
      let names = request.reports.compactMap { $0.threads.first?.frames.first?.binaryName }
      batches.withLock { $0.append(names) }
      if let refused = request.reports.first(where: {
        $0.threads.first?.frames.first?.binaryName == "refused"
      }) {
        refusedId.withLock { $0 = refused.reportId }
        throw HTTPFailure(status: status, problem: nil)
      }
      // An ID outside this request cannot authorize the removal of another report.
      let rejected = request.reports.count == 1 ? refusedId.withLock { $0 }.map { [$0] } ?? [] : []
      return .init(accepted: request.reports.map(\.reportId), duplicate: [], rejected: rejected)
    }
    let (app, _) = try await liveManager(api: api)
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DiagnosticStore(folder: folder)
    try store.save(Data("refused".utf8), kind: "crash", occurredAt: testNow)
    for index in 1...12 {
      try store.save(
        Data("good-\(index)".utf8), kind: "crash",
        occurredAt: testNow.addingTimeInterval(Double(index)))
    }
    await app.sendCrashReports(from: store, reader: SampleReader())
    let requests = batches.withLock { $0 }
    #expect(requests.first?.count == 10)
    #expect(requests.contains(["refused"]))
    #expect(requests.last?.count == 3)
    let remaining = try #require(try store.reports().first)
    #expect(try store.reports().count == 1)
    #expect(try Data(contentsOf: remaining.file) == Data("refused".utf8))
  }

  @Test func accountIdMakesStoreKitPurchaseOption() throws {
    let ticket = savedSession().account.ticket
    _ = try #require(ticket.appAccountToken())
    #expect(
      SessionTicket(accountId: "invalid", sessionId: ticket.sessionId, generation: 1)
        .appAccountToken() == nil)
  }
}
