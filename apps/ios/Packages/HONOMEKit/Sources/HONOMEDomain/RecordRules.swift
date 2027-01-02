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

  fileprivate var isDisplayed: Bool { !removed && (leadId ?? id) == id }

  package var anchor: MealAnchor {
    .init(id: id, mealId: mealId, capture: capture, countsAsLatest: countsAsLatest)
  }

  fileprivate var recordedOrder: RecordedItemOrder {
    .init(id: id, atMs: atMs, savedAtMs: savedAtMs, originalSha256: originalSha256)
  }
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
  let displayed = items.filter(\.isDisplayed)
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
  mealTimeDistance(aMs, bMs) <= UInt64(mealGapMs)
}

/// Measures the absolute gap even when two signed timestamps span more than Int64.max.
private func mealTimeDistance(_ aMs: Int64, _ bMs: Int64) -> UInt64 {
  UInt64(bitPattern: max(aMs, bMs)) &- UInt64(bitPattern: min(aMs, bMs))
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

/// A loaded photo with the effective clock used for assigning it to a meal.
public struct PickedMealPhoto: Decodable, Sendable {
  public let id: String
  public let originalSha256: String
  public let capture: RecordCapture

  public init(id: String, originalSha256: String, capture: RecordCapture) {
    self.id = id
    self.originalSha256 = originalSha256
    self.capture = capture
  }

  fileprivate func draftItem(mealID: String) -> MealItem {
    .init(
      id: id, mealId: mealID, capture: capture, savedAtMs: 0, originalSha256: originalSha256,
      removed: false, countsAsLatest: true)
  }
}

/// Recorded and draft IDs belong to separate namespaces.
public struct PickedMealDestination: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case recorded, draft }

  public let kind: Kind
  public let id: String

  public init(kind: Kind, id: String) {
    self.kind = kind
    self.id = id
  }
}

public struct FixedPickedMeal: Decodable, Sendable {
  public let destination: PickedMealDestination
  public let photoIds: [String]
  public let merged: Bool?

  public init(destination: PickedMealDestination, photoIDs: [String], merged: Bool = false) {
    self.destination = destination
    self.photoIds = photoIDs
    self.merged = merged
  }
}

public struct PickedMealConstraints: Decodable, Sendable {
  public let meals: [FixedPickedMeal]?
  public let mergedMealIds: Set<String>?

  public init(meals: [FixedPickedMeal] = [], mergedMealIDs: Set<String> = []) {
    self.meals = meals
    self.mergedMealIds = mergedMealIDs
  }
}

public struct PickedMealAssignment: Encodable, Equatable, Sendable {
  public enum Reason: String, Encodable, Sendable { case fixed, previous, overlapping, next, new }

  public let photoId: String
  public let destination: PickedMealDestination
  public let reason: Reason
}

private struct PickedMealAnchor {
  let capture: RecordCapture
  let destination: PickedMealDestination

  init(capture: RecordCapture, destination: PickedMealDestination) {
    self.capture = capture
    self.destination = destination
  }

  init(_ item: MealItem) {
    self.init(capture: item.capture, destination: .init(kind: .recorded, id: item.mealId))
  }
}

private struct RecordedMealRange {
  let items: [MealItem]
  let start: MealItem
  let end: MealItem

  init?(_ items: [MealItem]) {
    guard let start = items.first, let end = items.last else { return nil }
    self.items = items
    self.start = start
    self.end = end
  }
}

/// Time proximity breaks overlap ties before the order in which the dishes were recorded.
private func nearerMealItem(_ a: MealItem, than b: MealItem, atMs: Int64) -> Bool {
  let aGap = mealTimeDistance(a.atMs, atMs)
  let bGap = mealTimeDistance(b.atMs, atMs)
  if aGap != bGap { return aGap < bGap }
  return a.recordedOrder.precedes(b.recordedOrder)
}

