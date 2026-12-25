import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

extension RecordStore {
  /// Loads the specific decision displayed, even if a concurrent decision now wins.
  func readDecision(_ db: Database, id: String, meal: String) throws -> PlaceRecordBody {
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT * FROM place_decisions WHERE account_id = ? AND decision_id = ? AND meal_id = ?
          """, arguments: [owner, id, meal]),
      let kind = PlaceRecordBodyDecisionKind(rawValue: row["kind"]),
      let origin = PlaceRecordBodyDecisionOrigin(rawValue: row["origin"]),
      let surface = PlaceRecordBodyDecisionSurface(rawValue: row["surface"])
    else { throw RecordStoreError.staleRevision }
    let shopID: String? = row["shop_id"]
    let region = try regionFromRow(row)
    guard (kind == .shop) == (shopID != nil), (kind == .region) == (region != nil) else {
      throw RecordStoreError.invalidSave
    }
    let selectedAt = recordDate(row["selected_at"])
    let save: String? = row["save_id"]
    return .init(
      owner: owner, op: id, changedAt: selectedAt, saveId: save,
      decision: .init(
        decisionId: id, mealId: meal, saveId: save, kind: kind, shopId: shopID,
        region: region, origin: origin, surface: surface, selectedAt: selectedAt,
        previousId: row["previous_id"], depth: row["depth"]),
      shop: try shopID.map { try readShop(db, id: $0) })
  }

  /// Builds a region only from a complete, recognized dictionary entry.
  func regionFromRow(_ row: Row) throws -> PlaceRecordBodyDecisionRegion? {
    guard let year: Int = try row.decode(forColumn: "dataset_year"),
      let code: String = try row.decode(forColumn: "area_code"),
      let rawLevel: String = try row.decode(forColumn: "level"),
      let level = PlaceRecordBodyDecisionRegionLevel(rawValue: rawLevel),
      let name: String = try row.decode(forColumn: "original_name"),
      let label: String = try row.decode(forColumn: "label"),
      let version: String = try row.decode(forColumn: "dictionary_version")
    else { return nil }
    return .init(
      datasetYear: year, areaCode: code, level: level, originalName: name, label: label,
      dictionaryVersion: version)
  }

  /// Loads a shop's immutable registration, independently of its most recent visit.
  func readShop(_ db: Database, id: String) throws -> PlaceRecordBodyShop {
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT * FROM shops WHERE account_id = ? AND shop_id = ?
          """, arguments: [owner, id])
    else { throw RecordStoreError.staleRevision }
    return .init(
      shopId: id, name: row["name"], createdAt: recordDate(row["created_at"]),
      createdOp: row["created_op"], saveId: row["save_id"],
      position: try positionFromRow(row).map { try recordWireCopy($0.wirePosition) })
  }

  /// Decodes optional positioning columns while retaining unknown accuracy.
  func positionFromRow(_ row: Row) throws -> CapturePosition? {
    guard let lat: Double = try row.decode(forColumn: "lat"),
      let lon: Double = try row.decode(forColumn: "lon"),
      let rawSource: String = try row.decode(forColumn: "source"),
      let source = CapturePosition.Source(rawValue: rawSource),
      let reduced: Bool = try row.decode(forColumn: "reduced")
    else { return nil }
    let position = CapturePosition(
      point: .init(lat: lat, lon: lon, accuracyM: row["accuracy_m"]),
      measuredAtMs: row["measured_at"], source: source, reduced: reduced)
    return position.isValid ? position : nil
  }

  /// Adds a choice only when the displayed view represents an actual decision.
  func pairedSavePlace(
    _ db: Database, shown: RecordSaveView, viewed: PlaceRecordBody?,
    position: SaveRecordBodyLocationPosition?, meal: String, save: String, atMs: Int64
  ) throws -> PlaceRecordBody? {
    guard shown.choice != .kept, let place = shown.place else { return nil }
    return try writePlace(
      db, place: place, meal: meal, save: save, parent: viewed?.decision,
      automatic: shown.choice == .automatic, surface: shown.surface, position: position, atMs: atMs)
  }

  /// Writes and returns a decision with ancestry fixed to what the user saw.
  func writePlace(
    _ db: Database, place: RecordPlace, meal: String, save: String?,
    parent: PlaceRecordBodyDecision?, automatic: Bool, surface: PlaceRecordBodyDecisionSurface,
    position: SaveRecordBodyLocationPosition?, atMs: Int64
  ) throws -> PlaceRecordBody {
    let op = try UUID.recordID(atMs: atMs).recordKey
    let now = recordDate(atMs)
    let kind: PlaceRecordBodyDecisionKind
    var shop: PlaceRecordBodyShop?
    var region: PlaceRecordBodyDecisionRegion?
    switch place {
    case .shop(let id):
      kind = .shop
      shop = try readShop(db, id: id.recordKey)
    case .newShop(let id, let input):
      guard id.isRecordID, let name = shopName(input) else { throw RecordStoreError.invalidSave }
      kind = .shop
      let newShop = try PlaceRecordBodyShop(
        shopId: id.recordKey, name: name, createdAt: now, createdOp: op,
        saveId: save, position: position.map { try recordWireCopy($0) })
      try insertShop(db, newShop)
      shop = newShop
    case .home: kind = .home
    case .region(let value):
      kind = .region
      region = value
    case .none: kind = .none
    }
    guard !automatic || (kind == .region && parent == nil) else {
      throw RecordStoreError.invalidSave
    }
    let depth = automatic ? 0 : try nextRecordOrder(parent?.depth ?? 0)
    let decision = PlaceRecordBodyDecision(
      decisionId: op, mealId: meal, saveId: save, kind: kind, shopId: shop?.shopId, region: region,
      origin: automatic ? .auto : .user, surface: surface, selectedAt: now,
      previousId: parent?.decisionId, depth: depth)
    let order =
      try Int64.fetchOne(
        db,
        sql: """
          SELECT max(local_order) FROM place_decisions WHERE account_id = ? AND meal_id = ?
          """, arguments: [owner, meal]) ?? 0
    try db.execute(
      sql: """
        INSERT INTO place_decisions (account_id, decision_id, meal_id, save_id, kind, shop_id,
          dataset_year, area_code, level, original_name, label, dictionary_version,
          origin, surface, selected_at, previous_id, depth, local_order)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, op, meal, save, kind.rawValue, shop?.shopId, region?.datasetYear,
        region?.areaCode, region?.level.rawValue, region?.originalName, region?.label,
        region?.dictionaryVersion, decision.origin.rawValue, surface.rawValue, atMs,
        decision.previousId, depth, try nextRecordOrder(order),
      ])
    return .init(owner: owner, op: op, changedAt: now, saveId: save, decision: decision, shop: shop)
  }

  /// Inserts a new shop without modifying the registration of any existing shop.
  private func insertShop(_ db: Database, _ value: PlaceRecordBodyShop) throws {
    let p = value.position
    try db.execute(
      sql: """
        INSERT INTO shops (account_id, shop_id, name, created_at, created_op, save_id,
          lat, lon, accuracy_m, measured_at, source, reduced) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, value.shopId, value.name, recordMilliseconds(value.createdAt),
        value.createdOp, value.saveId, p?.lat, p?.lon, p?.accuracyM,
        p?.measuredAt.map(recordMilliseconds), p?.source.rawValue, p?.reduced,
      ])
  }
}

