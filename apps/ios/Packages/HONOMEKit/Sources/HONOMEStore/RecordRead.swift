import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation

/// Input for a camera or protected preview. The caller keeps the new meal ID stable while drawing it.
public struct RecordPreviewRequest: Sendable {
  public let capture: CaptureContext
  public let newMealID: UUID
  public let cameraIntent: RecordPreviewIntent?
  public let finderRegion: Region?
  public let finderLocating: Bool

  /// A camera intent is supplied before the shutter; a preview otherwise reads its stored intent.
  public init(
    capture: CaptureContext, newMealID: UUID, cameraIntent: RecordPreviewIntent? = nil,
    finderRegion: Region? = nil, finderLocating: Bool = false
  ) {
    self.capture = capture
    self.newMealID = newMealID
    self.cameraIntent = cameraIntent
    self.finderRegion = finderRegion
    self.finderLocating = finderLocating
  }
}

/// The moment and visible record selection for an internally consistent projection.
public struct RecordReadRequest: Sendable {
  public let nowMs: Int64
  public let offsetMinutes: Int?
  public let online: Bool
  public let preview: RecordPreviewRequest?
  public let mealID: UUID?

  /// Reissue when time, time zone, connectivity, preview intent or the selected sheet changes.
  public init(
    nowMs: Int64, offsetMinutes: Int?, online: Bool, preview: RecordPreviewRequest? = nil,
    mealID: UUID? = nil
  ) {
    self.nowMs = nowMs
    self.offsetMinutes = offsetMinutes
    self.online = online
    self.preview = preview
    self.mealID = mealID
  }
}

/// Resolved state of the camera band without starting location services.
public enum RecordBand: Equatable, Sendable { case empty, current, previous }

/// A calculated place with enough information to render and edit it.
public enum RecordMealPlace: Equatable, Sendable {
  case locating
  case unknown
  case decided(PlaceRecordBodyDecision, shop: PlaceRecordBodyShop?)

  var selection: RecordPlace? {
    guard case .decided(let decision, _) = self else { return nil }
    switch decision.kind {
    case .home: return .home
    case .none: return RecordPlace.noPlace
    case .region: return decision.region.map(RecordPlace.region)
    case .shop: return decision.shopId.flatMap(UUID.init(uuidString:)).map(RecordPlace.shop)
    }
  }
}

/// A photo and the original item that owns it.
public struct RecordItemPhotoView: Equatable, Sendable {
  public let itemID: UUID
  public let photoID: UUID
  public let atMs: Int64
  public let pixelWidth: Int?
  public let pixelHeight: Int?
  public let orientation: Int?
  /// Changes when an original arrives, is replaced, or becomes unavailable.
  public let originalRevision: Int64?
  public let hasReadablePhoto: Bool
  public let isInCameraRoll: Bool
}

/// An original that will appear on its own when a group is separated.
public struct RecordItemMemberView: Equatable, Sendable {
  public let id: UUID
  public let method: ArrangementMethod
  public let name: String?
}

/// A visible item and the capture details of its lead.
public struct RecordItemView: Equatable, Sendable {
  public let id: UUID
  /// Ordered by capture time, then by the original item ID.
  public let members: [RecordItemMemberView]
  /// Ordered by member, then by the photo link's ordinal.
  public let photos: [RecordItemPhotoView]
  public let editItemID: UUID
  public let pairOp: UUID?
  public let atMs: Int64
  public let offsetMinutes: Int?
  public let wallTime: String?
  public let position: CapturePosition?
  public let locating: Bool
  public let editFields: CurrentItemFields
  let nameOp: String?
  let countsAsLatest: Bool
  let savedAtMs: Int64
  let originalSha256: String?
  let membershipBasis: String?

  public var clock: RecordDayClock? {
    recordDayClock(atMs: atMs, offsetMinutes: offsetMinutes, wallTime: wallTime)
  }

  public var isGrouped: Bool { members.count > 1 }
  public var isWrittenWithoutPhoto: Bool {
    photos.isEmpty && members.allSatisfy { $0.method == .written }
  }

