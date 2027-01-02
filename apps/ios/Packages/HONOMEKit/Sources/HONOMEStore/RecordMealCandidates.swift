import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

/// The recorded input for assigning picked photos to meals.
public struct RecordMealCandidates: Sendable {
  public let items: [MealItem]
  public let mergedMealIDs: Set<String>
}

extension RecordStorage {
  /// Reads the complete meals near the photos' effective capture days.
  public func pickedMealCandidates(for photos: [PickedMealPhoto]) throws -> RecordMealCandidates {
    try access { store in
      try store.read { db, _ in try store.pickedMealCandidates(db, photos: photos) }
    }
  }

  /// Reads known offsets on the local days where a photo needs an estimate.
  public func pickedPhotoOffsetReferences(for photos: [PhotoOffsetInput]) throws
    -> [PhotoOffsetReference]
  {
    try access { store in
      try store.read { db, _ in try store.pickedPhotoOffsetReferences(db, photos: photos) }
    }
  }

  /// Captures whether the resolved destination was current when the page opened.
  public func pickedAdditionWindow(mealID: UUID, opened: PickedClock) throws
    -> PickedAdditionWindow?
  {
    try access { store in
      try store.read { db, _ in try store.pickedAdditionWindow(db, mealID: mealID, opened: opened) }
    }
  }
}

extension RecordStore {
  // A later attachment must not change the dish's creation order.
  static let creationPhotoDigest =
    "coalesce(source.original_sha256, original.sha256) AS original_sha256"
  static let creationPhotoJoins = """
    LEFT JOIN item_photos created ON created.account_id = i.account_id
      AND created.item_id = i.item_id AND created.save_id = i.save_id AND created.ordinal = 0
    LEFT JOIN photos original ON original.account_id = created.account_id
      AND original.photo_id = created.photo_id
    LEFT JOIN photo_sources source ON source.account_id = created.account_id
      AND source.photo_id = created.photo_id
    """

  private enum MealCandidateScope {
    case meals(Set<String>)
    case latest(through: Int64)
  }

  private struct CandidateRow {
    let item: MealItem
    let savedMealID: String
  }