/// Increments a persisted decision counter without overflowing older data.
private func nextRecordOrder<T: FixedWidthInteger>(_ value: T) throws -> T {
  let result = value.addingReportingOverflow(1)
  guard !result.overflow else { throw RecordStoreError.invalidSave }
  return result.partialValue
}

/// The search location belongs to the record being edited or the camera at its current position.
public enum RecordShopSearch: Sendable {
  case preview(UUID)
  case sheet(UUID)
  case camera(CapturePosition?)
}

/// A list projected through the same matching rule used for completion.
public struct RecordShopOffers: Sendable {
  public let shops: [PlaceRecordBodyShop]
  public let exactMatch: UUID?
  public let newName: String?

  /// Resolves completion or the add row to a stable existing or caller-allocated shop ID.
  public func complete(newID: UUID) -> RecordPlace? {
    if let exactMatch { return .shop(exactMatch) }
    return newName.map { .newShop(id: newID, name: $0) }
  }
}

extension RecordStorage {
  /// Queries live shops and applies the domain's distance, recency, and exact-match rules.
  public func previousShops(search: RecordShopSearch, query: String) throws -> RecordShopOffers {
    try access { store in
      try store.read { db, _ in try store.shopOffers(db, search: search, query: query) }
    }
  }

  /// Changes a shown meal immediately while keeping its memberships intact.
  public func changeMealPlace(
    mealID: UUID, shownDecisionID: UUID?, place: RecordPlace, atMs: Int64
  ) throws -> UUID {
    try access {
      try $0.changeMealPlace(
        mealID: mealID, shownDecisionID: shownDecisionID, place: place, atMs: atMs)
    }
  }
}

