import Foundation

/// Version persisted with the displayed membership.
public let mealRule = 3

/// Position and uncertainty in meters.
public struct RecordPosition: Codable, Sendable, Equatable {
  public let lat: Double
  public let lon: Double
  public let accuracyM: Double?

  /// Creates a position with the reported uncertainty, if available.
  public init(lat: Double, lon: Double, accuracyM: Double?) {
    self.lat = lat
    self.lon = lon
    self.accuracyM = accuracyM
  }
}

/// Capture instant, recorded offset, and optional position.
public struct RecordCapture: Codable, Sendable, Equatable {
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let wallTime: String?
  public let position: RecordPosition?

  /// Creates capture data from the values observed at capture.
  public init(atMs: Int64, offsetMinutes: Int?, position: RecordPosition?, wallTime: String? = nil)
  {
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.wallTime = wallTime
    self.position = position
  }
}

/// A record projected from its current membership.
public struct MealItem: Codable, Sendable {
  public let id: String
  public let mealId: String
  public let leadId: String?
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let wallTime: String?
  public let position: RecordPosition?
  public let removed: Bool
  public let clockSource: String?

  /// Creates a projection from a persisted record.
  public init(
    id: String, mealId: String, capture: RecordCapture, removed: Bool, leadId: String? = nil,
    clockSource: String? = nil
  ) {
    self.id = id
    self.mealId = mealId
    self.leadId = leadId
    self.atMs = capture.atMs
    self.offsetMinutes = capture.offsetMinutes
    self.wallTime = capture.wallTime
    self.position = capture.position
    self.removed = removed
    self.clockSource = clockSource
  }

  /// Orders captures by timestamp and then canonical item ID.
  fileprivate func precedes(_ other: Self) -> Bool {
    if atMs != other.atMs { return atMs < other.atMs }
    return id < other.id
  }
}

/// Checks whether a dish can be saved with its photo links or canonical name.
public func isRecordable(photoCount: Int, name: String?) -> Bool {
  photoCount > 0 || name.map { !recordTrim($0).isEmpty } == true
}

/// Reads eligible items in descending capture order, falling back to additions per meal.
package func latestMealItem(next: () throws -> MealItem?) rethrows -> MealItem? {
  var latest: MealItem?
  var additions: [String: MealItem] = [:]
  while let item = try next() {
    if item.clockSource == "meal" {
      if latest == nil && additions[item.mealId] == nil { additions[item.mealId] = item }
    } else {
      additions.removeValue(forKey: item.mealId)
      if latest == nil { latest = item }
      // Older rows can only disqualify an addition that outranks the first ordinary item.
      if additions.isEmpty { return latest }
    }
  }
  return additions.values.max { $0.precedes($1) } ?? latest
}

/// Advances the UUID clock past items already at the same instant in the destination meal.
public func addedItemIdTimestamp(
  nowMs: Int64, atMs: Int64, items: [(itemId: UUID, atMs: Int64)]
) -> Int64 {
  items.reduce(nowMs) { timestamp, item in
    guard item.atMs == atMs, let previous = uuidV7Timestamp(item.itemId) else { return timestamp }
    return max(timestamp, previous + 1)
  }
}

/// Great-circle distance rounded to the nearest millimeter.
public func distanceMm(_ a: RecordPosition, _ b: RecordPosition) -> Int {
  let rad = Double.pi / 180
  let lat = sin((b.lat - a.lat) * rad / 2)
  let lon = sin((b.lon - a.lon) * rad / 2)
  let h = lat * lat + cos(a.lat * rad) * cos(b.lat * rad) * lon * lon
  return Int((2 * 6_371_000_000 * asin(sqrt(min(1, h)))).rounded())
}

