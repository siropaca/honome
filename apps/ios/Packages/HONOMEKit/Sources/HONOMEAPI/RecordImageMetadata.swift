import Foundation
import ImageIO

/// Observations read from the file independently of capture recovery or import policy.
public struct RecordImageMetadata: Sendable {
  public struct Position: Sendable {
    public let latitude: Double
    public let longitude: Double
    public let accuracyM: Double?
    public let measuredAt: Date?
  }

  /// The wall clock on a UTC scale, before applying any offset or fractional seconds.
  public let wallSecond: Date?
  public let offsetMinutes: Int?
  public let position: Position?
  private let subsecond: String?
  private let gpsDate: String?
  private let gpsTime: String?

  package var atWholeSecond: Date? {
    guard let wallSecond, let offsetMinutes else { return nil }
    return wallSecond.addingTimeInterval(Double(-offsetMinutes) * 60)
  }

  public var at: Date? {
    let fraction = subsecond.flatMap { Double("0." + $0) } ?? 0
    return atWholeSecond?.addingTimeInterval(fraction)
  }

  public var wallTime: String? {
    guard let second = wallTimeWithoutFraction else { return nil }
    guard let subsecond else { return second }
    let milliseconds = String((subsecond + "000").prefix(3))
    return second + "." + milliseconds
  }

  package var wallTimeWithoutFraction: String? {
    wallSecond.map { Self.formatter("yyyy-MM-dd'T'HH:mm:ss").string(from: $0) }
  }

  init(properties: [CFString: Any]) {
    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
    wallSecond = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap {
      Self.formatter("yyyy:MM:dd HH:mm:ss").date(from: $0)
    }
    offsetMinutes = (exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(Self.offset)
    subsecond = (exif?[kCGImagePropertyExifSubsecTimeOriginal] as? String)
      .flatMap { $0.wholeMatch(of: /[0-9]+/) == nil ? nil : $0 }
    let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
    gpsDate = gps[kCGImagePropertyGPSDateStamp] as? String
    gpsTime = gps[kCGImagePropertyGPSTimeStamp] as? String
    position = Self.readPosition(gps, measuredAt: Self.gpsInstant(date: gpsDate, time: gpsTime))
  }

  var encodingProperties: [CFString: Any] {
    var tags: [CFString: Any] = [:]
    var exif: [CFString: Any] = [:]
    if let wallSecond {
      exif[kCGImagePropertyExifDateTimeOriginal] =
        Self.formatter("yyyy:MM:dd HH:mm:ss").string(from: wallSecond)
      exif[kCGImagePropertyExifSubsecTimeOriginal] = subsecond
    }
    if let offsetMinutes {
      let magnitude = abs(offsetMinutes)
      let sign = offsetMinutes < 0 ? "-" : "+"
      exif[kCGImagePropertyExifOffsetTimeOriginal] =
        sign + String(format: "%02d:%02d", magnitude / 60, magnitude % 60)
    }
    if !exif.isEmpty { tags[kCGImagePropertyExifDictionary] = exif }
    if let position {
      var gps: [CFString: Any] = [
        kCGImagePropertyGPSLatitude: abs(position.latitude),
        kCGImagePropertyGPSLatitudeRef: position.latitude.sign == .minus ? "S" : "N",
        kCGImagePropertyGPSLongitude: abs(position.longitude),
        kCGImagePropertyGPSLongitudeRef: position.longitude.sign == .minus ? "W" : "E",
      ]
      gps[kCGImagePropertyGPSHPositioningError] = position.accuracyM
      if position.measuredAt != nil {
        gps[kCGImagePropertyGPSDateStamp] = gpsDate
        gps[kCGImagePropertyGPSTimeStamp] = gpsTime
      }
      tags[kCGImagePropertyGPSDictionary] = gps
    }
    return tags
  }

  private static func formatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .gmt
    formatter.dateFormat = format
    return formatter
  }

  private static func offset(_ value: String) -> Int? {
    let characters = Array(value)
    guard characters.count == 6, characters[0] == "+" || characters[0] == "-",
      characters[3] == ":", let hours = Int(String(characters[1...2])),
      let minutes = Int(String(characters[4...5])), (0..<60).contains(minutes),
      (0...840).contains(hours * 60 + minutes)
    else { return nil }
    return (characters[0] == "-" ? -1 : 1) * (hours * 60 + minutes)
  }

  private static func gpsInstant(date: String?, time: String?) -> Date? {
    guard let date, let time,
      let clock = time.wholeMatch(of: /([0-9]{1,2}):([0-9]{1,2}):([0-9]{1,2}(?:\.[0-9]+)?)/),
      let hour = Int(clock.1), (0..<24).contains(hour),
      let minute = Int(clock.2), (0..<60).contains(minute),
      let second = Double(clock.3), second < 60
    else { return nil }
    let format = formatter("yyyy:MM:dd")
    guard let midnight = format.date(from: date), format.string(from: midnight) == date
    else { return nil }
    return midnight.addingTimeInterval(Double(hour * 3600 + minute * 60) + second)
  }

  private static func readPosition(_ gps: [CFString: Any], measuredAt: Date?) -> Position? {
    guard let lat = gps[kCGImagePropertyGPSLatitude] as? Double, (0...90).contains(lat),
      let lon = gps[kCGImagePropertyGPSLongitude] as? Double, (0...180).contains(lon),
      let ns = gps[kCGImagePropertyGPSLatitudeRef] as? String, ["N", "S"].contains(ns),
      let ew = gps[kCGImagePropertyGPSLongitudeRef] as? String, ["E", "W"].contains(ew)
    else { return nil }
    let accuracy = (gps[kCGImagePropertyGPSHPositioningError] as? Double).flatMap {
      $0.isFinite && $0 >= 0 ? $0 : nil
    }
    return .init(
      latitude: ns == "S" ? -lat : lat, longitude: ew == "W" ? -lon : lon, accuracyM: accuracy,
      measuredAt: measuredAt)
  }
}