extension RecordStore {
  /// Commits one meal-wide decision and its immutable outbound body before returning.
  func changeMealPlace(
    mealID: UUID, shownDecisionID: UUID?, place: RecordPlace, atMs: Int64,
    probe: (RecordMutationBoundary) throws -> Void = { _ in }
  ) throws -> UUID {
    let id = try write { db, _ in
      let meal = mealID.recordKey
      let items = try recordItems(db, meal: meal)
      guard !items.isEmpty else { throw RecordStoreError.notFound }
      let parent = try shownDecisionID.map { try readDecision(db, id: $0.recordKey, meal: meal) }
      let body = try writePlace(
        db, place: place, meal: meal, save: nil, parent: parent?.decision, automatic: false,
        surface: .sheet, position: items.compactMap(\.position).first?.wirePosition, atMs: atMs)
      try enqueue(
        db, body: body, op: body.op, kind: body.kind, save: nil, meal: meal,
        atMs: atMs, items: items.map { $0.id.recordKey })
      guard let id = UUID(uuidString: body.op) else { throw RecordStoreError.invalidSave }
      try probe(.beforeCommit)
      return id
    }
    try probe(.afterCommit)
    return id
  }

  /// Offers only shops currently selected by a meal with at least one live item.
  func shopOffers(_ db: Database, search: RecordShopSearch, query: String) throws
    -> RecordShopOffers
  {
    let searchPosition = try shopSearchPosition(db, search: search)
    let mealKeys = try String.fetchAll(
      db,
      sql: """
        SELECT DISTINCT d.meal_id FROM place_decisions d
        WHERE d.account_id = ? AND d.shop_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM memberships m JOIN items i USING (account_id, item_id)
          WHERE m.account_id = d.account_id AND m.meal_id = d.meal_id AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
          )
        )
        """, arguments: [owner])
    var visits: [String: (shop: PlaceRecordBodyShop, recent: Int64, known: RecordItemView?)] = [:]
    for meal in mealKeys {
      guard let shop = try decisionWinner(db, meal: meal)?.shop else { continue }
      let items = try recordItems(db, meal: meal)
      guard let latest = items.first else { continue }
      let older = visits[shop.shopId]
      let known = items.first { $0.position != nil }
      let lastKnown: RecordItemView?
      if let known, let old = older?.known {
        lastKnown = (known.atMs, known.id.recordKey) > (old.atMs, old.id.recordKey) ? known : old
      } else {
        lastKnown = known ?? older?.known
      }
      visits[shop.shopId] = (shop, max(latest.atMs, older?.recent ?? .min), lastKnown)
    }
    let projections = visits.values.map { visit in
      let registered = visit.shop.position.map {
        RecordPosition(lat: $0.lat, lon: $0.lon, accuracyM: $0.accuracyM)
      }
      return RecordShop(
        id: visit.shop.shopId, name: visit.shop.name, lastAtMs: visit.recent,
        registered: registered, lastPosition: visit.known?.position?.point)
    }
    let result = offeredShops(shops: projections, position: searchPosition, query: query)
    return .init(
      shops: result.ids.compactMap { visits[$0]?.shop },
      exactMatch: result.exactId.flatMap(UUID.init(uuidString:)),
      newName: result.exactId == nil ? shopName(query) : nil)
  }

  /// Uses known precise location, with no distance filtering during a pending measurement.
  private func shopSearchPosition(_ db: Database, search: RecordShopSearch) throws
    -> RecordPosition?
  {
    let point: CapturePosition?
    switch search {
    case .camera(let position): point = position
    case .sheet(let id):
      point = try recordItems(db, meal: id.recordKey).compactMap(\.position).first
    case .preview(let id):
      guard
        let row = try Row.fetchOne(
          db,
          sql: """
            SELECT metadata, revision FROM drafts WHERE account_id = ? AND item_id = ? AND status = 'editing'
            """, arguments: [owner, id.recordKey])
      else { return nil }
      let draft = try decodeDraft(row)
      point =
        draft.fix?.position
        ?? (draft.capture.context.position?.source == .photo
          ? draft.capture.context.position : nil)
    }
    return point?.reduced == false ? point?.point : nil
  }
}
