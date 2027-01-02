import Foundation

/// Version persisted with the displayed membership.
public let mealRule = 4

private let mealGapMs: Int64 = 3 * 60 * 60 * 1000

/// Returns the first millisecond after a meal's inclusive time window.
package func mealBandExpiry(atMs: Int64) -> Int64 {
  atMs + mealGapMs + 1
}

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

/// Stable ordering fields from the operation that created a dish.
public struct RecordedItemOrder: Codable, Sendable {
  public let id: String
  public let atMs: Int64
  public let savedAtMs: Int64
  public let originalSha256: String?

  public init(id: String, atMs: Int64, savedAtMs: Int64, originalSha256: String?) {
    self.id = id
    self.atMs = atMs
    self.savedAtMs = savedAtMs
    self.originalSha256 = originalSha256
  }

  fileprivate func precedes(_ other: Self) -> Bool {
    (savedAtMs, atMs, originalSha256 ?? "", id)
      < (other.savedAtMs, other.atMs, other.originalSha256 ?? "", other.id)
  }
}

/// Returns the dish whose creation operation comes first.
public func firstRecordedItem<Item>(
  _ items: some Sequence<Item>, order: (Item) -> RecordedItemOrder
) -> Item? {
  items.min { order($0).precedes(order($1)) }
}

/// The fields needed to select the band's meal without loading its photos.
package struct MealAnchor: Sendable {
  package let id: String
  package let mealId: String
  package let capture: RecordCapture
  package let countsAsLatest: Bool
  package var atMs: Int64 { capture.atMs }

  package init(id: String, mealId: String, capture: RecordCapture, countsAsLatest: Bool) {
    self.id = id
    self.mealId = mealId
    self.capture = capture
    self.countsAsLatest = countsAsLatest
  }

  fileprivate func precedes(_ other: Self) -> Bool {
    (atMs, id) < (other.atMs, other.id)
  }
}

/// A record projected from its current membership.
public struct MealItem: Sendable {
  public let id: String
  public let mealId: String
  public let leadId: String?
  public let capture: RecordCapture
  public let savedAtMs: Int64
  public let originalSha256: String?
  public let removed: Bool
  public let countsAsLatest: Bool
  public let basis: String?

  /// Creates a projection from a persisted record.
  public init(
    id: String, mealId: String, capture: RecordCapture, savedAtMs: Int64, originalSha256: String?,
    removed: Bool, countsAsLatest: Bool, leadId: String? = nil, basis: String? = nil
  ) {
    self.id = id
    self.mealId = mealId
    self.leadId = leadId
    self.capture = capture
    self.savedAtMs = savedAtMs
    self.originalSha256 = originalSha256
    self.removed = removed
    self.countsAsLatest = countsAsLatest
    self.basis = basis
  }

  public var atMs: Int64 { capture.atMs }

  package var anchor: MealAnchor {
    .init(id: id, mealId: mealId, capture: capture, countsAsLatest: countsAsLatest)
  }

  fileprivate var recordedOrder: RecordedItemOrder {
    .init(id: id, atMs: atMs, savedAtMs: savedAtMs, originalSha256: originalSha256)
  }
}

/// Derives the membership flag when projecting a record that predates the flag.
package func countsAsLatestFromClockSource(_ clockSource: String?) -> Bool {
  clockSource != "meal"
}

/// Checks whether a dish can be saved with its photo links or canonical name.
public func isRecordable(photoCount: Int, name: String?) -> Bool {
  photoCount > 0 || name.map { !recordTrim($0).isEmpty } == true
}

/// Selects the latest meal from eligible items supplied in any order.
package func latestMealItem(_ items: [MealAnchor]) -> MealAnchor? {
  var newestFirst = items.sorted { $1.precedes($0) }.makeIterator()
  return latestMealItem(next: { newestFirst.next() })
}

/// Reads eligible items in descending capture order, falling back to additions per meal.
package func latestMealItem(next: () throws -> MealAnchor?) rethrows -> MealAnchor? {
  var latest: MealAnchor?
  var additions: [String: MealAnchor] = [:]
  while let item = try next() {
    if !item.countsAsLatest {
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
  let displayed = items.filter { !$0.removed && ($0.leadId ?? $0.id) == $0.id }
  let eligible = band ? displayed : displayed.filter { $0.atMs <= capture.atMs }
  guard
    let latest = latestMealItem(eligible.map(\.anchor)), acceptsMealTime(capture, after: latest)
  else { return nil }
  let meal = latest.mealId
  return band
    || matchesMealDistance(
      capture.position, members: displayed.filter { $0.mealId == meal },
      merged: mergedMealIDs.contains(meal))
    ? meal : nil
}

/// The camera and band only accept a previous anchor on the same recording day.
package func acceptsMealTime(_ capture: RecordCapture, after anchor: MealAnchor) -> Bool {
  anchor.atMs <= capture.atMs && withinMealTime(capture.atMs, anchor.atMs)
    && sameMealDay(capture, anchor.capture)
}

/// Compares each record's own local day, including the 5 AM boundary.
private func sameMealDay(_ a: RecordCapture, _ b: RecordCapture) -> Bool {
  guard
    let aDay = recordDayClock(atMs: a.atMs, offsetMinutes: a.offsetMinutes, wallTime: a.wallTime)?
      .day
  else { return false }
  return aDay
    == recordDayClock(atMs: b.atMs, offsetMinutes: b.offsetMinutes, wallTime: b.wallTime)?.day
}

/// Accepts either direction so a photo can also precede an existing dish.
private func withinMealTime(_ aMs: Int64, _ bMs: Int64) -> Bool {
  let (gap, overflow) = max(aMs, bMs).subtractingReportingOverflow(min(aMs, bMs))
  return !overflow && gap <= mealGapMs
}

/// A chosen destination is not evidence of where the meal was eaten.
private func mealDistancePosition(_ item: MealItem) -> RecordPosition? {
  item.basis == "chosen" ? nil : item.capture.position
}

/// Uses the first recorded dish, or any known position in a manually merged meal.
private func matchesMealDistance(
  _ position: RecordPosition?, members: [MealItem], merged: Bool
) -> Bool {
  guard let position else { return true }
  if merged {
    let known = members.compactMap(mealDistancePosition)
    return known.isEmpty || known.contains { withinMealDistance(position, $0) }
  }
  guard let first = firstRecordedItem(members, order: \.recordedOrder),
    let origin = mealDistancePosition(first)
  else { return true }
  return withinMealDistance(position, origin)
}

/// Allows the full radius for a pair whose uncertainty cannot be computed.
private func withinMealDistance(_ a: RecordPosition, _ b: RecordPosition) -> Bool {
  let maximumRadius = 250.0
  let radius =
    if let aM = a.accuracyM, let bM = b.accuracyM { max(75, min(maximumRadius, aM + bM)) } else {
      maximumRadius
    }
  let limit = Int((radius * 1000).rounded())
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
