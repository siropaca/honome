import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation

public struct RecordWriteMealSnapshot: Codable, Equatable, Sendable {
  public let mealID: UUID
  public let startedAt: Int64
  public let startedOffsetMinutes: Int?
  public let startedWallTime: String?
  public let lastAt: Int64
  public let lastOffsetMinutes: Int
  public let wasCurrent: Bool
  public let decision: PlaceRecordBodyDecision?
  public let shop: PlaceRecordBodyShop?

  public var place: RecordMealPlace { decision.map { .decided($0, shop: shop) } ?? .unknown }

  var draftShopReferences: [String] { [shop?.shopId, decision?.shopId].compactMap { $0 } }

  public init(
    mealID: UUID, startedAt: Int64, startedOffsetMinutes: Int?, lastAt: Int64,
    lastOffsetMinutes: Int, wasCurrent: Bool, decision: PlaceRecordBodyDecision?,
    shop: PlaceRecordBodyShop?, startedWallTime: String? = nil
  ) {
    self.mealID = mealID
    self.startedAt = startedAt
    self.startedOffsetMinutes = startedOffsetMinutes
    self.startedWallTime = startedWallTime
    self.lastAt = lastAt
    self.lastOffsetMinutes = lastOffsetMinutes
    self.wasCurrent = wasCurrent
    self.decision = decision
    self.shop = shop
  }
}

public struct RecordWriteDraftPayload: Codable, Equatable, Sendable {
  public struct Item: Codable, Equatable, Sendable {
    public var name: String

    public init(name: String = "") { self.name = name }
  }

  public enum Place: Codable, Equatable, Sendable {
    case shop(UUID)
    case newShop(name: String)
    case home
    case region(PlaceRecordBodyDecisionRegion)
    case noPlace
  }

  public enum Entry: Codable, Equatable, Sendable {
    case plus(currentMeal: RecordWriteMealSnapshot?)
    case add(to: RecordWriteMealSnapshot)

    public var meal: RecordWriteMealSnapshot? {
      switch self {
      case .plus(let meal): meal
      case .add(let meal): meal
      }
    }
  }

  public enum MealChoice: String, Codable, Sendable { case current, new }
  public enum Field: Codable, Equatable, Sendable {
    case name(itemIndex: Int)
    case shopName
  }

  public let openedAt: Int64
  public let offsetMinutes: Int
  public let entry: Entry
  public var items: [Item]
  public var selectedPlace: Place?
  public var mealChoice: MealChoice
  public var field: Field?
  public internal(set) var measurementItemID: UUID?
  public internal(set) var locationFix: RecordDraftFix?

  public var hasName: Bool { items.contains { !recordTrim($0.name).isEmpty } }

  public init(
    openedAt: Int64, offsetMinutes: Int, entry: Entry, items: [Item] = [.init()],
    selectedPlace: Place? = nil, mealChoice: MealChoice, field: Field? = nil,
    measurementItemID: UUID? = nil
  ) {
    self.openedAt = openedAt
    self.offsetMinutes = offsetMinutes
    self.entry = entry
    self.items = items
    self.selectedPlace = selectedPlace
    self.mealChoice = mealChoice
    self.field = field
    self.measurementItemID = measurementItemID
  }

  var previewMode: RecordPreviewIntent.Switch { mealChoice == .new ? .new : .automatic }

  /// Reads the opening copy only when the live destination has no remaining items.
  public func inheritedPlace(live: RecordWriteMealContext?) -> RecordMealPlace {
    if live?.locating == true { return .locating }
    return live?.snapshot.place ?? entry.meal?.place ?? .unknown
  }

  /// Uses the same meal switch and locked-place rules as the camera preview.
  public func joins(_ place: RecordMealPlace) -> Bool {
    joiningChoice(place).action == .add
  }

