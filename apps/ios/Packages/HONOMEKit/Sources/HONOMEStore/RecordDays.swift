import Foundation
import GRDB
import HONOMEDomain

public struct RecordDayItem: Equatable, Sendable {
  public let id: UUID
  public let photoID: UUID?
  public let sourceItemID: UUID?
  public let method: ArrangementMethod
  public let isWrittenWithoutPhoto: Bool
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let wallTime: String?
}

public enum RecordDaysPlace: Equatable, Sendable {
  case unknown, noPlace, home, locating
  case region(String)
  case shop(String)
}

public struct RecordDayMeal: Equatable, Sendable {
  public let id: UUID
  public let items: [RecordDayItem]
  public let clock: RecordDayClock?
  public let place: RecordDaysPlace
  public let isCurrent: Bool
  public let memoExcerpt: String?
}

public struct RecordDaySection: Equatable, Sendable {
  public let day: DayKey
  public let meals: [RecordDayMeal]
}

public struct RecordDaysSnapshot: Equatable, Sendable {
  public let days: [RecordDaySection]
  public let undatedMeals: [RecordDayMeal]
  public let today: DayKey?
  public let refreshAtMs: Int64?
  /// Absorbed meal IDs and non-leading originals, for repairing saved review destinations.
  public let mealTargets: [String: String]
  public let dishLeads: [String: String]
}

public enum RecordPhotoState: String, Sendable {
  case protecting, awaiting, available, corrupt, cleanup, evicted
}

public struct RecordPhotoAttributes: Equatable, Sendable {
  public let photoID: UUID
  public let pixelWidth: Int
  public let pixelHeight: Int
  public let orientation: Int
  public let state: RecordPhotoState?
  public var originalAvailable: Bool { state == .available }
  public let publicationVersion: Int64?

  public static func displayAspectRatio(
    pixelWidth: Int?, pixelHeight: Int?, orientation: Int?
  ) -> Double {
    guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else { return 0.75 }
    let ratio = Double(pixelWidth) / Double(pixelHeight)
    return (5...8).contains(orientation ?? 1) ? 1 / ratio : ratio
  }
}

public struct RecordDayItemAppearance: Equatable, Sendable {
  public let itemID: UUID
  public let name: String?
  public let feelingAnswer: FeelingAnswer?
  public var feeling: Feeling? { feelingAnswer?.feeling }
  public let photo: RecordPhotoAttributes?
  public let sourceItemID: UUID?
}

public struct RecordMealReview: Equatable, Sendable {
  public let id: UUID
  public let clock: RecordDayClock?
  public let place: RecordMealPlace
  public let items: [RecordItemView]
  public let appearances: [RecordDayItemAppearance]
  public let memo: String?
  public let shopCaptureRegion: String?
}

extension RecordStorage {
  /// Reads the result before placing the review, so the list and detail use the same transaction.
  public func arrangementPresentation(_ request: RecordReadRequest) throws -> (
    days: RecordDaysSnapshot, review: RecordMealReview?, band: RecordSnapshot
  ) {
    let timeZone = TimeZone.current
    return try access { store in
      try store.read { db, _ in
        let days = try store.daysSnapshot(
          db, nowMs: request.nowMs, offset: request.offsetMinutes, timeZone: timeZone)
        let review = try request.mealID.flatMap { try store.mealReview(db, id: $0) }
        return (days, review, try store.snapshot(db, request: request))
      }
    }
  }

  public func daysSnapshot(_ request: RecordReadRequest, timeZone: TimeZone = .current) throws
    -> RecordDaysSnapshot
  {
    let store = try access { $0 }
    return try store.database.queue.read { db in
      try store.authenticate(db)
      return try store.daysSnapshot(
        db, nowMs: request.nowMs, offset: request.offsetMinutes, timeZone: timeZone)
    }
  }

