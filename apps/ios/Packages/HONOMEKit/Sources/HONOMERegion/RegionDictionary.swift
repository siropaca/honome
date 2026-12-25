import CryptoKit
import Foundation
import Synchronization

/// An on-device name and stable dataset identity suitable for persistence with a record.
public struct RegionMatch: Equatable, Sendable {
  public enum Level: String, Sendable {
    case town, groupedTown, municipality
  }

  public let datasetYear: Int
  /// A source identifier to keep with the result. For a grouped town, its representative
  /// code can refer to a disconnected area of the same name. Do not compare these codes
  /// to decide whether two places are the same.
  public let areaCode: String
  public let level: Level
  /// The 2020 Census spelling at the returned level.
  public let originalName: String
  public let label: String
  /// Version 3 uses official ABR address names with the Census boundaries.
  public let dictionaryVersion: String
  let municipalityCode: String
  let groupedLabel: String
}

/// An immutable, memory-mapped boundary dictionary with independently checked regional blocks.
///
/// Reuse one instance per app, and perform synchronous lookups off the main thread.
/// A background lookup when opening the camera can prepare the first regional block.
public final class RegionDictionary: Sendable {
  private struct Entry: Sendable {
    let bounds: RegionBounds
    let range: Range<Int>
    let digest: [UInt8]
  }

  private let data: Data
  private let entries: [Entry]
  private let year: Int
  private let version: Int
  private let verified = Mutex<Set<Int>>([])

  /// Finds the optional resource copied into the application at build time.
  public static func bundled(in bundle: Bundle = .main) -> RegionDictionary? {
    guard
      let url = bundle.url(forResource: "regions", withExtension: "hnr", subdirectory: "Regions")
    else { return nil }
    return RegionDictionary(contentsOf: url)
  }

  /// Opens the container without reading its geometry blocks into heap memory.
  public convenience init?(contentsOf url: URL) {
    // Request mapping explicitly: with .mappedIfSafe, one cold benchmark reached p95 143 ms.
    guard url.isFileURL, let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
      return nil
    }
    self.init(data: data)
  }

  /// Checks the format and directory; untouched regional blocks remain unopened.
  init?(data: Data) {
    guard let directory = try? data.withUnsafeBytes(Self.readDirectory) else { return nil }
    self.data = data
    self.entries = directory.entries
    self.year = directory.year
    self.version = directory.version
  }

  /// Synchronously returns a name only when the whole accuracy circle is inside its named extent.
  /// Call off the main thread, including the first lookup that verifies a block.
  public func region(
    latitude: Double, longitude: Double, horizontalAccuracy: Double?, reduced: Bool = false
  ) -> RegionMatch? {
    guard let accuracy = horizontalAccuracy,
      let circle = RegionCircle(latitude: latitude, longitude: longitude, accuracy: accuracy)
    else { return nil }

    return try? data.withUnsafeBytes { bytes in
      var evaluation = RegionEvaluation(circle: circle)
      for (id, entry) in entries.enumerated() where entry.bounds.intersects(circle.bounds) {
        let blockBytes = UnsafeRawBufferPointer(rebasing: bytes[entry.range])
        if !verified.withLock({ $0.contains(id) }) {
          guard Self.digest(blockBytes) == entry.digest else { return nil }
          _ = verified.withLock { $0.insert(id) }
        }
        let block = try RegionBlock(blockBytes, version: version)
        try block.evaluate(circle, into: &evaluation)
        if evaluation.blocked { return nil }
      }
      return evaluation.match(
        year: year, version: String(version), allowsTown: accuracy <= 100 && !reduced)
    }
  }

  /// Checks contiguous regional ranges and the directory’s embedded digest.
  private static func readDirectory(_ bytes: UnsafeRawBufferPointer) throws -> (
    entries: [Entry], year: Int, version: Int
  ) {
    var reader = RegionBytes(bytes)
    guard try reader.fixed() == 0x3152_4e48 else { throw RegionFormatError.invalid }
    let year = try reader.fixed()
    let version = try reader.fixed()
    let count = try reader.fixed()
    guard (1900...9999).contains(year), (1...3).contains(version), (1...47).contains(count) else {
      throw RegionFormatError.invalid
    }
    let checksumStart = 16 + count * 56
    var offset = checksumStart + 32
    var entries: [Entry] = []
    for _ in 0..<count {
      let bounds = try reader.box()
      let start = try reader.fixed()
      let size = try reader.fixed()
      let checksum = try reader.bytes(count: 32)
      guard start == offset, size >= 16, start <= bytes.count, size <= bytes.count - start else {
        throw RegionFormatError.invalid
      }
      offset = start + size
      entries.append(Entry(bounds: bounds, range: start..<offset, digest: Array(checksum)))
    }
    let directory = UnsafeRawBufferPointer(rebasing: bytes[..<checksumStart])
    guard offset == bytes.count, try Array(reader.bytes(count: 32)) == digest(directory) else {
      throw RegionFormatError.invalid
    }
    return (entries, year, version)
  }

  /// Hashes bytes from a mapped region without creating a temporary copy.
  private static func digest(_ bytes: UnsafeRawBufferPointer) -> [UInt8] {
    var hash = SHA256()
    hash.update(bufferPointer: bytes)
    return Array(hash.finalize())
  }
}