/// Resolves the automatic candidate at capture time, or the strip's current instant.
public func mealCandidate(
  capture: RecordCapture, items: [MealItem], band: Bool = false, mergedMealIDs: Set<String> = []
) -> String? {
  let eligible = items.filter {
    !$0.removed && ($0.leadId ?? $0.id) == $0.id && (band || $0.atMs <= capture.atMs)
  }
  var newestFirst = eligible.sorted { $1.precedes($0) }.makeIterator()
  guard
    let day = recordDayClock(
      atMs: capture.atMs, offsetMinutes: capture.offsetMinutes, wallTime: capture.wallTime)?.day,
    let latest = latestMealItem(next: { newestFirst.next() }),
    latest.atMs <= capture.atMs,
    capture.atMs - latest.atMs <= 10_800_000,
    day
      == recordDayClock(
        atMs: latest.atMs, offsetMinutes: latest.offsetMinutes, wallTime: latest.wallTime)?.day
  else { return nil }
  let meal = latest.mealId
  guard !band, let position = capture.position else { return meal }
  let members = eligible.lazy.filter { $0.mealId == meal }
  if mergedMealIDs.contains(meal) {
    let known = members.compactMap(\.position)
    return known.isEmpty || known.contains { withinMealDistance(position, $0) } ? meal : nil
  }
  guard let origin = members.min(by: { $0.precedes($1) })?.position else { return meal }
  return withinMealDistance(position, origin) ? meal : nil
}

/// Uses the same uncertainty-adjusted distance for either kind of meal.
private func withinMealDistance(_ a: RecordPosition, _ b: RecordPosition) -> Bool {
  guard let aM = a.accuracyM, let bM = b.accuracyM else { return false }
  let limit = Int((max(75, min(250, aM + bM)) * 1000).rounded())
  return distanceMm(a, b) <= limit
}

/// The fields that order a place decision, independent of clocks.
public struct RecordPlaceDecision: Codable, Sendable {
  public enum Origin: String, Codable, Sendable { case user, auto }

  public let id: String
  public let mealId: String
  public let origin: Origin
  public let depth: Int
  public let previousId: String?
  public let seq: Int64?
  public let localOrder: Int64?

  /// Creates a decision projection, including confirmed or local order when available.
  public init(
    id: String, mealId: String, origin: Origin, depth: Int, previousId: String?,
    seq: Int64?, localOrder: Int64?
  ) {
    self.id = id
    self.mealId = mealId
    self.origin = origin
    self.depth = depth
    self.previousId = previousId
    self.seq = seq
    self.localOrder = localOrder
  }

  /// Validates the ancestry known so far, including parents that arrived late.
  fileprivate func hasValidAncestry(in decisions: [String: Self]) -> Bool {
    var decision = self
    while let previous = decision.previousId {
      guard let parent = decisions[previous] else { return decision.depth > 0 }
      guard decision.mealId == parent.mealId, decision.depth > 0,
        decision.depth - 1 == parent.depth
      else { return false }
      decision = parent
    }
    return decision.depth == (decision.origin == .user ? 1 : 0)
  }

  /// Orders by origin and depth, then by server order, local order, and ID.
  fileprivate func outranks(_ other: Self) -> Bool {
    if origin != other.origin { return origin == .user }
    if depth != other.depth { return depth > other.depth }
    if seq != other.seq { return (seq ?? .max) < (other.seq ?? .max) }
    if localOrder != other.localOrder { return (localOrder ?? .max) < (other.localOrder ?? .max) }
    return id < other.id
  }
}

