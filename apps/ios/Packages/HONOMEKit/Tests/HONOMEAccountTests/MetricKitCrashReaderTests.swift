#if os(iOS)
  import Foundation
  import HONOMEAPI
  import Testing

  @testable import HONOMEAccount

  @Suite("MetricKit crash reader")
  struct MetricKitCrashReaderTests {
    @Test(
      arguments: [
        ("Namespace SIGNAL, Code 0xb example private detail", "Namespace SIGNAL, Code 0xb"),
        ("Namespace CODESIGNING, Code 2, private detail", "Namespace CODESIGNING, Code 2"),
        ("Namespace SIGNAL, Code 0xg private detail", nil),
        ("free-form private detail", nil),
      ] as [(String, String?)])
    func projectsCrashFields(reason: String, expected: String?) throws {
      let data = Data(
        """
        {
          "timeRange": {"begin":"2026-12-21T00:00:00Z", "end":"2026-12-21T00:00:10Z"},
          "environment": {
            "regionFormat":"private-region",
            "osVersion":{"platform":"iOS","number":"27.3","buildNumber":"example"},
            "deviceType":"iPhone17,1",
            "platformArchitecture":"arm64",
            "lowPowerModeEnabled":true,
            "isTestFlightApp":false,
            "applicationVersion":"0.1",
            "applicationBuildVersion":"478",
            "pid":123,
            "bundleIdentifier":"com.example.private",
            "signpostData":[],
            "states":[]
          },
          "crashDiagnostic": {
            "terminationReason":"\(reason)",
            "virtualMemoryRegionInfo":"private-memory-detail",
            "exceptionType":1,
            "exceptionCode":18446744073709551615,
            "signal":5,
            "callStackTree":{
              "callStackPerThread":true,
              "callStackThreads":[
                {
                  "threadAttributed":false,
                  "rootFrames":[{"binaryUUID":"00000000-0000-4000-8000-000000000001",
                    "address":100, "offsetIntoBinaryTextSegment":21, "subFrames":[]}]
                },
                {
                  "threadAttributed":true,
                  "rootFrames":[{"address":99,"subFrames":[
                    {"binaryUUID":"00000000-0000-4000-8000-000000000001",
                      "address":101, "offsetIntoBinaryTextSegment":18446744073709551615, "subFrames":[]}
                  ]}]
                }
              ],
              "binaryInfo":[
                {"uuid":"00000000-0000-4000-8000-000000000001","name":"/example/private/HONOME"}
              ]
            }
          }
        }
        """.utf8)
      let sample = try #require(try MetricKitCrashReader().crash(from: data))
      let report = try sample.wire(crashedThreadOnly: false)
      #expect(report.terminationReason == expected)
      #expect(report.exceptionCode == "18446744073709551615")
      #expect(report.threads.map(\.attributed) == [false, true])
      #expect(report.threads.map { $0.frames.map(\.offset) } == [["21"], ["18446744073709551615"]])
      #expect(report.threads[1].frames.first?.binaryName == "HONOME")
      let wire = String(decoding: try APICodec.encoder().encode(report), as: UTF8.self)
      #expect(!wire.contains("private"))
      #expect(!wire.contains("\"address\""))
      #expect(!wire.contains("\"pid\""))
    }
  }
#endif