  var writtenMembersWithoutPhoto: [RecordItemMemberView] {
    let photographed = Set(photos.map(\.itemID))
    return members.filter { $0.method == .written && !photographed.contains($0.id) }
  }

  var writtenMemberNames: [UUID: Data] {
    Dictionary(
      uniqueKeysWithValues: writtenMembersWithoutPhoto.compactMap { member in
        member.name.map { (member.id, Data($0.utf8)) }
      })
  }
  public var photoID: UUID? { photos.first?.photoID }
  public var originalRevision: Int64? { photos.first?.originalRevision }
  public var hasReadablePhoto: Bool { photos.first?.hasReadablePhoto ?? false }
  public var isInCameraRoll: Bool { photos.first?.isInCameraRoll ?? false }
  public var name: String? { editFields.name.value }
  public var memo: String? { editFields.memo.value }
  public var feeling: Feeling? { editFields.feeling.value }
  public var feelingAnswer: FeelingAnswer? { editFields.feeling.answer }
  public var feelingAnsweredAt: Int64? { editFields.feeling.answeredAt }
}

/// Visible meal and its unsent state. Items are newest first.
public struct RecordMealView: Equatable, Sendable {
  public let id: UUID
  public let items: [RecordItemView]
  public let place: RecordMealPlace
  public let unsentCount: Int
  public let showsUnsent: Bool
  public let visibleUnsentItemIDs: Set<UUID>
}

/// The existing-meal switch target, present even while the preview is set to a new meal.
public struct RecordJoinOption: Equatable, Sendable {
  public let mealID: UUID
  public let count: Int
  public let earlier: Bool
}

/// One read transaction supplies the band, requested sheet, preview and sign-out count.
public struct RecordSnapshot: Equatable, Sendable {
  public let band: RecordBand
  public let meal: RecordMealView?
  public let sheet: RecordMealView?
  public let today: DayKey?
  public let preview: RecordSaveView?
  public let joinOption: RecordJoinOption?
  public let previewUsesEarlierMeal: Bool
  public let previewLocating: Bool
  public let accountUnsentCount: Int
  public let refreshAtMs: Int64?
}

extension RecordStorage {
  /// Projects every visible record value from a single authenticated read.
  public func recordSnapshot(_ request: RecordReadRequest) throws -> RecordSnapshot {
    try access { store in try store.read { db, _ in try store.snapshot(db, request: request) } }
  }

  /// Observes database changes. The caller reissues the request at the returned clock boundary.
  public func observeRecords(
    _ request: RecordReadRequest,
    nowMs: @escaping @Sendable () -> Int64 = {
      Int64((Date.now.timeIntervalSince1970 * 1000).rounded())
    }
  ) throws -> AsyncValueObservation<
    RecordSnapshot
  > {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.snapshot(
          db,
          request: .init(
            nowMs: nowMs(), offsetMinutes: request.offsetMinutes, online: request.online,
            preview: request.preview, mealID: request.mealID))
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }
}