  /// Tracks structural data separately from the visible photos and feelings.
  public func observeDays(
    now: @escaping @Sendable () -> Date = { .now },
    timeZone: @escaping @Sendable () -> TimeZone = { .current }
  ) throws -> AsyncThrowingStream<RecordDaysSnapshot, Error> {
    let store = try access { $0 }
    let writer = store.database.queue
    let (changes, change) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let (values, value) = AsyncThrowingStream<RecordDaysSnapshot, Error>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    let observation = DatabaseRegionObservation(
      tracking:
        SQLRequest<Row>(sql: "SELECT item_id, at, offset_min, wall_time, clock_source FROM items"),
      SQLRequest<Row>(sql: "SELECT item_id, meal_id FROM memberships"),
      SQLRequest<Row>(sql: "SELECT item_id, meal_id, lead_id, pair_op FROM arranged_items"),
      SQLRequest<Row>(sql: "SELECT item_id, photo_id, ordinal FROM item_photos"),
      SQLRequest<Row>(
        sql: "SELECT item_id, op, save_id, resolved_at, state FROM item_locations"),
      SQLRequest<Row>(sql: "SELECT item_id FROM removed_items"),
      SQLRequest<Row>(
        sql:
          "SELECT decision_id, meal_id, origin, depth, previous_id, seq, local_order, kind, shop_id, label FROM place_decisions"
      ),
      SQLRequest<Row>(sql: "SELECT shop_id, name FROM shops"),
      Table("arrangements"), Table("meal_memos"), Table("signed_in_account"), Table("auth_state"))
    // Register before the initial read. A commit while a reader has its snapshot queues another read.
    let token = observation.start(in: writer) { error in
      value.finish(throwing: error)
      change.finish()
    } onChange: { _ in
      change.yield(())
    }
    change.yield(())
    let task = Task.detached(priority: .userInitiated) {
      var last: RecordDaysSnapshot?
      do {
        for await _ in changes {
          if last != nil { try await Task.sleep(for: .milliseconds(16)) }
          let snapshot = try await writer.read { db in
            try store.authenticate(db)
            let instant = now()
            let zone = timeZone()
            return try store.daysSnapshot(
              db, nowMs: recordMilliseconds(instant),
              offset: zone.secondsFromGMT(for: instant) / 60,
              timeZone: zone)
          }
          if snapshot != last {
            value.yield(snapshot)
            last = snapshot
          }
        }
        value.finish()
      } catch {
        value.finish(throwing: error)
      }
    }
    value.onTermination = { _ in
      token.cancel()
      change.finish()
      task.cancel()
    }
    return values
  }

  public func mealSnapshot(id: UUID) throws -> RecordMealReview? {
    try access { store in try store.read { db, _ in try store.mealReview(db, id: id) } }
  }