/// Picks the place decision, provisionally accepting unknown parents until they arrive.
public func winningPlace(mealID: String, decisions: [RecordPlaceDecision]) -> String? {
  let byID = Dictionary(decisions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
  return decisions.lazy.filter { $0.mealId == mealID && $0.hasValidAncestry(in: byID) }
    .min { $0.outranks($1) }?.id
}

/// Validates a committed shop name with ECMAScript's trim set and UTF-16 length.
public func shopName(_ input: String) -> String? {
  let lineBreaks: Set<UInt32> = [0, 0x0A, 0x0D, 0x2028, 0x2029]
  guard !input.unicodeScalars.contains(where: { lineBreaks.contains($0.value) }) else { return nil }
  let trimmed = recordTrim(input)
  return (1...256).contains(trimmed.utf16.count) ? trimmed : nil
}

/// The Unicode scalar set shared by ECMAScript String.trim and String.trimEnd.
let recordTrimSpace = CharacterSet(
  charactersIn: "\u{000A}\u{000D}\u{2028}\u{2029}\u{0009}\u{000B}\u{000C}\u{0020}\u{00A0}\u{1680}"
    + "\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}"
    + "\u{202F}\u{205F}\u{3000}\u{FEFF}")  // check-literals: allow Unicode trim scalars
package func recordTrim(_ input: String) -> String {
  input.trimmingCharacters(in: recordTrimSpace)
}

/// A queued operation projected to its affected items and receipt status.
public struct PendingRecordOperation: Codable, Sendable {
  public let itemIds: [String]
  public let acceptedSeq: Int64?

  /// Creates a projection from the operation and its affected items.
  public init(itemIds: [String], acceptedSeq: Int64?) {
    self.itemIds = itemIds
    self.acceptedSeq = acceptedSeq
  }
}

/// Returns the union for logout, or the intersection with visible items for the strip or sheet.
public func unsentItems(
  operations: [PendingRecordOperation], reuploadItemIDs: [String], visibleItemIDs: [String]?
) -> [String] {
  var pending = Set(reuploadItemIDs)
  for operation in operations where operation.acceptedSeq == nil {
    pending.formUnion(operation.itemIds)
  }
  if let visibleItemIDs { pending.formIntersection(visibleItemIDs) }
  return pending.sorted()
}

/// Shows the pending icon immediately offline and after eight seconds online.
public func showsUnsent(firstPendingAtMs: Int64?, nowMs: Int64, online: Bool) -> Bool {
  guard let firstPendingAtMs else { return false }
  return !online || nowMs - firstPendingAtMs >= 8000
}

/// A shop projected from live meals whose winning decision points to that shop.
public struct RecordShop: Codable, Sendable {
  public let id: String
  public let name: String
  public let lastAtMs: Int64?
  public let registered: RecordPosition?
  public let lastPosition: RecordPosition?

  /// Creates a shop projection with its most recent qualifying capture.
  public init(
    id: String, name: String, lastAtMs: Int64?, registered: RecordPosition?,
    lastPosition: RecordPosition?
  ) {
    self.id = id
    self.name = name
    self.lastAtMs = lastAtMs
    self.registered = registered
    self.lastPosition = lastPosition
  }
}

/// Filters and orders live shops, and identifies the first exact match of committed text.
/// Pass no search position while locating or when only approximate location is available.
public func offeredShops(
  shops: [RecordShop], position: RecordPosition?, query: String
) -> (ids: [String], exactId: String?) {
  let query = recordTrim(query)
  let matches = shops.compactMap { shop -> (shop: RecordShop, last: Int64, distance: Int)? in
    guard let last = shop.lastAtMs,
      query.isEmpty || shop.name.range(of: query, options: .literal) != nil
    else { return nil }
    guard let position else { return (shop, last, 0) }
    guard let target = shop.registered ?? shop.lastPosition else {
      return query.isEmpty ? nil : (shop, last, .max)
    }
    let distance = distanceMm(position, target)
    let limit =
      if let a = position.accuracyM, let b = target.accuracyM { max(250, min(1000, a + b)) } else {
        250.0
      }
    return distance <= Int((limit * 1000).rounded()) ? (shop, last, distance) : nil
  }.sorted {
    if $0.distance != $1.distance { return $0.distance < $1.distance }
    if $0.last != $1.last { return $0.last > $1.last }
    return $0.shop.id < $1.shop.id
  }
  let exact = matches.first { $0.shop.name.utf16.elementsEqual(query.utf16) }
  return (matches.map(\.shop.id), exact?.shop.id)
}