/// Assigns loaded photos in capture order. The caller supplies unique IDs and disjoint fixed meals.
public func assignPickedPhotos(
  items: [MealItem], photos: [PickedMealPhoto], fixed: PickedMealConstraints
) -> [PickedMealAssignment] {
  let recorded = items.filter(\.isDisplayed).sorted { $0.anchor.precedes($1.anchor) }
  let ranges = Dictionary(grouping: recorded, by: \.mealId).compactMapValues(RecordedMealRange.init)
  let ordered = photos.sorted {
    ($0.capture.atMs, $0.originalSha256, $0.id) < ($1.capture.atMs, $1.originalSha256, $1.id)
  }
  let photosByID = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
  var fixedByPhoto: [String: PickedMealDestination] = [:]
  var drafts: [String: [MealItem]] = [:]
  var mergedDrafts: Set<String> = []
  var mergedRecorded = fixed.mergedMealIds ?? []
  for meal in fixed.meals ?? [] {
    let destination = meal.destination
    let members = meal.photoIds.compactMap { photosByID[$0] }
    for photo in members { fixedByPhoto[photo.id] = destination }
    switch destination.kind {
    case .recorded:
      if meal.merged == true { mergedRecorded.insert(destination.id) }
    case .draft:
      if members.isEmpty { continue }
      drafts[destination.id] = members.map { $0.draftItem(mealID: destination.id) }
      if meal.merged == true { mergedDrafts.insert(destination.id) }
    }
  }

  func matches(_ capture: RecordCapture, _ anchor: PickedMealAnchor) -> Bool {
    guard withinMealTime(capture.atMs, anchor.capture.atMs), sameMealDay(capture, anchor.capture)
    else { return false }
    let id = anchor.destination.id
    switch anchor.destination.kind {
    case .recorded:
      guard let range = ranges[id] else { return false }
      return matchesMealDistance(
        capture.position, members: range.items, merged: mergedRecorded.contains(id))
    case .draft:
      guard let members = drafts[id] else { return false }
      return matchesMealDistance(
        capture.position, members: members, merged: mergedDrafts.contains(id))
    }
  }

  var previous: PickedMealAnchor?
  var nextIndex = 0
  var result: [PickedMealAssignment] = []
  for photo in ordered {
    let capture = photo.capture
    while nextIndex < recorded.count, recorded[nextIndex].atMs <= capture.atMs {
      let item = recorded[nextIndex]
      if item.countsAsLatest { previous = .init(item) }
      nextIndex += 1
    }

    let destination: PickedMealDestination
    let reason: PickedMealAssignment.Reason
    if let pinned = fixedByPhoto[photo.id] {
      destination = pinned
      reason = .fixed
    } else if let previous, matches(capture, previous) {
      destination = previous.destination
      reason = .previous
    } else {
      var overlap: MealItem?
      for range in ranges.values
      where range.start.atMs <= capture.atMs && capture.atMs <= range.end.atMs {
        guard
          let nearest = range.items.min(by: { nearerMealItem($0, than: $1, atMs: capture.atMs) }),
          overlap.map({ nearerMealItem(nearest, than: $0, atMs: capture.atMs) }) ?? true,
          matches(capture, .init(nearest))
        else { continue }
        overlap = nearest
      }
      if let overlap {
        destination = .init(kind: .recorded, id: overlap.mealId)
        reason = .overlapping
      } else if nextIndex < recorded.count, let start = ranges[recorded[nextIndex].mealId]?.start,
        matches(capture, .init(start))
      {
        destination = .init(kind: .recorded, id: start.mealId)
        reason = .next
      } else {
        var id = photo.id
        while drafts[id] != nil { id += "~" }
        destination = .init(kind: .draft, id: id)
        reason = .new
      }
    }

    if destination.kind == .draft && reason != .fixed {
      drafts[destination.id, default: []].append(photo.draftItem(mealID: destination.id))
    }
    result.append(.init(photoId: photo.id, destination: destination, reason: reason))
    previous = .init(capture: capture, destination: destination)
  }
  return result
}

public struct PickedClock: Decodable, Equatable, Sendable {
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let wallTime: String?

  public init(atMs: Int64, offsetMinutes: Int?, wallTime: String? = nil) {
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.wallTime = wallTime
  }

  fileprivate var capture: RecordCapture {
    .init(atMs: atMs, offsetMinutes: offsetMinutes, position: nil, wallTime: wallTime)
  }
}

public struct PickedPhotoClock: Decodable, Equatable, Sendable {
  public let atMs: Int64?
  public let offsetMinutes: Int?
  public let wallTime: String?

  public init(atMs: Int64?, offsetMinutes: Int?, wallTime: String?) {
    self.atMs = atMs
    self.offsetMinutes = offsetMinutes
    self.wallTime = wallTime
  }
}

/// Clock window of the destination before any photos from this batch are added.
public struct PickedAdditionWindow: Decodable, Sendable {
  public let wasCurrent: Bool
  public let first: PickedClock
  public let last: PickedClock

  public init(wasCurrent: Bool, first: PickedClock, last: PickedClock) {
    self.wasCurrent = wasCurrent
    self.first = first
    self.last = last
  }
}

public struct PickedPhotoTimes: Equatable, Sendable {
  public enum PhotoSource: String, Sendable { case exif, unknown }
  public enum ItemSource: String, Sendable { case exif, opened, meal }

