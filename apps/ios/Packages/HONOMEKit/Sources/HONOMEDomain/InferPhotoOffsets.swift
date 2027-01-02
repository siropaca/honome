import Foundation

public struct PhotoOffsetInput: Decodable, Sendable {
  public let id: String
  public let wallTime: String?
  public let offsetMinutes: Int?
  public let isInJapan: Bool
  public let selectedTimeZone: String

  public init(
    id: String, wallTime: String?, offsetMinutes: Int?, isInJapan: Bool, selectedTimeZone: String
  ) {
    self.id = id
    self.wallTime = wallTime
    self.offsetMinutes = offsetMinutes
    self.isInJapan = isInJapan
    self.selectedTimeZone = selectedTimeZone
  }
}

public struct PhotoOffsetReference: Decodable, Sendable {
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let wallTime: String?

  public init(atMs: Int64, offsetMinutes: Int?, wallTime: String? = nil) {
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.wallTime = wallTime
  }
}

public struct InferredPhotoTime: Codable, Equatable, Sendable {
  public let atMs: Int64
  public let offsetMinutes: Int
}

private struct OffsetReference {
  let localMs: Int64
  let offsetMinutes: Int
  let sourceOrder: Int

  init?(atMs: Int64?, offsetMinutes: Int?, wallTime: String?, sourceOrder: Int) {
    guard let offsetMinutes,
      let localMs = recordLocalTimeMs(atMs: atMs, offsetMinutes: offsetMinutes, wallTime: wallTime)
    else { return nil }
    self.localMs = localMs
    self.offsetMinutes = offsetMinutes
    self.sourceOrder = sourceOrder
  }

  func rank(near localMs: Int64) -> (Int64, Int, Int64, Int) {
    (abs(self.localMs - localMs), sourceOrder, self.localMs, offsetMinutes)
  }
}

private func selectionOffset(localMs: Int64, timeZone: String) -> Int? {
  guard let zone = TimeZone(identifier: timeZone) else { return nil }
  let local = Date(timeIntervalSince1970: Double(localMs) / 1_000)
  let before = zone.secondsFromGMT(for: local.addingTimeInterval(-86_400))
  let after = zone.secondsFromGMT(for: local.addingTimeInterval(86_400))
  // A repeated clock time uses its first occurrence. A skipped clock time uses the pre-transition offset.
  if zone.secondsFromGMT(for: local.addingTimeInterval(-Double(before))) == before {
    return before / 60
  }
  if zone.secondsFromGMT(for: local.addingTimeInterval(-Double(after))) == after {
    return after / 60
  }
  return before / 60
}

/// Estimates comparison instants for photos with a wall time and no measured offset.
public func inferPhotoOffsets(
  photos: [PhotoOffsetInput], records: [PhotoOffsetReference], nowMs: Int64
) -> [String: InferredPhotoTime] {
  let references =
    records.compactMap {
      OffsetReference(
        atMs: $0.atMs, offsetMinutes: $0.offsetMinutes, wallTime: $0.wallTime, sourceOrder: 0)
    }
    + photos.compactMap {
      OffsetReference(
        atMs: nil, offsetMinutes: $0.offsetMinutes, wallTime: $0.wallTime, sourceOrder: 1)
    }
  var days: [DayKey: [OffsetReference]] = [:]
  for reference in references {
    guard let clock = recordDayClock(atMs: reference.localMs, offsetMinutes: 0) else { continue }
    days[clock.day, default: []].append(reference)
  }
  var result: [String: InferredPhotoTime] = [:]
  for photo in photos {
    guard photo.offsetMinutes == nil,
      let localMs = recordLocalTimeMs(atMs: nil, offsetMinutes: nil, wallTime: photo.wallTime),
      let clock = recordDayClock(atMs: localMs, offsetMinutes: 0)
    else { continue }
    let offsetMinutes: Int?
    if photo.isInJapan {
      offsetMinutes = 540
    } else {
      let nearest = days[clock.day]?.min { $0.rank(near: localMs) < $1.rank(near: localMs) }
      offsetMinutes =
        nearest?.offsetMinutes
        ?? selectionOffset(localMs: localMs, timeZone: photo.selectedTimeZone)
    }
    guard let offsetMinutes else { continue }
    result[photo.id] = .init(
      atMs: min(nowMs, localMs - Int64(offsetMinutes) * 60_000), offsetMinutes: offsetMinutes)
  }
  return result
}
