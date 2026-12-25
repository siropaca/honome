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