  func joiningChoice(_ place: RecordMealPlace)
    -> (action: SaveRecordBodyMembershipAction, basis: SaveRecordBodyMembershipBasis)
  {
    previewMode.choice(
      canJoin: entry.meal != nil,
      conflicts: selectedPlace?.conflicts(with: place.joiningSelection) == true)
  }

  public mutating func switchMeal(new: Bool, joiningPlace: RecordMealPlace) {
    let inherited = joiningPlace.joiningSelection
    if previewMode.clearsSelection(
      switchingTo: new ? .new : .join, matches: selectedPlace?.matches(inherited) == true,
      conflicts: selectedPlace?.conflicts(with: inherited) == true)
    {
      selectedPlace = nil
    }
    mealChoice = new ? .new : .current
  }

  var shopReferences: [String] {
    var keys = entry.meal?.draftShopReferences ?? []
    if case .shop(let id) = selectedPlace { keys.append(id.recordKey) }
    return keys
  }
}

extension RecordWriteDraftPayload.Place {
  public init(_ place: RecordPlace) {
    switch place {
    case .shop(let id): self = .shop(id)
    case .newShop(_, let name): self = .newShop(name: name)
    case .home: self = .home
    case .region(let region): self = .region(region)
    case .noPlace: self = .noPlace
    }
  }

  fileprivate func matches(_ place: RecordPlace?) -> Bool {
    place.map(Self.init) == self
  }

  fileprivate func conflicts(with place: RecordPlace?) -> Bool {
    RecordPreviewIntent.conflictsWithLockedPlace(place, different: !matches(place))
  }
}

public struct RecordWriteMealContext: Equatable, Sendable {
  public let snapshot: RecordWriteMealSnapshot
  public let join: RecordJoinOption
  /// Whether the meal has no place yet and one of its dishes is still being located.
  public let locating: Bool
}

public struct RecordWriteDraft: Equatable, Sendable {
  public let payload: RecordWriteDraftPayload
  public let revision: Int64
  public let updatedAt: Int64
}

public struct RecordWriteDraftOpening: Equatable, Sendable {
  public let draft: RecordWriteDraft?
  public let revision: Int64
  public let discardedUnreadable: Bool
}

typealias StoredWriteDraft = StoredRecordDraft<RecordWriteDraftPayload>

struct RecordWriteMeasurement {
  let itemID: UUID
  let openedAt: Int64
  var fix: RecordDraftFix?
  var editorClosed = false

  init(itemID: UUID, openedAt: Int64, fix: RecordDraftFix? = nil) {
    self.itemID = itemID
    self.openedAt = openedAt
    self.fix = fix
  }

  init?(_ payload: RecordWriteDraftPayload) {
    guard let id = payload.measurementItemID else { return nil }
    self.init(itemID: id, openedAt: payload.openedAt, fix: payload.locationFix)
  }
}

extension StoredRecordDraft where Payload == RecordWriteDraftPayload {
  static func read(_ row: Row) throws -> RecordWriteDraft {
    let payload = try readPayload(row)
    guard payload.hasName, let updatedAt: Int64 = row["updated_at"] else {
      throw RecordEditError.unreadableDraft
    }
    return .init(payload: payload, revision: row["revision"], updatedAt: updatedAt)
  }
}

extension RecordStorage {
  /// Takes a small authenticated copy of the meal before the text editor opens.
  public func writeMealContext(atMs: Int64, offsetMinutes: Int, mealID: UUID?) throws
    -> RecordWriteMealContext?
  {
    try access { store in
      try store.read { db, _ in
        try store.writeMealContext(db, atMs: atMs, offsetMinutes: offsetMinutes, mealID: mealID)
      }
    }
  }

  /// Checks the member metadata without waiting for any of the meal's photo files.
  public func canAddToMeal(_ mealID: UUID) throws -> Bool {
    try access { store in
      try store.read { db, _ in try store.writeMealItemsKnown(db, mealID: mealID) }
    }
  }