extension RecordStore {
  /// Reads visible items in reverse capture order with their originals and photo links.
  func recordItems(_ db: Database, meal: String, lead: String? = nil) throws -> [RecordItemView] {
    // Later attachments must not change the dish's creation order.
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT i.item_id, i.at, i.offset_min, i.wall_time, i.saved_at, saved.basis, saved.counts_as_latest,
          coalesce(source.original_sha256, original.sha256) AS original_sha256, l.state, m.pair_op,
          l.lat, l.lon, l.accuracy_m, l.measured_at, l.source, l.reduced,
          \(Self.itemEditColumns)
        FROM record_meal_items m JOIN items i USING (account_id, item_id)
        JOIN memberships saved USING (account_id, item_id, save_id)
        LEFT JOIN item_photos created ON created.account_id = i.account_id
          AND created.item_id = i.item_id AND created.save_id = i.save_id AND created.ordinal = 0
        LEFT JOIN photos original ON original.account_id = created.account_id
          AND original.photo_id = created.photo_id
        LEFT JOIN photo_sources source ON source.account_id = created.account_id
          AND source.photo_id = created.photo_id
        \(Self.itemLocationJoin)
        \(Self.itemEditJoins)
        WHERE m.account_id = ? AND m.meal_id = ? \(lead == nil ? "" : "AND m.item_id = ?")
          AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = m.account_id AND r.item_id = m.item_id
        ) ORDER BY i.at DESC, i.item_id DESC
        """, arguments: StatementArguments([owner, meal] + (lead.map { [$0] } ?? []))
    )
    let pairedLeads: [String] = rows.compactMap { row in
      (row["pair_op"] as String?) == nil ? nil : row["item_id"]
    }
    let dishes = try arrangedDishes(db, leads: pairedLeads)
    let parts = try recordItemParts(db, leads: rows.map { $0["item_id"] })
    return try rows.compactMap { row in
      let key: String = row["item_id"]
      guard let id = UUID(uuidString: key), let group = parts[key] else { return nil }
      let dish = dishes[key]
      let nameOp: String? = if let dish { dish.nameOp } else { row["name_op"] }
      let editItemID =
        dish.flatMap { UUID(uuidString: $0.editItemId) }
        ?? group.photos.first?.itemID ?? id
      let position = try positionFromRow(row)
      let savedAtMs: Int64 = row["saved_at"]
      let originalSha256: String? = row["original_sha256"]
      let basis: String? = row["basis"]
      return RecordItemView(
        id: id, members: group.members, photos: group.photos,
        editItemID: editItemID,
        pairOp: (row["pair_op"] as String?).flatMap(UUID.init(uuidString:)), atMs: row["at"],
        offsetMinutes: row["offset_min"], wallTime: row["wall_time"], position: position,
        locating: (row["state"] as String?) == "pending",
        editFields: dish?.fields ?? Self.itemEditFields(row),
        nameOp: nameOp, countsAsLatest: row["counts_as_latest"],
        savedAtMs: savedAtMs, originalSha256: originalSha256, membershipBasis: basis)
    }
  }

  /// Selects the first link for a lead without reading the photo's availability.
  static let groupFaces = """
    LEFT JOIN item_photos face ON face.rowid = coalesce(
      (SELECT p.rowid FROM item_photos p
        WHERE p.account_id = i.account_id AND p.item_id = i.item_id ORDER BY p.ordinal LIMIT 1),
      CASE WHEN a.lead_id = i.item_id AND a.pair_op IS NOT NULL THEN (
        SELECT p.rowid FROM arranged_items member
        JOIN items source USING (account_id, item_id)
        JOIN item_photos p USING (account_id, item_id)
        WHERE member.account_id = i.account_id AND member.lead_id = i.item_id
          AND EXISTS (SELECT 1 FROM memberships m
            WHERE m.account_id = member.account_id AND m.item_id = member.item_id)
          AND NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = member.account_id AND r.item_id = member.item_id)
        ORDER BY source.at, source.item_id, p.ordinal LIMIT 1
      ) END)
    """

  /// The lead can be written even when a grouped camera member has an unreadable link.
  static let groupPhotoAbsence = """
    (face.photo_id IS NULL AND i.method = 'written' AND
      (a.pair_op IS NULL OR NOT EXISTS (
        SELECT 1 FROM arranged_items member
        JOIN items source USING (account_id, item_id)
        JOIN memberships m USING (account_id, item_id)
        WHERE member.account_id = i.account_id AND member.lead_id = i.item_id
          AND source.method <> 'written'
          AND NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = member.account_id AND r.item_id = member.item_id)
      ))) AS written_without_photo
    """

  static func groupFaceSource(_ row: Row) -> UUID? {
    guard (row["pair_op"] as String?) != nil else { return nil }
    return (row["photo_item_id"] as String?).flatMap(UUID.init(uuidString:))
  }

  /// Selects each item's latest location result, including pending lookups.
  static let itemLocationJoin = """
    LEFT JOIN item_locations l ON l.account_id = i.account_id AND l.item_id = i.item_id
      AND l.op = (SELECT x.op FROM item_locations x WHERE x.account_id = i.account_id AND x.item_id = i.item_id
        ORDER BY x.op <> x.save_id DESC, x.resolved_at DESC, x.op DESC LIMIT 1)
    """

  private static let itemPhotoColumns = """
    p.photo_id, f.pixel_w, f.pixel_h, f.orientation,
    o.publication_version, o.state AS original_state,
    EXISTS (SELECT 1 FROM roll_jobs j WHERE j.account_id = i.account_id AND j.photo_id = p.photo_id
      AND j.install_id = (SELECT install_id FROM install WHERE id = 1) AND j.state = 'written')
      AS in_camera_roll
    """

  private static let itemPhotoJoins = """
    LEFT JOIN item_photos p ON p.account_id = i.account_id AND p.item_id = i.item_id
    LEFT JOIN photos f ON f.account_id = p.account_id AND f.photo_id = p.photo_id
    LEFT JOIN local_photos o ON o.account_id = p.account_id AND o.photo_id = p.photo_id
    """

  private func itemPhoto(_ row: Row, itemID: UUID) -> RecordItemPhotoView? {
    guard let photoID = (row["photo_id"] as String?).flatMap(UUID.init(uuidString:)) else {
      return nil
    }
    let pixelWidth: Int? = row["pixel_w"]
    let pixelHeight: Int? = row["pixel_h"]
    let orientation: Int? = row["orientation"]
    let hasReadablePhoto =
      (row["original_state"] as String?) == "available" || hasReadableSyncPreview(photoID)
    return .init(
      itemID: itemID, photoID: photoID, atMs: row["at"],
      pixelWidth: pixelWidth, pixelHeight: pixelHeight, orientation: orientation,
      originalRevision: row["publication_version"],
      hasReadablePhoto: hasReadablePhoto,
      isInCameraRoll: row["in_camera_roll"])
  }

  private struct RecordItemParts {
    var members: [RecordItemMemberView] = []
    var photos: [RecordItemPhotoView] = []
  }

  private func recordItemParts(_ db: Database, leads: [String]) throws
    -> [String: RecordItemParts]
  {
    guard !leads.isEmpty else { return [:] }
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT keys.value AS lead_id, i.item_id, i.method, i.at, edit_name.value AS edit_name,
          \(Self.itemPhotoColumns)
        FROM json_each(:leads) AS keys
        LEFT JOIN arranged_items a ON a.account_id = :owner AND a.lead_id = keys.value
          AND a.pair_op IS NOT NULL
        JOIN items i ON i.account_id = :owner AND i.item_id = coalesce(a.item_id, keys.value)
        \(Self.itemPhotoJoins)
        \(Self.itemEditJoin("name"))
        WHERE EXISTS (
          SELECT 1 FROM memberships m WHERE m.account_id = i.account_id AND m.item_id = i.item_id
        ) AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
        ) ORDER BY i.at, i.item_id, p.ordinal
        """, arguments: ["leads": arrangementKeys(leads), "owner": owner])
    var parts: [String: RecordItemParts] = [:]
    while let row = try rows.next() {
      let lead: String = row["lead_id"]
      guard let id = UUID(uuidString: row["item_id"]),
        let method = ArrangementMethod(rawValue: row["method"])
      else { continue }
      if parts[lead]?.members.last?.id != id {
        parts[lead, default: .init()].members.append(
          .init(id: id, method: method, name: row["edit_name"]))
      }
      if let photo = itemPhoto(row, itemID: id) {
        parts[lead, default: .init()].photos.append(photo)
      }
    }
    return parts
  }

  func latestMealKey(_ db: Database, through atMs: Int64) throws -> String? {
    try latestMealAnchor(db, through: atMs)?.mealId
  }

  func latestMealAnchor(_ db: Database, through atMs: Int64) throws -> MealAnchor? {
    let rows = try Row.fetchCursor(
      db,
      sql: """
        SELECT m.meal_id, i.item_id, i.at, i.offset_min, i.wall_time, s.counts_as_latest
        FROM items i CROSS JOIN record_memberships m USING (account_id, item_id)
        JOIN memberships s USING (account_id, item_id)
        WHERE i.account_id = ? AND i.at <= ? AND m.lead_id = m.item_id AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
        ) ORDER BY i.at DESC, i.item_id DESC
        """, arguments: [owner, atMs])
    return try latestMealItem {
      try rows.next().map { row in
        MealAnchor(
          id: row["item_id"], mealId: row["meal_id"],
          capture: .init(
            atMs: row["at"], offsetMinutes: row["offset_min"], position: nil,
            wallTime: row["wall_time"]),
          countsAsLatest: row["counts_as_latest"])
      }
    }
  }

  /// Returns the shared place winner with known ancestry, including a wrong-meal parent if present.
  func decisionWinner(_ db: Database, meal: String) throws -> PlaceRecordBody? {
    let rows = try Row.fetchAll(
      db,
      sql: """
        WITH RECURSIVE ancestry(decision_id) AS (
          SELECT decision_id FROM place_decisions WHERE account_id = ? AND meal_id = ?
          UNION
          SELECT p.previous_id FROM place_decisions p JOIN ancestry a ON a.decision_id = p.decision_id
          WHERE p.account_id = ? AND p.previous_id IS NOT NULL
        )
        SELECT d.* FROM ancestry a JOIN place_decisions d USING (decision_id)
        WHERE d.account_id = ?
        """, arguments: [owner, meal, owner, owner]
    )
    let decisions = rows.compactMap(decisionOrder)
    guard let winner = winningPlace(mealID: meal, decisions: decisions) else { return nil }
    return try readDecision(db, id: winner, meal: meal)
  }

  /// Decodes the decision ordering fields used by the shared rule.
  func decisionOrder(_ row: Row) -> RecordPlaceDecision? {
    guard let origin = RecordPlaceDecision.Origin(rawValue: row["origin"]) else { return nil }
    let id: String = row["decision_id"]
    let mealID: String = row["meal_id"]
    let depth: Int = row["depth"]
    let previous: String? = row["previous_id"]
    let seq: Int64? = row["seq"]
    let order: Int64? = row["local_order"]
    return RecordPlaceDecision(
      id: id, mealId: mealID, origin: origin, depth: depth, previousId: previous,
      seq: seq, localOrder: order)
  }

  /// Counts distinct unsent items and preserves the first outstanding time across retries.
  func pendingTimes(_ db: Database) throws -> [String: Int64] {
    try Self.pendingTimes(db, owner: owner)
  }

  /// Projects a nonempty meal from the same read that supplied its pending times.
  private func mealView(
    _ db: Database, key: String, items: [RecordItemView], pending: [String: Int64],
    request: RecordReadRequest
  ) throws -> RecordMealView? {
    guard let id = UUID(uuidString: key), !items.isEmpty else { return nil }
    let waiting = items.filter { pending[$0.id.recordKey] != nil }
    let visible = showsUnsent(
      firstPendingAtMs: waiting.compactMap { pending[$0.id.recordKey] }.min(),
      nowMs: request.nowMs, online: request.online)
    let place: RecordMealPlace
    if let winner = try displayedPlaceDecision(db, meal: key) {
      place = .decided(winner.decision, shop: winner.shop)
    } else {
      place = items.contains(where: \.locating) ? .locating : .unknown
    }
    return .init(
      id: id, items: items, place: place, unsentCount: waiting.count,
      showsUnsent: visible, visibleUnsentItemIDs: visible ? Set(waiting.map(\.id)) : [])
  }

  /// Selects the domain candidate and applies only explicit changes from the preview intent.
  func previewView(
    _ db: Database, request: RecordPreviewRequest, shownJoinMealID: UUID? = nil
  ) throws
    -> (
      view: RecordSaveView, locating: Bool, joinID: UUID?, joinCount: Int,
      joiningPlace: RecordPlace?
    )?
  {
    let context: CaptureContext
    let intent: RecordPreviewIntent
    let revision: Int
    let locationRevision: Int
    let position: CapturePosition?
    let fix: RecordDraftFix?
    let finderRegion: SaveRecordBodyLocationRegion?
    if let cameraIntent = request.cameraIntent {
      intent = cameraIntent
      context = request.capture
      revision = 0
      locationRevision = 0
      position = context.position
      fix = nil
      finderRegion = request.finderRegion?.recordRegion
    } else {
      guard let entry = try draftRow(db, name: request.capture.name), entry.status == "editing"
      else { return nil }
      context = entry.draft.capture.context
      intent = try entry.draft.previewIntent()
      revision = entry.draft.revision
      locationRevision = entry.draft.locationRevision
      position = try draftPosition(db, draft: entry.draft)
      fix = entry.draft.fix
      finderRegion = entry.draft.finderRegion
    }
    let captured = RecordCapture(
      atMs: context.atMs, offsetMinutes: context.offsetMinutes, position: position?.point,
      wallTime: context.wallTime)
    let option = try mealJoiningOption(
      db, capture: captured, shownMealID: shownJoinMealID ?? intent.shownJoinMealID)
    let selection = option.meal
    let items = option.items
    let previous = option.place
    let previousPlace =
      previous.map { RecordMealPlace.decided($0.decision, shop: $0.shop).selection } ?? nil
    let choice = previewChoice(
      intent: intent, previousPlace: previousPlace, canJoin: selection != nil)
    let inherited = choice.action == .add ? previousPlace : nil
    let explicit = intent.switchingMeal(to: intent.mode, joiningPlace: previousPlace).selectedPlace
    let region = fix == nil ? finderRegion : fix?.region
    let automatic: RecordPlace? = try region.map { .region(try recordWireCopy($0)) }
    let place = explicit ?? inherited ?? automatic
    let origin: SaveRecordBodyMembershipChoice
    if explicit != nil {
      origin = .selected
    } else if choice.action == .add && previous != nil {
      origin = .kept
    } else {
      origin = .automatic
    }
    let existing = choice.action == .add ? selection.flatMap(UUID.init(uuidString:)) : nil
    let view = RecordSaveView(
      itemID: context.itemID, revision: revision, mealID: existing ?? request.newMealID,
      action: choice.action, basis: choice.basis, count: existing == nil ? 1 : items.count + 1,
      place: place,
      shownDecisionID: existing == nil ? nil : previous.flatMap { UUID(uuidString: $0.op) },
      choice: origin, surface: intent.surface, locationRevision: locationRevision,
      shownLeadIDs: existing == nil ? [] : items.map(\.id))
    let locating =
      request.cameraIntent == nil
      ? fix == nil && position?.source != .photo : request.finderLocating
    return (
      view, place == nil && locating,
      selection.flatMap(UUID.init(uuidString:)), items.count + 1, previousPlace
    )
  }

  /// Resolves the shown meal or the automatic candidate at the original input time.
  func mealJoiningOption(
    _ db: Database, capture: RecordCapture, shownMealID: UUID?
  ) throws -> (meal: String?, items: [RecordItemView], place: PlaceRecordBody?) {
    var links = try arrangementMealLinks(db)
    let candidateKey =
      try shownMealID.map { links.target($0.recordKey) } ?? latestMealKey(db, through: capture.atMs)
    let items = try candidateKey.map { try recordItems(db, meal: $0) } ?? []
    let selection: String?
    if shownMealID != nil {
      selection = items.isEmpty ? nil : candidateKey
    } else if let candidateKey {
      let merged = links.sources(for: candidateKey).placeOrder.count > 1
      selection = mealCandidate(
        capture: capture, items: domainItems(items, meal: candidateKey),
        mergedMealIDs: merged ? [candidateKey] : [])
    } else {
      selection = nil
    }
    let previous = try selection.flatMap { try displayedPlaceDecision(db, meal: $0, links: links) }
    return (selection, items, previous)
  }

  /// Supplies the domain meal rule with the bounded local query's candidates.
  private func domainItems(_ items: [RecordItemView], meal: String) -> [MealItem] {
    return items.map {
      .init(
        id: $0.id.recordKey, mealId: meal,
        capture: .init(
          atMs: $0.atMs, offsetMinutes: $0.offsetMinutes,
          position: $0.position?.point, wallTime: $0.wallTime),
        savedAtMs: $0.savedAtMs, originalSha256: $0.originalSha256, removed: false,
        countsAsLatest: $0.countsAsLatest, basis: $0.membershipBasis)
    }
  }

  /// Computes the visible choice without modifying the draft or another meal.
  func previewChoice(
    intent: RecordPreviewIntent, previousPlace: RecordPlace?, canJoin: Bool
  ) -> (action: SaveRecordBodyMembershipAction, basis: SaveRecordBodyMembershipBasis) {
    intent.mode.choice(canJoin: canJoin, conflicts: intent.conflictsWithLockedPlace(previousPlace))
  }

  /// Resolves whether the selected meal is current, including when its anchor is in the future.
  func currentBandMeal(_ anchor: MealAnchor?, nowMs: Int64, offset: Int?) -> String? {
    let now = RecordCapture(atMs: nowMs, offsetMinutes: offset, position: nil)
    guard let anchor, acceptsMealTime(now, after: anchor) else { return nil }
    return anchor.mealId
  }

  /// Produces one coherent band, preview and sheet projection.
  func snapshot(_ db: Database, request: RecordReadRequest) throws -> RecordSnapshot {
    let anchor = try latestMealAnchor(db, through: .max)
    let key = anchor?.mealId
    let items = try key.map { try recordItems(db, meal: $0) } ?? []
    let pending = try pendingTimes(db)
    let meal = try key.flatMap {
      try mealView(db, key: $0, items: items, pending: pending, request: request)
    }
    let current =
      currentBandMeal(anchor, nowMs: request.nowMs, offset: request.offsetMinutes) != nil
    let band: RecordBand = meal == nil ? .empty : (current ? .current : .previous)
    let sheet = try request.mealID.flatMap { id in
      if id == meal?.id { return meal }
      return try mealView(
        db, key: id.recordKey, items: recordItems(db, meal: id.recordKey),
        pending: pending, request: request)
    }
    let projected = try request.preview.flatMap { try previewView(db, request: $0) }
    let preview = projected?.view
    let join = projected.flatMap { projection in
      projection.joinID.map {
        RecordJoinOption(
          mealID: $0, count: projection.joinCount, earlier: band != .current || $0 != meal?.id)
      }
    }
    let pendingScopes =
      [meal, sheet].compactMap { $0 }.compactMap { view in
        view.items.compactMap { pending[$0.id.recordKey] }.min()
      } + Array(pending.values)
    return .init(
      band: band, meal: meal, sheet: sheet,
      today: dayOf(atMs: request.nowMs, offsetMinutes: request.offsetMinutes), preview: preview,
      joinOption: join,
      previewUsesEarlierMeal: preview?.action == .add
        && (band != .current || preview?.mealID != meal?.id),
      previewLocating: projected?.locating ?? false,
      accountUnsentCount: pending.count,
      refreshAtMs: refreshBoundary(request, latestAt: anchor?.atMs, pendingScopes: pendingScopes))
  }

  /// Tells the screen when clock-only changes can alter the band, day or pending icon.
  private func refreshBoundary(
    _ request: RecordReadRequest, latestAt: Int64?, pendingScopes: [Int64]
  ) -> Int64? {
    var candidates = [latestAt, latestAt.map(mealBandExpiry)]
    if request.online { candidates += pendingScopes.map { $0 + 8000 } }
    candidates.append(recordDayEnd(atMs: request.nowMs, offsetMinutes: request.offsetMinutes))
    return candidates.compactMap { $0 }.filter { $0 > request.nowMs }.min()
  }
}
