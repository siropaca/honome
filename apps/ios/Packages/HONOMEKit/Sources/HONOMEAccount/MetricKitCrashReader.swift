#if os(iOS)
  import Foundation
  import HONOMEDomain
  import MetricKit

  public struct MetricKitCrashReader: CrashReportReader {
    public init() {}

    public func crash(from data: Data) throws -> CrashSample? {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      let report = try decoder.decode(DiagnosticReport.self, from: data)
      guard case .crash(let crash) = report.result,
        let build = Int(report.environment.applicationBuildVersion), build > 0
      else { return nil }
      let tree = crash.callStackTree
      let environment = report.environment
      func frames(_ thread: CallStackThread) -> [CrashSample.Frame] {
        var result: [CrashSample.Frame] = []
        var pending = Array(thread.rootFrames.reversed())
        while let frame = pending.popLast() {
          if let uuid = frame.binaryUUID, let name = frame.binaryName(from: tree),
            let offset = frame.offsetIntoBinaryTextSegment
          {
            result.append(
              .init(
                binaryUUID: uuid, binaryName: name, offset: offset,
                architecture: environment.platformArchitecture))
          }
          pending.append(contentsOf: frame.subFrames.reversed())
        }
        return result
      }
      let reason = crash.terminationReason?.rawValue
        .firstMatch(of: /^Namespace [A-Z0-9_]+, Code (0x[0-9a-fA-F]+|[0-9]+)(?=$|[ ,])/)
        .map { String($0.output.0) }
      return CrashSample(
        occurrence: .init(
          occurredAt: nil, startedAt: report.timeRange.start, endedAt: report.timeRange.end),
        deviceModel: environment.deviceType, osVersion: environment.osVersion.number,
        appVersion: environment.applicationVersion, appBuild: build,
        exceptionType: crash.exceptionType.flatMap { UInt64(exactly: $0) },
        exceptionCode: crash.exceptionCode, signal: crash.signal.flatMap { $0 >= 0 ? $0 : nil },
        terminationReason: reason,
        threads: tree.callStackThreads.map { thread in
          .init(attributed: thread.threadAttributed == true, frames: frames(thread))
        })
    }
  }
#endif