  /// Follows the original meal through edits, removal and merges while the editor is open.
  public func observeWriteMealContext(mealID: UUID, offsetMinutes: Int) throws
    -> AsyncValueObservation<RecordWriteMealContext?>
  {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.writeMealContext(
          db, atMs: recordMilliseconds(.now), offsetMinutes: offsetMinutes, mealID: mealID)
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  /// Reopens the current input without rekeying it, or consumes one unreadable-draft notice.
  public func openWriteDraft(expectedRevision: Int64? = nil) throws -> RecordWriteDraftOpening {
    let activeID = activeWriteMeasurement?.itemID
    let abandonedID = activeWriteMeasurement?.editorClosed == true ? activeID : nil
    let (opened, cancelled): (RecordWriteDraftOpening, UUID?) = try access { store in
      try store.write { db, _ in
        let row = try store.writeDraftRow(db)
        let revision: Int64 = row?["revision"] ?? 0
        if let expectedRevision { _ = try checkedDraftRevision(row, expected: expectedRevision) }
        guard let row, (row["payload"] as Data?) != nil else {
          return (
            .init(draft: nil, revision: revision, discardedUnreadable: false),
            try store.discardWriteFix(db, item: abandonedID)
          )
        }
        if let draft = try? StoredWriteDraft.read(row) {
          return (.init(draft: draft, revision: revision, discardedUnreadable: false), nil)
        }
        let next = try store.invalidateWriteDraft(
          db, expectedRevision: revision, atMs: recordMilliseconds(.now))
        return (
          .init(draft: nil, revision: next, discardedUnreadable: true),
          try store.discardWriteFix(db, item: activeID)
        )
      }
    }
    if let payload = opened.draft?.payload {
      activeWriteMeasurement = RecordWriteMeasurement(payload)
    } else if opened.discardedUnreadable || abandonedID != nil {
      activeWriteMeasurement = nil
      if let cancelled { notifyLocation(.cancelled(cancelled)) }
    }
    writeDraftIsOpen = true
    return opened
  }

  /// Releases the editor when presentation is cancelled or its input was checkpointed.
  public func closeWriteDraft() {
    writeDraftIsOpen = false
    activeWriteMeasurement?.editorClosed = true
  }

  /// Registers a new plus-entry window before the first name makes its draft recoverable.
  public func beginWriteDraftLocation(openedAt: Int64, expectedRevision: Int64) throws -> UUID {
    let active = activeWriteMeasurement
    let measurement = try access { store in
      try store.write { db, _ in
        let row = try store.writeDraftRow(db)
        _ = try checkedDraftRevision(row, expected: expectedRevision)
        guard (row?["payload"] as Data?) == nil else { throw RecordStoreError.draftBusy }
        if let active, try !store.hasRecordedWriteMeasurement(db, item: active.itemID) {
          guard active.openedAt == openedAt else { throw RecordStoreError.draftBusy }
          return active
        }
        let id = try UUID.recordID(atMs: openedAt)
        try store.persistFixWindow(
          db, item: id.recordKey, window: .init(capturedAt: recordDate(openedAt), recent: []))
        return RecordWriteMeasurement(itemID: id, openedAt: openedAt)
      }
    }
    activeWriteMeasurement = measurement
    return measurement.itemID
  }

  /// Replaces the input at the expected revision while keeping any separately delivered location.
  public func updateWriteDraft(
    _ input: RecordWriteDraftPayload, expectedRevision: Int64, updatedAt: Int64
  ) throws -> Int64 {
    let active = activeWriteMeasurement
    let result: (revision: Int64, measurement: RecordWriteMeasurement?) = try access { store in
      try store.write { db, _ in
        let row = try store.writeDraftRow(db)
        let current = try checkedDraftRevision(row, expected: expectedRevision)
        let previous = try row.flatMap { row in
          (row["payload"] as Data?) == nil ? nil : try StoredWriteDraft.read(row)
        }
        if case .add = input.entry, input.measurementItemID != nil {
          throw RecordEditError.invalidEdit
        }
        guard previous == nil || previous?.payload.measurementItemID == input.measurementItemID
        else { throw RecordEditError.staleDraftRevision }
        if let id = input.measurementItemID, previous == nil, active?.itemID != id {
          throw RecordEditError.staleDraftRevision
        }
        var input = input
        input.locationFix = previous?.payload.locationFix
        if let active, active.itemID == input.measurementItemID {
          input.locationFix = input.locationFix ?? active.fix
        }
        let measurement = RecordWriteMeasurement(input)
        if !input.hasName {
          let next =
            previous == nil
            ? current
            : try store.invalidateWriteDraft(db, expectedRevision: current, atMs: updatedAt)
          return (next, measurement)
        }
        let next = try nextDraftCounter(current)
        try store.setWriteDraft(
          db, payload: input, revision: next, updatedAt: store.nextDraftUpdate(db, atMs: updatedAt))
        return (next, measurement)
      }
    }
    if let measurement = result.measurement { activeWriteMeasurement = measurement }
    return result.revision
  }

  /// Discards the slot and any measurement still associated with the editor.
  public func discardWriteDraft(expectedRevision: Int64, atMs: Int64) throws {
    let active = activeWriteMeasurement
    let discarded = try access { store in
      try store.write { db, _ in
        let draft = try store.writeDraftRow(db).flatMap { try? StoredWriteDraft.read($0) }
        _ = try store.invalidateWriteDraft(db, expectedRevision: expectedRevision, atMs: atMs)
        return try store.discardWriteFix(
          db, item: draft?.payload.measurementItemID ?? active?.itemID)
      }
    }
    activeWriteMeasurement = nil
    closeWriteDraft()
    if let discarded { notifyLocation(.cancelled(discarded)) }
  }
}

extension RecordStore {
  func writeMealItemsKnown(_ db: Database, mealID: UUID) throws -> Bool {
    var links = try arrangementMealLinks(db)
    let meal = links.target(mealID.recordKey)
    let sources = links.sources(for: meal).placeOrder
    return try allMealItemsKnown(db, meals: sources)
  }