  public func observeMeal(id: UUID) throws -> AsyncValueObservation<RecordMealReview?> {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.mealReview(db, id: id)
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  /// Supply the item IDs from the visible window and its neighboring screens.
  public func observeDayItemAppearances(itemIDs: [UUID]) throws
    -> AsyncValueObservation<[RecordDayItemAppearance]>
  {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.dayItemAppearances(db, itemIDs: itemIDs)
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }
}

extension RecordStore {
  func daysSnapshot(_ db: Database, nowMs: Int64, offset: Int?, timeZone: TimeZone) throws
    -> RecordDaysSnapshot
  {
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT m.meal_id, i.item_id, i.method, face.photo_id, face.item_id AS photo_item_id,
          a.pair_op, i.at, i.offset_min, i.wall_time, \(Self.groupPhotoAbsence)
        FROM record_memberships m JOIN items i USING (account_id, item_id)
        LEFT JOIN arranged_items a USING (account_id, item_id)
        \(Self.groupFaces)
        WHERE m.account_id = ? AND m.lead_id = m.item_id AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        ORDER BY i.at, i.item_id
        """, arguments: [owner])
    var grouped: [String: [RecordDayItem]] = [:]
    // Only a handful of items are still being looked up, so they are read on their own. Joining
    // the latest location to every item would slow the whole list down.
    let pending = try Set(
      String.fetchAll(
        db,
        sql: """
          SELECT i.item_id FROM (
            SELECT DISTINCT account_id, item_id FROM item_locations
            WHERE account_id = ? AND state = 'pending') i
          \(Self.itemLocationJoin) WHERE l.state = 'pending'
          """, arguments: [owner]))
    var locating: Set<String> = []
    while let row = try rows.next() {
      let meal: String = row["meal_id"]
      let item: String = row["item_id"]
      guard let itemID = UUID(uuidString: item),
        let method = ArrangementMethod(rawValue: row["method"])
      else { continue }
      let photo: String? = row["photo_id"]
      let at: Int64 = row["at"]
      grouped[meal, default: []].append(
        .init(
          id: itemID, photoID: photo.flatMap(UUID.init(uuidString:)),
          sourceItemID: Self.groupFaceSource(row), method: method,
          isWrittenWithoutPhoto: row["written_without_photo"], atMs: at,
          offsetMinutes: row["offset_min"], wallTime: row["wall_time"]))
      if pending.contains(item) { locating.insert(meal) }
    }
    let latest = try latestMealAnchor(db, through: .max)
    let current = currentBandMeal(latest, nowMs: nowMs, offset: offset)
    var links = try arrangementMealLinks(db)
    let places = try dayPlaces(db)
    let memos = try dayMemoExcerpts(db, liveMeals: Set(grouped.keys), links: links)
    var dated: [DayKey: [RecordDayMeal]] = [:]
    var undated: [RecordDayMeal] = []
    for (key, items) in grouped {
      let place = links.sources(for: key).placeOrder.lazy.compactMap { places[$0] }.first
      guard let id = UUID(uuidString: key), let first = items.first else { continue }
      let clock = recordDayClock(
        atMs: first.atMs, offsetMinutes: first.offsetMinutes, wallTime: first.wallTime)
      let meal = RecordDayMeal(
        id: id, items: items, clock: clock,
        place: place ?? (locating.contains(key) ? .locating : .unknown),
        isCurrent: key == current, memoExcerpt: memos[key])
      if let clock { dated[clock.day, default: []].append(meal) } else { undated.append(meal) }
    }
    let sections = dated.keys.sorted { ($0.y, $0.m, $0.d) > ($1.y, $1.m, $1.d) }.map { day in
      RecordDaySection(day: day, meals: dated[day, default: []].sorted(by: Self.dayMealPrecedes))
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let boundary = calendar.nextDate(
      after: recordDate(nowMs), matching: DateComponents(hour: dayStartHour, minute: 0, second: 0),
      matchingPolicy: .nextTime
    ).map(recordMilliseconds)
    let band = latest.map { mealBandExpiry(atMs: $0.atMs) }.flatMap { $0 > nowMs ? $0 : nil }
    let members = try Row.fetchAll(
      db,
      sql: """
        SELECT a.item_id, a.lead_id FROM arranged_items a
        WHERE a.account_id = ? AND a.lead_id <> a.item_id AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = a.account_id AND r.item_id = a.item_id)
        """, arguments: [owner])
    return .init(
      days: sections, undatedMeals: undated.sorted(by: Self.dayMealPrecedes),
      today: dayOf(atMs: nowMs, offsetMinutes: offset),
      refreshAtMs: [boundary, band].compactMap { $0 }.min(),
      mealTargets: links.targets(),
      dishLeads: Dictionary(uniqueKeysWithValues: members.map { ($0["item_id"], $0["lead_id"]) }))
  }

  private static func dayMealPrecedes(_ left: RecordDayMeal, _ right: RecordDayMeal) -> Bool {
    recordDayMealPrecedes(
      .init(
        id: left.id.recordKey, atMs: left.items[0].atMs, clock: left.clock,
        isCurrent: left.isCurrent),
      .init(
        id: right.id.recordKey, atMs: right.items[0].atMs, clock: right.clock,
        isCurrent: right.isCurrent))
  }

  private func dayMemoExcerpts(_ db: Database, liveMeals: Set<String>, links: MealLinks) throws
    -> [String: String]
  {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT meal.meal_id, substr(winner.value, 1, 256) AS prefix
        FROM (SELECT DISTINCT account_id, meal_id FROM meal_memos WHERE account_id = ?) meal
        JOIN meal_memos winner ON winner.account_id = meal.account_id AND winner.op = (
          SELECT m.op FROM meal_memos m WHERE m.account_id = meal.account_id
            AND m.meal_id = meal.meal_id ORDER BY m.changed_at DESC, m.op DESC LIMIT 1)
        WHERE winner.value IS NOT NULL AND winner.value <> ''
        """, arguments: [owner])
    let prefixes = Dictionary(
      uniqueKeysWithValues: rows.map { ($0["meal_id"] as String, $0["prefix"] as String) })
    var excerpts: [String: String] = [:]
    for meal in liveMeals {
      // A joined meal reads its memos in their order, as its page does.
      let texts = try links.sources(for: meal).memoOrder.compactMap { source in
        try prefixes[source].map { prefix in
          // The start of a memo fills the line, unless most of it is blank.
          let isCut = prefix.unicodeScalars.count == 256
          let fills = (mealMemoExcerpt(prefix)?.unicodeScalars.count ?? 0) >= 128
          return isCut && !fills
            ? try latestMealMemo(db, meal: source)?.value ?? prefix : prefix
        }
      }
      excerpts[meal] = mealMemoExcerpt(texts.joined(separator: "\n"))
    }
    return excerpts
  }

  private func dayPlaces(_ db: Database) throws -> [String: RecordDaysPlace] {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT decision_id, meal_id, origin, depth, previous_id, seq, local_order, kind, shop_id, label
        FROM place_decisions WHERE account_id = ?
        """, arguments: [owner])
    let decisions = rows.compactMap(decisionOrder)
    let all = Dictionary(uniqueKeysWithValues: decisions.map { ($0.id, $0) })
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0["decision_id"] as String, $0) })
    let shops = try Row.fetchAll(
      db, sql: "SELECT shop_id, name FROM shops WHERE account_id = ?", arguments: [owner])
    let names = Dictionary(
      uniqueKeysWithValues: shops.map { ($0["shop_id"] as String, $0["name"] as String) })
    var places: [String: RecordDaysPlace] = [:]
    for (meal, group) in Dictionary(grouping: decisions, by: \.mealId) {
      let foreign = group.compactMap { decision -> RecordPlaceDecision? in
        guard let key = decision.previousId, let parent = all[key], parent.mealId != meal else {
          return nil
        }
        return parent
      }
      guard let id = winningPlace(mealID: meal, decisions: group + foreign), let row = byID[id]
      else { continue }
      let kind: String = row["kind"]
      switch kind {
      case "none": places[meal] = .noPlace
      case "home": places[meal] = .home
      case "region":
        let label: String? = row["label"]
        places[meal] = label.map(RecordDaysPlace.region)
      case "shop":
        let shop: String? = row["shop_id"]
        places[meal] = shop.flatMap { names[$0] }.map(RecordDaysPlace.shop)
      default: break
      }
    }
    return places
  }

  func mealReview(_ db: Database, id: UUID) throws -> RecordMealReview? {
    let items = Array(try recordItems(db, meal: id.recordKey).reversed())
    guard let first = items.first else { return nil }
    let links = try arrangementMealLinks(db)
    let winner = try displayedPlaceDecision(db, meal: id.recordKey, links: links)
    let place: RecordMealPlace
    if let winner {
      place = .decided(winner.decision, shop: winner.shop)
    } else {
      place = items.contains(where: \.locating) ? .locating : .unknown
    }
    let pairFields = Dictionary(
      uniqueKeysWithValues: items.filter { $0.pairOp != nil }.map {
        ($0.id.recordKey, $0.editFields)
      })
    return .init(
      id: id, clock: first.clock,
      place: place, items: items,
      appearances: try dayItemAppearances(db, itemIDs: items.map(\.id), pairFields: pairFields),
      memo: try displayedMealMemo(db, meal: id.recordKey, links: links),
      shopCaptureRegion: try winner.flatMap { try shopCaptureRegion(db, decision: $0) })
  }

  fileprivate func dayItemAppearances(
    _ db: Database, itemIDs: [UUID], pairFields: [String: CurrentItemFields]? = nil
  ) throws
    -> [RecordDayItemAppearance]
  {
    let keys = String(decoding: try JSONEncoder().encode(itemIDs.map(\.recordKey)), as: UTF8.self)
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT i.item_id, a.pair_op, face.item_id AS photo_item_id,
          p.photo_id, p.pixel_w, p.pixel_h, p.orientation, l.state, l.publication_version,
          edit_name.value AS name,
          (SELECT value FROM item_edits e WHERE e.account_id = i.account_id AND e.item_id = i.item_id
            AND e.field = 'feeling' ORDER BY e.changed_at DESC, e.op DESC LIMIT 1) AS feeling
        FROM json_each(?) AS requested
        JOIN items i ON i.account_id = ? AND i.item_id = requested.value
        JOIN record_memberships m USING (account_id, item_id)
        LEFT JOIN arranged_items a USING (account_id, item_id)
        \(Self.groupFaces)
        LEFT JOIN photos p ON p.account_id = face.account_id AND p.photo_id = face.photo_id
        LEFT JOIN local_photos l ON l.account_id = p.account_id AND l.photo_id = p.photo_id
        \(Self.itemEditJoin("name"))
        WHERE m.lead_id = m.item_id
          AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        ORDER BY requested.key
        """, arguments: [keys, owner]
    )
    let grouped: [String: CurrentItemFields]
    if let pairFields {
      grouped = pairFields
    } else {
      let leads = rows.compactMap {
        ($0["pair_op"] as String?) != nil ? $0["item_id"] as String? : nil
      }
      grouped = try arrangedDishes(db, leads: leads).mapValues(\.fields)
    }
    return rows.compactMap { row in
      let key: String = row["item_id"]
      guard let item = UUID(uuidString: key) else { return nil }
      let photo: String? = row["photo_id"]
      let feeling =
        grouped[key]?.feeling
        ?? CurrentItemFeeling(
          answer: (row["feeling"] as String?).flatMap(FeelingAnswer.init(rawValue:)))
      return .init(
        itemID: item, name: grouped[key].map(\.name.value) ?? row["name"],
        feelingAnswer: feeling.answer,
        photo:
          photo
          .flatMap(UUID.init(uuidString:)).map { id in
            RecordPhotoAttributes(
              photoID: id, pixelWidth: row["pixel_w"], pixelHeight: row["pixel_h"],
              orientation: row["orientation"],
              state: (row["state"] as String?).flatMap(RecordPhotoState.init(rawValue:)),
              publicationVersion: row["publication_version"])
          }, sourceItemID: Self.groupFaceSource(row))
    }
  }
}