  /// Projects saved data and the arrangement overlay before the domain rules are applied.
  private func mealCandidates(_ db: Database, scope: MealCandidateScope) throws
    -> some Cursor<CandidateRow>
  {
    let source: String
    let condition: String
    let arguments: StatementArguments
    switch scope {
    case .meals(let meals):
      // Constrain both arms before loading the complete meals, including grouped originals.
      source = """
        FROM (
          SELECT a.account_id, a.item_id, a.meal_id, a.lead_id FROM arranged_items a
          WHERE a.account_id = :owner AND a.meal_id IN (SELECT value FROM json_each(:meals))
          UNION ALL
          SELECT s.account_id, s.item_id, s.meal_id, s.item_id AS lead_id FROM memberships s
          WHERE s.account_id = :owner AND s.meal_id IN (SELECT value FROM json_each(:meals))
            AND NOT EXISTS (SELECT 1 FROM arranged_items a
              WHERE a.account_id = s.account_id AND a.item_id = s.item_id)
        ) m
        CROSS JOIN items i USING (account_id, item_id)
        """
      condition = "1"
      arguments = ["owner": owner, "meals": try arrangementKeys(meals)]
    case .latest(let through):
      source = """
        FROM items i INDEXED BY items_by_capture
        CROSS JOIN record_memberships m USING (account_id, item_id)
        """
      condition = "i.account_id = :owner AND i.at <= :through AND m.lead_id = m.item_id"
      arguments = ["owner": owner, "through": through]
    }
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT m.meal_id, m.lead_id, i.item_id, i.at, i.offset_min, i.wall_time, i.saved_at,
          saved.meal_id AS saved_meal_id, saved.basis, saved.counts_as_latest,
          \(Self.creationPhotoDigest), l.lat, l.lon, l.accuracy_m, l.measured_at, l.source, l.reduced
        \(source)
        CROSS JOIN memberships saved USING (account_id, item_id, save_id)
        \(Self.creationPhotoJoins)
        \(Self.itemLocationJoin)
        WHERE \(condition) AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
        ) ORDER BY i.at DESC, i.item_id DESC
        """, arguments: arguments)
    return rows.map { row in
      let item = MealItem(
        id: row["item_id"], mealId: row["meal_id"],
        capture: .init(
          atMs: row["at"], offsetMinutes: row["offset_min"],
          position: try positionFromRow(row)?.point, wallTime: row["wall_time"]),
        savedAtMs: row["saved_at"], originalSha256: row["original_sha256"], removed: false,
        countsAsLatest: row["counts_as_latest"], leadId: row["lead_id"], basis: row["basis"])
      return CandidateRow(item: item, savedMealID: row["saved_meal_id"])
    }
  }

  func latestMealAnchor(_ db: Database, through atMs: Int64) throws -> MealAnchor? {
    let rows = try mealCandidates(db, scope: .latest(through: atMs))
    return try latestMealItem { try rows.next()?.item.anchor }
  }

  private func mergedCandidateMeals(_ db: Database, rows: [CandidateRow], links: MealLinks)
    throws -> Set<String>
  {
    var links = links
    let meals = Set(rows.map(\.item.mealId))
    var merged = meals.filter { links.sources(for: $0).placeOrder.count > 1 }
    let savedMerged = rows.filter {
      $0.item.basis == PickRecordBodyMembershipBasis.merged.rawValue
        && !merged.contains($0.item.mealId)
        && links.target($0.savedMealID) == $0.item.mealId
    }
    guard !savedMerged.isEmpty else { return merged }
    // The overlay can disappear if a dish was moved out and then moved back.
    let reassigned = try Set(
      String.fetchAll(
        db,
        sql: """
          SELECT DISTINCT member.value FROM arrangements a
          CROSS JOIN json_each(CAST(a.body AS TEXT), '$.items') member
          WHERE a.account_id = :owner AND json_extract(CAST(a.body AS TEXT), '$.action') IN ('split', 'move')
            AND member.value IN (SELECT value FROM json_each(:items))
          """, arguments: ["owner": owner, "items": arrangementKeys(savedMerged.map(\.item.id))]))
    merged.formUnion(
      savedMerged.lazy.filter { !reassigned.contains($0.item.id) }.map(\.item.mealId))
    return merged
  }

  func mealCandidates(_ db: Database, meals: Set<String>, links: MealLinks? = nil) throws
    -> RecordMealCandidates
  {
    guard !meals.isEmpty else { return .init(items: [], mergedMealIDs: []) }
    let rows = try Array(mealCandidates(db, scope: .meals(meals)))
    guard !rows.isEmpty else { return .init(items: [], mergedMealIDs: []) }
    let merged = try mergedCandidateMeals(
      db, rows: rows, links: links ?? arrangementMealLinks(db))
    return .init(items: rows.map(\.item), mergedMealIDs: merged)
  }

  func pickedMealCandidates(_ db: Database, photos: [PickedMealPhoto]) throws
    -> RecordMealCandidates
  {
    let days = CandidateDays(
      photos.compactMap {
        let capture = $0.capture
        return candidateDay(
          atMs: capture.atMs, offset: capture.offsetMinutes, wallTime: capture.wallTime)
      }, neighboringDays: true)
    let rows = try candidateDayRows(db, days: days, offsetReferences: false)
    return try mealCandidates(db, meals: Set(rows.map { $0["meal_id"] as String }))
  }

  func pickedPhotoOffsetReferences(_ db: Database, photos: [PhotoOffsetInput]) throws
    -> [PhotoOffsetReference]
  {
    let days = CandidateDays(
      photos.compactMap {
        guard $0.offsetMinutes == nil, !$0.isInJapan else { return nil }
        return recordDayClock(atMs: nil, offsetMinutes: nil, wallTime: $0.wallTime)?.day
      })
    return try candidateDayRows(db, days: days, offsetReferences: true).map {
      .init(atMs: $0["at"], offsetMinutes: $0["offset_min"], wallTime: $0["wall_time"])
    }
  }

  static func candidateDaySQL(offsetReferences: Bool) -> String {
    let filter = offsetReferences ? "i.offset_min IS NOT NULL" : "m.lead_id = m.item_id"
    return """
      SELECT i.at, i.offset_min, i.wall_time, m.meal_id
      FROM items i INDEXED BY items_by_capture
      CROSS JOIN record_memberships m USING (account_id, item_id)
      WHERE i.account_id = ? AND i.at >= ? AND i.at < ? AND \(filter) AND NOT EXISTS (
        SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
      )
      """
  }

  private func candidateDayRows(
    _ db: Database, days: CandidateDays, offsetReferences: Bool
  ) throws -> [Row] {
    let sql = Self.candidateDaySQL(offsetReferences: offsetReferences)
    return try days.utcRanges.flatMap { range in
      try Row.fetchAll(db, sql: sql, arguments: [owner, range.lowerBound, range.upperBound])
        .filter { row in
          candidateDay(atMs: row["at"], offset: row["offset_min"], wallTime: row["wall_time"])
            .map(days.localDays.contains) ?? false
        }
    }
  }

  func pickedAdditionWindow(_ db: Database, mealID: UUID, opened: PickedClock) throws
    -> PickedAdditionWindow?
  {
    var links = try arrangementMealLinks(db)
    let meal = links.target(mealID.recordKey)
    let latest = try latestMealAnchor(db, through: .max)
    let wasCurrent =
      currentBandMeal(latest, nowMs: opened.atMs, offset: opened.offsetMinutes) == meal
    return try pickedAdditionWindow(db, meal: meal, wasCurrent: wasCurrent)
  }

  /// Reads fresh bounds separately from the current status captured when the page opened.
  func pickedAdditionWindow(_ db: Database, meal: String, wasCurrent: Bool) throws
    -> PickedAdditionWindow?
  {
    let rows = try mealCandidates(db, scope: .meals([meal]))
    var first: PickedClock?
    var last: PickedClock?
    while let item = try rows.next()?.item {
      guard item.leadId == item.id else { continue }
      let clock = PickedClock(
        atMs: item.atMs, offsetMinutes: item.capture.offsetMinutes, wallTime: item.capture.wallTime)
      first = clock
      if last == nil { last = clock }
    }
    guard let first, let last else { return nil }
    return .init(wasCurrent: wasCurrent, first: first, last: last)
  }
}

private func candidateDay(atMs: Int64, offset: Int?, wallTime: String?) -> DayKey? {
  recordDayClock(atMs: atMs, offsetMinutes: offset, wallTime: wallTime)?.day
    ?? dayOf(atMs: atMs, offsetMinutes: 0)
}

/// Keeps disjoint local days separate and converts each into a bounded capture-index search.
private struct CandidateDays {
  private static let dayMs: Int64 = 86_400_000
  let localDays: Set<DayKey>
  let utcRanges: [Range<Int64>]

  init(_ days: [DayKey], neighboringDays: Bool = false) {
    let starts = Set(days.compactMap(Self.localStart))
    let localStarts =
      neighboringDays
      ? Set(starts.flatMap { [$0 - Self.dayMs, $0, $0 + Self.dayMs] }) : starts
    localDays = Set(days).union(localStarts.compactMap { dayOf(atMs: $0, offsetMinutes: 0) })
    var ranges: [Range<Int64>] = []
    for start in localStarts.sorted() {
      let lower = start - Int64(recordOffsetMinuteRange.upperBound) * 60_000
      let upper = start + Self.dayMs - Int64(recordOffsetMinuteRange.lowerBound) * 60_000
      if let last = ranges.last, lower <= last.upperBound {
        ranges[ranges.count - 1] = last.lowerBound..<upper
      } else {
        ranges.append(lower..<upper)
      }
    }
    utcRanges = ranges
  }

  static func localStart(_ day: DayKey) -> Int64? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(from: .init(year: day.y, month: day.m, day: day.d, hour: dayStartHour))
      .map { Int64(($0.timeIntervalSince1970 * 1_000).rounded()) }
  }
}