  fileprivate func writeMealContext(
    _ db: Database, atMs: Int64, offsetMinutes: Int, mealID: UUID?
  ) throws -> RecordWriteMealContext? {
    let capture = RecordCapture(atMs: atMs, offsetMinutes: offsetMinutes, position: nil)
    let option = try mealJoiningOption(db, capture: capture, shownMealID: mealID)
    guard let id = option.meal.flatMap(UUID.init(uuidString:)),
      let first = option.items.last, let last = option.items.first
    else { return nil }
    let anchor = try latestMealAnchor(db, through: .max)
    let current = currentBandMeal(anchor, nowMs: atMs, offset: offsetMinutes)
    let earlier = current != option.meal
    let snapshot = RecordWriteMealSnapshot(
      mealID: id, startedAt: first.atMs,
      startedOffsetMinutes: first.offsetMinutes ?? (first.wallTime == nil ? offsetMinutes : nil),
      lastAt: last.atMs, lastOffsetMinutes: last.offsetMinutes ?? offsetMinutes,
      wasCurrent: !earlier, decision: option.place?.decision, shop: option.place?.shop,
      startedWallTime: first.wallTime)
    return .init(
      snapshot: snapshot,
      join: .init(mealID: id, count: option.items.count + 1, earlier: earlier),
      locating: option.place == nil && option.items.contains(where: \.locating))
  }

  fileprivate func discardWriteFix(_ db: Database, item: UUID?) throws -> UUID? {
    guard let item, try !hasRecordedWriteMeasurement(db, item: item) else { return nil }
    try deleteFixWindow(db, item: item.recordKey)
    return item
  }