  public let photo: PickedPhotoClock
  public let photoSource: PhotoSource
  public let item: PickedClock
  public let itemSource: ItemSource
  public let comparisonAtMs: Int64
  public let takenAtMs: Int64?
  public let countsAsLatest: Bool
}

/// Chooses the recorded and comparison clocks, retaining only observed metadata on the photo.
public func pickedPhotoTimes(
  photo: PickedPhotoClock, opened: PickedClock, nowMs: Int64, currentOffsetMinutes: Int,
  inferredOffsetMinutes: Int? = nil, addition: PickedAdditionWindow? = nil
) -> PickedPhotoTimes {
  let localMs = recordLocalTimeMs(
    atMs: photo.atMs, offsetMinutes: photo.offsetMinutes, wallTime: photo.wallTime)
  let inferred: Int64? =
    if photo.offsetMinutes == nil, let inferredOffsetMinutes, let localMs {
      localMs - Int64(inferredOffsetMinutes) * 60_000
    } else { nil }
  let takenAtMs = localMs == nil ? nil : photo.atMs ?? inferred
  let day = recordDayClock(
    atMs: photo.atMs, offsetMinutes: photo.offsetMinutes, wallTime: photo.wallTime)?.day
  let today = recordDayClock(atMs: nowMs, offsetMinutes: currentOffsetMinutes)?.day
  let future: Bool
  if photo.offsetMinutes == nil, let day, let today {
    future = (day.y, day.m, day.d) > (today.y, today.m, today.d)
  } else {
    future = photo.offsetMinutes != nil && (takenAtMs ?? nowMs) > nowMs
  }
  let dateUnknown = takenAtMs == nil || future
  let exif = PickedClock(
    atMs: takenAtMs ?? opened.atMs, offsetMinutes: photo.offsetMinutes, wallTime: photo.wallTime)
  let openedClock = PickedClock(atMs: opened.atMs, offsetMinutes: opened.offsetMinutes)
  let item: PickedClock
  let itemSource: PickedPhotoTimes.ItemSource
  let comparisonAtMs: Int64
  if let addition,
    dateUnknown || exif.atMs > (addition.wasCurrent ? nowMs : min(nowMs, addition.last.atMs))
      || (exif.atMs < addition.first.atMs && !withinMealTime(exif.atMs, addition.first.atMs))
      || !sameMealDay(exif.capture, addition.first.capture)
  {
    item = addition.wasCurrent ? openedClock : addition.last
    itemSource = addition.wasCurrent ? .opened : .meal
    comparisonAtMs = item.atMs
  } else if dateUnknown {
    item = openedClock
    itemSource = .opened
    comparisonAtMs = item.atMs
  } else if let inferred, inferred > nowMs {
    item = .init(atMs: opened.atMs, offsetMinutes: photo.offsetMinutes, wallTime: photo.wallTime)
    itemSource = .exif
    comparisonAtMs = nowMs
  } else {
    item = exif
    itemSource = .exif
    comparisonAtMs = item.atMs
  }
  return .init(
    photo: photo, photoSource: localMs == nil ? .unknown : .exif, item: item,
    itemSource: itemSource,
    comparisonAtMs: comparisonAtMs, takenAtMs: takenAtMs,
    countsAsLatest: addition?.wasCurrent ?? true)
}

public struct AddedPickedItemOrder: Decodable, Sendable {
  public let id: String
  public let atMs: Int64
  public let takenAtMs: Int64?
  public let selectionIndex: Int

  public init(id: String, atMs: Int64, takenAtMs: Int64?, selectionIndex: Int) {
    self.id = id
    self.atMs = atMs
    self.takenAtMs = takenAtMs
    self.selectionIndex = selectionIndex
  }
}

/// Orders one meal for display and ID issuance. New IDs follow existing IDs at the same instant.
public func orderPickedMealItems(
  existing: [(id: String, atMs: Int64)], added: [AddedPickedItemOrder]
) -> [String] {
  let items =
    existing.map { (id: $0.id, atMs: $0.atMs, added: nil as AddedPickedItemOrder?) }
    + added.map { (id: $0.id, atMs: $0.atMs, added: Optional($0)) }
  return items.sorted { a, b in
    if a.atMs != b.atMs { return a.atMs < b.atMs }
    switch (a.added, b.added) {
    case (let a?, let b?):
      if a.takenAtMs != b.takenAtMs {
        guard let aTime = a.takenAtMs else { return false }
        guard let bTime = b.takenAtMs else { return true }
        return aTime < bTime
      }
      return (a.selectionIndex, a.id) < (b.selectionIndex, b.id)
    case (nil, _?): return true
    case (_?, nil): return false
    case (nil, nil): return a.id < b.id
    }
  }.map(\.id)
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
