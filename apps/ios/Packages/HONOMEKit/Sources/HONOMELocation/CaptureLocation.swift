import Foundation

/// A validated device measurement. Its timestamp is independent of the photo's shutter stamp.
public struct CaptureLocation: Codable, Equatable, Sendable {
  public let latitude: Double
  public let longitude: Double
  public let accuracy: Double
  public let measuredAt: Date
  public let reduced: Bool

  /// Rejects invalid coordinates, unknown accuracy and nonfinite clock values.
  public init?(
    latitude: Double, longitude: Double, accuracy: Double, measuredAt: Date, reduced: Bool = false
  ) {
    guard (-90...90).contains(latitude), (-180...180).contains(longitude),
      accuracy.isFinite, accuracy >= 0, measuredAt.timeIntervalSinceReferenceDate.isFinite
    else { return nil }
    self.latitude = latitude
    self.longitude = longitude
    self.accuracy = accuracy
    self.measuredAt = measuredAt
    self.reduced = reduced
  }

  /// Decodes only measurements that could have entered through the same validated initializer.
  public init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    guard
      let value = try CaptureLocation(
        latitude: fields.decode(Double.self, forKey: .latitude),
        longitude: fields.decode(Double.self, forKey: .longitude),
        accuracy: fields.decode(Double.self, forKey: .accuracy),
        measuredAt: fields.decode(Date.self, forKey: .measuredAt),
        reduced: fields.decode(Bool.self, forKey: .reduced)
      )
    else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "Invalid capture location"))
    }
    self = value
  }

  /// Returns surface distance in meters, accounting for longitude wraparound.
  public func distance(to other: CaptureLocation) -> Double {
    let radians = Double.pi / 180
    let latDelta = (other.latitude - latitude) * radians
    let lonDelta = (other.longitude - longitude) * radians
    let a =
      pow(sin(latDelta / 2), 2) + cos(latitude * radians)
      * cos(other.latitude * radians) * pow(sin(lonDelta / 2), 2)
    return 12_742_000 * asin(sqrt(min(1, max(0, a))))
  }
}

/// A name and identity returned by the region dictionary.
public struct Region: Codable, Equatable, Sendable {
  public enum Level: String, Codable, Sendable { case town, groupedTown, municipality }

  public let datasetYear: Int
  public let areaCode: String
  public let level: Level
  public let originalName: String
  public let label: String
  public let dictionaryVersion: String

  /// Records the dictionary's answer, preserving leading zeroes in its identity.
  public init(
    datasetYear: Int, areaCode: String, level: Level, originalName: String,
    label: String, dictionaryVersion: String
  ) {
    self.datasetYear = datasetYear
    self.areaCode = areaCode
    self.level = level
    self.originalName = originalName
    self.label = label
    self.dictionaryVersion = dictionaryVersion
  }
}

/// An on-device lookup of a name for a measured location.
public protocol RegionResolving: Sendable {
  /// Returns the region at the requested precision, if known.
  func region(_ location: CaptureLocation) async -> Region?
}

/// The 6a resolver accepts an explicit fixture and otherwise produces no name.
public struct FixedRegionResolver: RegionResolving {
  private let response: Region?

  /// Injects a fixed response for development or testing.
  public init(response: Region? = nil) { self.response = response }

  /// Returns the injected response without accessing an external service.
  public func region(_ location: CaptureLocation) async -> Region? { response }
}
