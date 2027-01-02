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
    return try shopFromRow(row)
  }

  /// Projects a shop from an already fetched registration row.
  private func shopFromRow(_ row: Row) throws -> PlaceRecordBodyShop {
    return .init(
      shopId: row["shop_id"], name: row["name"], createdAt: recordDate(row["created_at"]),
      createdOp: row["created_op"], saveId: row["save_id"],
      position: try positionFromRow(row).map { try recordWireCopy($0.wirePosition) })
  }

  /// Decodes optional positioning columns while retaining unknown accuracy.
  func positionFromRow(_ row: Row, prefix: String = "") throws -> CapturePosition? {
    guard let lat: Double = try row.decode(forColumn: prefix + "lat"),
      let lon: Double = try row.decode(forColumn: prefix + "lon"),
      let rawSource: String = try row.decode(forColumn: prefix + "source"),
      let source = CapturePosition.Source(rawValue: rawSource),
      let reduced: Bool = try row.decode(forColumn: prefix + "reduced")
    else { return nil }
    let position = CapturePosition(
      point: .init(lat: lat, lon: lon, accuracyM: row[prefix + "accuracy_m"]),
      measuredAtMs: row[prefix + "measured_at"], source: source, reduced: reduced)
    return position.isValid ? position : nil
  }

  /// Adds a choice only when the displayed view represents an actual decision.
  func pairedSavePlace(
    _ db: Database, selectedPlace: RecordPlace?, surface: PlaceRecordBodyDecisionSurface,
    choice: SaveRecordBodyMembershipChoice, viewed: PlaceRecordBody?,
    position: SaveRecordBodyLocationPosition?, resolvedRegion: SaveRecordBodyLocationRegion?,
    meal: String, save: String, atMs: Int64
  ) throws -> PlaceRecordBody? {
    guard choice != .kept else { return nil }
    let place: RecordPlace?
    if choice == .automatic {
      guard let resolvedRegion, try decisionWinner(db, meal: meal) == nil else { return nil }
      place = .region(try recordWireCopy(resolvedRegion))
    } else {
      place = selectedPlace
    }
    guard let place else { return nil }
    return try writePlace(
      db, place: place, meal: meal, save: save, parent: viewed?.decision,
      automatic: choice == .automatic, surface: surface, position: position, atMs: atMs)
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
      let exists =
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS(SELECT 1 FROM shops WHERE account_id = ? AND shop_id = ?)
            """, arguments: [owner, id.recordKey]) == true
      guard !exists else { throw RecordStoreError.staleRevision }
      let newShop = try PlaceRecordBodyShop(
        shopId: id.recordKey, name: name, createdAt: now, createdOp: op,
        saveId: save, position: position.map { try recordWireCopy($0) })
      try insertShop(db, newShop)
      shop = newShop
    case .home: kind = .home
    case .region(let value):
      kind = .region
      region = value
    case .noPlace: kind = .none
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
  case write(UUID)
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

/// The account's live shop visits and the position for a single place-picker session.
public struct RecordShopCatalog: Sendable {
  let shops: [String: PlaceRecordBodyShop]
  let projections: [RecordShop]
  let position: RecordPosition?

  public func name(of id: UUID) -> String? { shops[id.recordKey]?.name }

  /// Filters the already-read account data with no database access.
  public func offers(query: String) -> RecordShopOffers {
    let result = offeredShops(shops: projections, position: position, query: query)
    return .init(
      shops: result.ids.compactMap { shops[$0] },
      exactMatch: result.exactId.flatMap(UUID.init(uuidString:)),
      newName: result.exactId == nil ? shopName(query) : nil)
  }
}

extension RecordStorage {
  /// Queries live shops and applies the domain's distance, recency, and exact-match rules.
  public func previousShops(search: RecordShopSearch, query: String) throws -> RecordShopOffers {
    try previousShopCatalog(search: search).offers(query: query)
  }

  /// Reads the picker data once; call offers on the returned value as text changes.
  public func previousShopCatalog(search: RecordShopSearch) throws -> RecordShopCatalog {
    if case .write(let id) = search, let active = activeWriteMeasurement, active.itemID == id {
      return try previousShopCatalog(search: .camera(active.fix?.position))
    }
    return try access { store in
      try store.read { db, _ in try store.shopCatalog(db, search: search) }
    }
  }

  /// Changes the displayed meal only if its place and membership are still current.
  public func changeMealPlace(shown: RecordMealView, place: RecordPlace, atMs: Int64) throws -> UUID
  {
    let decisionID: UUID?
    if case .decided(let decision, _) = shown.place {
      decisionID = UUID(uuidString: decision.decisionId)
    } else {
      decisionID = nil
    }
    return try access {
      try $0.changeMealPlace(
        mealID: shown.id, shownDecisionID: decisionID, place: place, atMs: atMs,
        shownItems: Set(shown.items.map(\.id)))
    }
  }

  /// Compatibility entry point using a displayed decision ID as its precondition.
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
    shownItems: Set<UUID>? = nil, probe: (RecordMutationBoundary) throws -> Void = { _ in }
  ) throws -> UUID {
    let id = try write { db, _ in
      let meal = mealID.recordKey
      let items = try recordItems(db, meal: meal)
      guard !items.isEmpty else { throw RecordStoreError.notFound }
      let displayed = try displayedPlaceDecision(db, meal: meal)
      let parent = displayed?.decision.mealId == meal ? displayed : nil
      if case .newShop(let shopID, let input) = place,
        let parent, parent.decision.surface == .sheet,
        parent.shop?.shopId == shopID.recordKey, parent.shop?.name == shopName(input),
        parent.shop?.createdOp == parent.op,
        parent.decision.previousId == shownDecisionID?.recordKey,
        let id = UUID(uuidString: parent.op)
      {
        return id
      }
      if let shownItems, shownItems != Set(items.map(\.id)) { throw RecordStoreError.staleRevision }
      guard displayed?.op == shownDecisionID?.recordKey else {
        throw RecordStoreError.staleRevision
      }
      let liveItems = try arrangementLiveItemKeys(db, meal: meal)
      let position: CapturePosition?
      if case .newShop = place {
        position = try newShopPosition(db, items: items)
      } else {
        position = nil
      }
      let body = try writePlace(
        db, place: place, meal: meal, save: nil, parent: parent?.decision, automatic: false,
        surface: .sheet, position: position?.wirePosition, atMs: atMs)
      try enqueue(
        db, body: body, op: body.op, kind: body.kind, save: nil, meal: meal,
        atMs: atMs, items: liveItems)
      guard let id = UUID(uuidString: body.op) else { throw RecordStoreError.invalidSave }
      try probe(.beforeCommit)
      return id
    }
    try probe(.afterCommit)
    return id
  }

  /// Reads live visits and their winner candidates in account-wide batches.
  func shopCatalog(_ db: Database, search: RecordShopSearch) throws -> RecordShopCatalog {
    let position = try shopSearchPosition(db, search: search)
    let decisions = try Row.fetchAll(
      db, sql: "SELECT * FROM place_decisions WHERE account_id = ?",
      arguments: [owner])
    let byID = Dictionary(uniqueKeysWithValues: decisions.map { ($0["decision_id"] as String, $0) })
    let orders = decisions.compactMap(decisionOrder)
    let grouped = Dictionary(grouping: orders, by: \.mealId)
    let allOrders = Dictionary(uniqueKeysWithValues: orders.map { ($0.id, $0) })
    let shopRows = try Row.fetchAll(
      db,
      sql: """
        SELECT s.*, p.lat AS capture_lat, p.lon AS capture_lon, p.accuracy_m AS capture_accuracy_m,
          p.measured_at AS capture_measured_at, p.source AS capture_source, p.reduced AS capture_reduced
        FROM shops s
        LEFT JOIN item_locations p ON p.rowid = (
          \(Self.shopCaptureLocationSQL(
            selecting: "l.rowid", matching: "l.lat IS NOT NULL",
            locationOrder: "l.op <> l.save_id DESC, l.resolved_at DESC, l.op DESC"))
        )
        WHERE s.account_id = ?
        """, arguments: [owner])
    let shops = try shopRows.map(shopFromRow)
    let registrations = Dictionary(uniqueKeysWithValues: shops.map { ($0.shopId, $0) })
    let lastPositions = try shopRows.reduce(into: [String: RecordPosition]()) { positions, row in
      positions[row["shop_id"]] = try positionFromRow(row, prefix: "capture_")?.point
    }
    let visits = try Row.fetchAll(
      db,
      sql: """
        SELECT m.meal_id, i.at
        FROM record_memberships m JOIN items i USING (account_id, item_id)
        WHERE m.account_id = ? AND m.lead_id = m.item_id AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = m.account_id AND r.item_id = m.item_id
        ) ORDER BY i.at DESC, i.item_id DESC
        """, arguments: [owner])
    var shopForMeal: [String: String] = [:]
    for (meal, group) in grouped {
      // Include known wrong-meal parents so the shared rule can reject those references.
      let foreign = group.compactMap { choice -> RecordPlaceDecision? in
        guard let id = choice.previousId, let parent = allOrders[id], parent.mealId != meal else {
          return nil
        }
        return parent
      }
      if let id = winningPlace(mealID: meal, decisions: group + foreign),
        let shopID: String = byID[id]?["shop_id"], registrations[shopID] != nil
      {
        shopForMeal[meal] = shopID
      }
    }
    var mostRecent: [String: Int64] = [:]
    for row in visits {
      guard let shop = shopForMeal[row["meal_id"]] else { continue }
      if mostRecent[shop] == nil { mostRecent[shop] = row["at"] }
    }
    let projections = mostRecent.compactMap { key, time -> RecordShop? in
      guard let shop = registrations[key] else { return nil }
      let registered = shop.position.map {
        RecordPosition(lat: $0.lat, lon: $0.lon, accuracyM: $0.accuracyM)
      }
      return .init(
        id: key, name: shop.name, lastAtMs: time,
        registered: registered, lastPosition: lastPositions[key])
    }
    return .init(shops: registrations, projections: projections, position: position)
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
    case .write(let id):
      let draft = try writeDraftRow(db).flatMap { try? StoredWriteDraft.read($0) }
      point = draft?.payload.measurementItemID == id ? draft?.payload.locationFix?.position : nil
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
