import CryptoKit
import Foundation
import HONOMEAPI
import HONOMEDiagnostics
import HONOMEDomain

/// An allowlisted projection of the SDK's crash metadata, with integers kept at native width.
public struct CrashSample: Sendable {
  public struct Frame: Sendable {
    public let binaryUUID: UUID
    public let binaryName: String
    public let offset: UInt64
    public let architecture: String

    public init(binaryUUID: UUID, binaryName: String, offset: UInt64, architecture: String) {
      self.binaryUUID = binaryUUID
      self.binaryName = URL(fileURLWithPath: binaryName).lastPathComponent
      self.offset = offset
      self.architecture = architecture
    }
  }

  public struct Thread: Sendable {
    public let attributed: Bool
    public let frames: [Frame]

    public init(attributed: Bool, frames: [Frame]) {
      self.attributed = attributed
      self.frames = frames
    }
  }

  public let occurrence: DiagnosticOccurrence
  public let deviceModel: String
  public let osVersion: String
  public let appVersion: String
  public let appBuild: Int
  public let exceptionType: UInt64?
  public let exceptionCode: UInt64?
  public let signal: Int?
  public let terminationReason: String?
  public let threads: [Thread]

  public init(
    occurrence: DiagnosticOccurrence, deviceModel: String, osVersion: String, appVersion: String,
    appBuild: Int, exceptionType: UInt64?, exceptionCode: UInt64?, signal: Int?,
    terminationReason: String?, threads: [Thread]
  ) {
    self.occurrence = occurrence
    self.deviceModel = deviceModel
    self.osVersion = osVersion
    self.appVersion = appVersion
    self.appBuild = appBuild
    self.exceptionType = exceptionType
    self.exceptionCode = exceptionCode
    self.signal = signal
    self.terminationReason = terminationReason
    self.threads = threads
  }

  typealias Wire = DiagnosticsReportsRequestReportsItem

  func wire(crashedThreadOnly: Bool) throws -> Wire {
    func report(id: String) -> Wire {
      Wire(
        reportId: id, deviceModel: deviceModel, osVersion: osVersion, appVersion: appVersion,
        appBuild: appBuild, occurredAt: occurrence.occurredAt ?? occurrence.startedAt,
        exceptionType: exceptionType.map(String.init),
        exceptionCode: exceptionCode.map(String.init),
        signal: signal, terminationReason: terminationReason,
        threads: threads.filter { !crashedThreadOnly || $0.attributed }.map { thread in
          .init(
            attributed: thread.attributed,
            frames: thread.frames.map {
              .init(
                binaryUUID: $0.binaryUUID, binaryName: $0.binaryName, offset: String($0.offset),
                architecture: $0.architecture)
            })
        })
    }
    let data = try APICodec.encoder().encode(report(id: ""))
    guard var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw AccountOperationError.invalidResponse
    }
    fields.removeValue(forKey: "reportId")
    let canonical = try JSONSerialization.data(
      withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
    let digest = SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined()
    return report(id: digest)
  }
}

public protocol CrashReportReader: Sendable {
  func crash(from data: Data) throws -> CrashSample?
}

struct CrashBatch {
  var reports: [CrashSample.Wire] = []
  var files: [String: [URL]] = [:]

  mutating func append(_ report: CrashSample.Wire, file: URL) throws -> Bool {
    if files[report.reportId] != nil {
      files[report.reportId, default: []].append(file)
      return true
    }
    guard reports.count < DiagnosticLimits.reportsPerRequest,
      try Self.fits(reports + [report])
    else { return false }
    reports.append(report)
    files[report.reportId] = [file]
    return true
  }

  static func fits(_ reports: [CrashSample.Wire]) throws -> Bool {
    try APICodec.encoder().encode(DiagnosticsReportsRequest(reports: reports)).count
      <= DiagnosticLimits.bytesPerRequest
  }
}

extension SessionManager {
  /// Keeps unowned, oversized and unsent files in the existing bounded report store.
  public func sendCrashReports(from store: DiagnosticStore, reader: any CrashReportReader) async {
    guard let api, let ticket = sessionTicket, let database, !sendingDiagnostics,
      diagnosticsRetryAt.map({ $0 <= clock.now() }) ?? true
    else { return }
    sendingDiagnostics = true
    defer { sendingDiagnostics = false }
    do {
      let periods = try database.signInPeriods()
      let earliest = try database.diagnosticHistoryStart()
      var batch = CrashBatch()
      for report in try store.reports().reversed() where report.kind == "crash" {
        guard let data = try? Data(contentsOf: report.file),
          let crash = try? reader.crash(from: data),
          (crash.occurrence.occurredAt ?? crash.occurrence.startedAt) >= earliest,
          diagnosticOwner(periods: periods, occurrence: crash.occurrence) == ticket.accountId
        else { continue }
        var body = try crash.wire(crashedThreadOnly: false)
        if try !CrashBatch.fits([body]) {
          guard crash.threads.contains(where: { $0.attributed && !$0.frames.isEmpty }) else {
            continue
          }
          body = try crash.wire(crashedThreadOnly: true)
          guard try CrashBatch.fits([body]) else { continue }
        }
        if try !batch.append(body, file: report.file) {
          try await send(batch, ticket: ticket, api: api)
          batch = CrashBatch()
          _ = try batch.append(body, file: report.file)
        }
      }
      if !batch.reports.isEmpty { try await send(batch, ticket: ticket, api: api) }
    } catch {
      if sessionTicket == ticket { diagnosticsRetryAt = retryDate(error) }
    }
  }

  private func send(_ batch: CrashBatch, ticket: SessionTicket, api: any AccountAPI) async throws {
    do {
      try await send(batch.reports, files: batch.files, ticket: ticket, api: api)
    } catch let failure as HTTPFailure where failure.status == 400 || failure.status == 413 {
      guard batch.reports.count > 1 else { return }
      for report in batch.reports {
        do {
          try await send([report], files: batch.files, ticket: ticket, api: api)
        } catch let failure as HTTPFailure where failure.status == 400 || failure.status == 413 {
          continue
        }
      }
    }
  }

  private func send(
    _ reports: [CrashSample.Wire], files: [String: [URL]], ticket: SessionTicket,
    api: any AccountAPI
  ) async throws {
    let request = DiagnosticsReportsRequest(reports: reports)
    let reply = try await authorized(ticket: ticket) {
      try await api.sendDiagnostics(request, accessToken: $0)
    }
    guard ticket == sessionTicket else { throw AccountOperationError.stale }
    let confirmed = Set(reply.accepted + reply.rejected + reply.duplicate)
    for report in reports where confirmed.contains(report.reportId) {
      for file in files[report.reportId] ?? [] {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {
          continue
        }
      }
    }
  }
}
