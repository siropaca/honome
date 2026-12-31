import Foundation

/// Version persisted with the displayed membership.
public let mealRule = 2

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
  public let position: RecordPosition?

  /// Creates capture data from the values observed at capture.
  public init(atMs: Int64, offsetMinutes: Int?, position: RecordPosition?) {
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.position = position
  }
}

/// A record projected from its current membership.
public struct MealItem: Codable, Sendable {
  public let id: String
  public let mealId: String
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let position: RecordPosition?
  public let removed: Bool

  /// Creates a projection from a persisted record.
  public init(id: String, mealId: String, capture: RecordCapture, removed: Bool) {
    self.id = id
    self.mealId = mealId
    self.atMs = capture.atMs
    self.offsetMinutes = capture.offsetMinutes
    self.position = capture.position
    self.removed = removed
  }

  /// Orders captures by timestamp and then canonical item ID.
  fileprivate func precedes(_ other: Self) -> Bool {
    if atMs != other.atMs { return atMs < other.atMs }
    return id < other.id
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
public func mealCandidate(capture: RecordCapture, items: [MealItem], band: Bool = false) -> String?
{
  let live = items.filter { !$0.removed }
  guard let day = dayOf(atMs: capture.atMs, offsetMinutes: capture.offsetMinutes),
    let latest = live.lazy.filter({ $0.atMs <= capture.atMs }).max(by: { $0.precedes($1) }),
    capture.atMs - latest.atMs <= 10_800_000,
    day == dayOf(atMs: latest.atMs, offsetMinutes: latest.offsetMinutes)
  else { return nil }
  guard !band, let a = capture.position,
    let first = live.lazy.filter({ $0.mealId == latest.mealId }).min(by: { $0.precedes($1) }),
    let b = first.position
  else { return latest.mealId }
  guard let aM = a.accuracyM, let bM = b.accuracyM else { return nil }
  let limit = Int((max(75, min(250, aM + bM)) * 1000).rounded())
  return distanceMm(a, b) <= limit ? latest.mealId : nil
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
func recordTrim(_ input: String) -> String {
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
