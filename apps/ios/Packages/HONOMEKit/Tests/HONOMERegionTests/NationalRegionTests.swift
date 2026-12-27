import Darwin
import Foundation
import Testing

@testable import HONOMERegion

struct NationalRegionTests {
  private static let folder = ProcessInfo.processInfo.environment["HONOME_REGION_TEST_DIR"]

  /// Compares the two dictionaries at identical positions and measures the shipping reader.
  @Test(.enabled(if: folder != nil))
  func nationalDictionary() throws {
    let directory = URL(fileURLWithPath: try #require(Self.folder), isDirectory: true)
    let shipping = directory.appending(path: "simplified.hnr").resolvingSymlinksInPath()
    let reference = directory.appending(path: "original.hnr")
    let samples = directory.appending(path: "samples.tsv")
    let size = try #require(shipping.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    #expect(size <= 110_000_000)
    let initialRSS = highWaterBytes()
    #expect(initialRSS > 0)
    let candidate = try #require(RegionDictionary(contentsOf: shipping))
    let points = try readPoints(samples)

    // Lookups include the first visit to each block. Keep the reference map out of these measurements.
    var timings: [Double] = []
    let lookup = points.map { point in
      let start = DispatchTime.now().uptimeNanoseconds
      let match = candidate.region(
        latitude: point.lat, longitude: point.lon, horizontalAccuracy: 10)
      timings.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
      return match
    }
    let peak = highWaterBytes()
    #expect(peak >= initialRSS)
    let p95 = percentile95(timings)
    #expect(p95 <= 50)

    let coldTimings = try stride(from: 0, to: points.count, by: 1_200).map { index in
      let point = points[index]
      let start = DispatchTime.now().uptimeNanoseconds
      let reopened = try #require(RegionDictionary(contentsOf: shipping))
      _ = reopened.region(latitude: point.lat, longitude: point.lon, horizontalAccuracy: 10)
      return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
    #expect(coldTimings.count == 47)
    let firstLookupP95 = percentile95(coldTimings)
    #expect(firstLookupP95 <= 50)

    let original = try #require(RegionDictionary(contentsOf: reference))
    var changes = 0
    var wrongNames = 0
    var movedBorders = 0
    var names = 0
    for (point, result) in zip(points, lookup) {
      let baseline = original.region(
        latitude: point.lat, longitude: point.lon, horizontalAccuracy: 10)
      if result != baseline { changes += 1 }
      if result != nil { names += 1 }
      if let result, let baseline, !compatible(result, baseline) {
        // Simplification moves a border by up to four metres, which can put it past the centre.
        if result.municipalityCode != baseline.municipalityCode,
          nearby(point).contains(where: {
            original.region(latitude: $0.lat, longitude: $0.lon, horizontalAccuracy: 10)
              .map { compatible(result, $0) } ?? false
          })
        {
          movedBorders += 1
        } else {
          wrongNames += 1
        }
      }
    }

    let kyoto = try #require(
      candidate.region(latitude: 35.0214, longitude: 135.7556, horizontalAccuracy: 10))
    #expect(kyoto.label == "藪之内町")
    #expect(kyoto.originalName == "滋野藪之内町")
    #expect(kyoto.dictionaryVersion == "3")
    let hamamatsu = try #require(
      candidate.region(
        latitude: 34.711085, longitude: 137.726132, horizontalAccuracy: 10, reduced: true))
    #expect(hamamatsu.areaCode == "22138")
    #expect(hamamatsu.label == "浜松市中央区")
    #expect(hamamatsu.originalName == "浜松市中区")

    #expect(
      candidate.region(
        latitude: 34.791664, longitude: 137.783231, horizontalAccuracy: 10, reduced: true)?
        .label == "浜松市浜名区")
    #expect(
      candidate.region(
        latitude: 34.872645, longitude: 137.81625, horizontalAccuracy: 10, reduced: true)?
        .label == "浜松市天竜区")

    let aomori = try #require(
      candidate.region(latitude: 40.8246, longitude: 140.7400, horizontalAccuracy: 10))
    #expect(aomori.label == "長島1丁目")
    #expect(aomori.originalName == "長島一丁目")

    // The historical Census shapes contain current ABR points from several official towns.
    #expect(
      candidate.region(latitude: 34.225861, longitude: 135.167544, horizontalAccuracy: 10)?.label
        == "和歌山市")
    #expect(
      candidate.region(latitude: 34.066004, longitude: 134.559267, horizontalAccuracy: 10)?.label
        == "徳島市")

    #expect(names > 0)
    #expect(wrongNames == 0)
    print(
      "Regions: \(points.count) queries, \(names) named, \(changes) output changes, "
        + "\(wrongNames) conflicting names, \(movedBorders) on a moved municipal border, p95 \(p95) ms, "
        + "open plus first lookup p95 \(firstLookupP95) ms, max RSS \(peak) bytes (before \(initialRSS)), \(size) bytes bundled."
    )
  }

  /// Returns the nearest-rank 95th percentile for a non-empty timed sample.
  private func percentile95(_ timings: [Double]) -> Double {
    let ordered = timings.sorted()
    return ordered[Int(ceil(Double(ordered.count) * 0.95)) - 1]
  }

  /// Surrounds a point at the four-metre limit of the simplification and rounding error.
  private func nearby(_ point: (lat: Double, lon: Double)) -> [(lat: Double, lon: Double)] {
    let north = 4 / 111_000.0
    let east = north / cos(point.lat * .pi / 180)
    return (0..<16).map { step in
      let angle = Double(step) * .pi / 8
      return (point.lat + north * sin(angle), point.lon + east * cos(angle))
    }
  }

  /// Allows precision to change only within the same named town or municipality.
  private func compatible(_ a: RegionMatch, _ b: RegionMatch) -> Bool {
    if a.level == b.level { return a.label == b.label && a.areaCode == b.areaCode }
    if a.level == .municipality || b.level == .municipality {
      return a.municipalityCode == b.municipalityCode
    }
    let (precise, grouped) = a.level == .town ? (a, b) : (b, a)
    return precise.municipalityCode == grouped.municipalityCode
      && precise.groupedLabel == grouped.label
  }

  /// Reads the deterministic nationwide sample and checks its coverage count.
  private func readPoints(_ file: URL) throws -> [(lat: Double, lon: Double)] {
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    try #require(lines.count == 56_400)
    return try lines.map { line in
      let fields = line.split(separator: "\t")
      try #require(fields.count == 2)
      let lat = try #require(Double(fields[0]))
      let lon = try #require(Double(fields[1]))
      return (lat, lon)
    }
  }

  /// Reads the process high-water resident size (reported in bytes on Darwin).
  private func highWaterBytes() -> Int {
    var stats = rusage()
    return getrusage(RUSAGE_SELF, &stats) == 0 ? stats.ru_maxrss : -1
  }
}