  func hasRecordedWriteMeasurement(_ db: Database, item: UUID) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (SELECT 1 FROM items WHERE account_id = :owner AND item_id = :item
          UNION ALL SELECT 1 FROM removed_items WHERE account_id = :owner AND item_id = :item)
        """, arguments: ["owner": owner, "item": item.recordKey]) == true
  }

  func writeDraftRow(_ db: Database) throws -> Row? {
    try Row.fetchOne(
      db, sql: "SELECT * FROM write_drafts WHERE account_id = ?", arguments: [owner])
  }

  /// Reads the current input for a save transaction after checking its revision.
  func writeDraftForCommit(_ db: Database, expectedRevision: Int64) throws -> RecordWriteDraft {
    let row = try writeDraftRow(db)
    _ = try checkedDraftRevision(row, expected: expectedRevision)
    guard let row, (row["payload"] as Data?) != nil else { throw RecordStoreError.notFound }
    return try StoredWriteDraft.read(row)
  }

  /// Leaves a revision tombstone. The caller owns any change to the measurement.
  func invalidateWriteDraft(_ db: Database, expectedRevision: Int64, atMs: Int64) throws -> Int64 {
    let current = try checkedDraftRevision(writeDraftRow(db), expected: expectedRevision)
    let next = try nextDraftCounter(current)
    try setWriteDraft(db, payload: nil, revision: next, updatedAt: nextDraftUpdate(db, atMs: atMs))
    return next
  }

  func setWriteDraft(
    _ db: Database, payload: RecordWriteDraftPayload?, revision: Int64, updatedAt: Int64
  ) throws {
    let bytes = try payload.map { try JSONEncoder().encode(StoredWriteDraft(payload: $0)) }
    try setWriteDraft(db, bytes: bytes, revision: revision, updatedAt: updatedAt)
  }

  func setWriteDraft(_ db: Database, bytes: Data?, revision: Int64, updatedAt: Int64?) throws {
    try db.execute(
      sql: """
        INSERT INTO write_drafts (account_id, revision, updated_at, payload) VALUES (?, ?, ?, ?)
        ON CONFLICT (account_id) DO UPDATE SET revision = excluded.revision,
          updated_at = excluded.updated_at, payload = excluded.payload
        """, arguments: [owner, revision, updatedAt, bytes])
  }

  /// Changes the measured item and its checkpoint together without reordering the draft.
  func recoverWriteDraftLocation(_ db: Database, activeItemID: UUID?, atMs: Int64) throws {
    let row = try writeDraftRow(db)
    let draft = row.flatMap { try? StoredWriteDraft.read($0) }
    var draftItem = draft?.payload.measurementItemID
    if let draft, let oldID = draftItem, oldID != activeItemID {
      let newID = try UUID.recordID(atMs: atMs)
      var payload = draft.payload
      payload.measurementItemID = newID
      try db.execute(
        sql: "UPDATE pending_fixes SET item_id = ? WHERE account_id = ? AND item_id = ?",
        arguments: [newID.recordKey, owner, oldID.recordKey])
      try setWriteDraft(
        db, payload: payload, revision: nextDraftCounter(draft.revision),
        updatedAt: draft.updatedAt)
      draftItem = newID
    }
    // A blank editor has no durable payload to resume after the process exits.
    try db.execute(
      sql: """
        DELETE FROM pending_fixes AS f WHERE f.account_id = :owner
          AND f.item_id IS NOT :draft AND f.item_id IS NOT :active
          AND NOT EXISTS (SELECT 1 FROM items i WHERE i.account_id = f.account_id AND i.item_id = f.item_id)
          AND NOT EXISTS (SELECT 1 FROM drafts d WHERE d.account_id = f.account_id AND d.item_id = f.item_id)
        """,
      arguments: [
        "owner": owner, "draft": draftItem?.recordKey, "active": activeItemID?.recordKey,
      ])
  }
}
