import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation

/// The place displayed for a meal, with a new shop ID allocated before saving.
public enum RecordPlace: Codable, Equatable, Sendable {
  case shop(UUID)
  case newShop(id: UUID, name: String)
  case home
  case region(PlaceRecordBodyDecisionRegion)
  case noPlace

  private enum CodingKeys: String, CodingKey {
    case shop, newShop, home, region
    case noPlace = "none"
  }
}

/// The complete selection drawn by a preview. A tap must use this exact value.
public struct RecordSaveView: Equatable, Sendable {
  public let itemID: UUID
  public let revision: Int
  public let mealID: UUID
  public let action: SaveRecordBodyMembershipAction
  public let basis: SaveRecordBodyMembershipBasis
  public let rule: Int
  public let count: Int
  public let place: RecordPlace?
  public let shownDecisionID: UUID?
  public let choice: SaveRecordBodyMembershipChoice
  public let surface: PlaceRecordBodyDecisionSurface
  public let locationRevision: Int?
  public let shownLeadIDs: [UUID]

  /// Captures the meal and place the user saw at the point of saving.
  public init(
    itemID: UUID, revision: Int, mealID: UUID, action: SaveRecordBodyMembershipAction,
    basis: SaveRecordBodyMembershipBasis, count: Int, place: RecordPlace?,
    shownDecisionID: UUID?, choice: SaveRecordBodyMembershipChoice,
    surface: PlaceRecordBodyDecisionSurface = .preview, locationRevision: Int? = nil,
    shownLeadIDs: [UUID] = []
  ) {
    self.itemID = itemID
    self.revision = revision
    self.mealID = mealID
    self.action = action
    self.basis = basis
    self.rule = mealRule
    self.count = count
    self.place = place
    self.shownDecisionID = shownDecisionID
    self.choice = choice
    self.surface = surface
    self.locationRevision = locationRevision
    self.shownLeadIDs = shownLeadIDs
  }
}

/// Choices that survive a preview restart and can be filtered for a retake.
public struct RecordPreviewIntent: Codable, Equatable, Sendable {
  public enum Switch: String, Codable, Sendable { case automatic, new, join }
  public let mode: Switch
  public let selectedPlace: RecordPlace?
  public let surface: PlaceRecordBodyDecisionSurface
  public let shownJoinMealID: UUID?

  /// Keeps explicit choices separate from the current calculated candidate.
  public init(
    mode: Switch = .automatic, selectedPlace: RecordPlace? = nil,
    surface: PlaceRecordBodyDecisionSurface = .preview, shownJoinMealID: UUID? = nil
  ) {
    self.mode = mode
    self.selectedPlace = selectedPlace
    self.surface = surface
    self.shownJoinMealID = shownJoinMealID
  }

  /// Carries the displayed option from the finder into the protected preview.
  public func showingJoinTarget(_ mealID: UUID?) -> Self {
    .init(mode: mode, selectedPlace: selectedPlace, surface: surface, shownJoinMealID: mealID)
  }

  /// Changes the meal switch, clearing a place choice that would split an existing shop or home.
  /// Turning to a new meal clears a choice that only repeated the place of the meal left, and
  /// turning back clears what was chosen, so that the shown meal has its own place again.
  public func switchingMeal(to mode: Switch, joiningPlace: RecordPlace?) -> Self {
    let clear = self.mode.clearsSelection(
      switchingTo: mode, matches: selectedPlace == joiningPlace,
      conflicts: conflictsWithLockedPlace(joiningPlace))
    return .init(
      mode: mode, selectedPlace: clear ? nil : selectedPlace, surface: surface,
      shownJoinMealID: shownJoinMealID)
  }

  /// Records a hand selection independently of the previous join switch.
  public func selectingPlace(_ place: RecordPlace?, surface: PlaceRecordBodyDecisionSurface? = nil)
    -> Self
  {
    .init(
      mode: mode == .join ? .automatic : mode, selectedPlace: place,
      surface: surface ?? self.surface, shownJoinMealID: shownJoinMealID)
  }

  /// Detects an explicit choice that would split a meal with a locked shop or home.
  func conflictsWithLockedPlace(_ joiningPlace: RecordPlace?) -> Bool {
    guard let selectedPlace else { return false }
    return Self.conflictsWithLockedPlace(joiningPlace, different: selectedPlace != joiningPlace)
  }

  static func conflictsWithLockedPlace(_ joiningPlace: RecordPlace?, different: Bool) -> Bool {
    switch joiningPlace {
    case .shop, .home: different
    default: false
    }
  }

  /// Retains the person's place and explicit new-meal switch when the IDs change.
  public func forRetake() -> Self {
    .init(mode: mode == .new ? .new : .automatic, selectedPlace: selectedPlace, surface: surface)
  }
}

extension RecordPreviewIntent.Switch {
  func clearsSelection(switchingTo mode: Self, matches: Bool, conflicts: Bool) -> Bool {
    (mode == .new && self != .new && matches)
      || (mode == .join && (self == .new || conflicts))
  }

  func choice(canJoin: Bool, conflicts: Bool)
    -> (action: SaveRecordBodyMembershipAction, basis: SaveRecordBodyMembershipBasis)
  {
    if self == .new { return (.new, .switchNew) }
    guard canJoin else { return (.new, .automatic) }
    if self != .join && conflicts { return (.new, .otherPlace) }
    return (.add, self == .join ? .switchJoin : .automatic)
  }
}

extension RecordStorage {
  /// Protects the first shutter with the explicit choices already made in the camera.
  public func protect(
    _ bytes: Data, capture: CaptureContext, intent: RecordPreviewIntent, finderRegion: Region? = nil
  ) throws -> RecordDraft {
    try protect(
      bytes, capture: capture, preview: JSONEncoder().encode(intent),
      finderRegion: finderRegion?.recordRegion)
  }

  /// Applies the meal switch without turning a displayed automatic place into a hand selection.
  public func switchPreviewMeal(
    itemID: UUID, revision: Int, mode: RecordPreviewIntent.Switch, shownJoinMealID: UUID? = nil
  ) throws -> RecordDraft {
    try access { store in
      try store.updateDraft(itemID: itemID, expectedRevision: revision) { db, draft in
        let joining = try store.previewView(
          db, request: .init(capture: draft.capture.context, newMealID: itemID),
          shownJoinMealID: shownJoinMealID)
        return try JSONEncoder().encode(
          draft.previewIntent()
            .showingJoinTarget(shownJoinMealID ?? joining?.joinID)
            .switchingMeal(to: mode, joiningPlace: joining?.joiningPlace))
      }
    }
  }

  /// Applies a hand selection and lets it split a meal even after the user previously chose to join.
  public func selectPreviewPlace(
    itemID: UUID, revision: Int, place: RecordPlace?, surface: PlaceRecordBodyDecisionSurface? = nil
  ) throws -> RecordDraft {
    try access { store in
      try store.updateDraft(itemID: itemID, expectedRevision: revision) { _, draft in
        try JSONEncoder().encode(draft.previewIntent().selectingPlace(place, surface: surface))
      }
    }
  }

  /// Stores only explicit preview choices under the revision drawn by the caller.
  public func updatePreview(
    itemID: UUID, revision: Int, intent: RecordPreviewIntent
  ) throws -> RecordDraft {
    try updateDraft(
      itemID: itemID, expectedRevision: revision, preview: JSONEncoder().encode(intent))
  }

  /// Protects a replacement after the caller discards the previous draft and takes a new photo.
  public func protectRetake(
    _ bytes: Data, capture: CaptureContext, previous: RecordDraft, finderRegion: Region? = nil
  ) throws -> RecordDraft {
    guard capture.itemID != previous.capture.context.itemID,
      capture.photoID != previous.capture.context.photoID
    else { throw RecordStoreError.conflictingCapture }
    let intent = try previous.previewIntent().forRetake()
    return try protect(bytes, capture: capture, intent: intent, finderRegion: finderRegion)
  }

  /// Commits the displayed selection, even if the latest capture changed after drawing it.
  public func save(capture: CaptureContext, shown: RecordSaveView, atMs: Int64) throws -> UUID {
    guard capture.itemID == shown.itemID else { throw RecordStoreError.staleRevision }
    let save = try access { store in
      let save = try store.save(capture: capture, shown: shown, atMs: atMs)
      try? store.rememberPendingCapture(capture)
      return save
    }
    requestPreviewBackfill()
    requestOriginalRetention()
    return save
  }
}

extension RecordDraft {
  /// Reads explicit preview choices. An original recovered without them starts with defaults.
  public func previewIntent() throws -> RecordPreviewIntent {
    try preview.map { try JSONDecoder().decode(RecordPreviewIntent.self, from: $0) } ?? .init()
  }
}

extension UUID {
  var recordKey: String { uuidString.lowercased() }
  var isRecordID: Bool { uuidV7Timestamp(self) != nil }

  /// Creates a new operation identifier with the capture record's ID format.
  static func recordID(atMs: Int64) throws -> UUID {
    var generator = SystemRandomNumberGenerator()
    let random = (0..<10).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    return try uuidV7(timestampMs: atMs, randomBytes: random)
  }
}

/// Converts the database's exact integer clock into the wire date representation.
func recordDate(_ time: Int64) -> Date { Date(timeIntervalSince1970: Double(time) / 1000) }

/// Converts a wire date to the database clock.
func recordMilliseconds(_ date: Date) -> Int64 {
  Int64((date.timeIntervalSince1970 * 1000).rounded())
}

/// Translates generated wire types whose object schemas are shared by several operations.
func recordWireCopy<S: Encodable, T: Decodable>(_ value: S, as: T.Type = T.self) throws -> T {
  try APICodec.decoder().decode(T.self, from: APICodec.encoder().encode(value))
}

extension CapturePosition {
  var wirePosition: SaveRecordBodyLocationPosition {
    .init(
      lat: point.lat, lon: point.lon, accuracyM: point.accuracyM,
      measuredAt: measuredAtMs.map(recordDate), source: source == .device ? .device : .photo,
      reduced: reduced)
  }
}

extension RecordStore {
  /// Creates the ID inside the caller's write transaction, after rereading the meal.
  func nextAddedItemID(_ db: Database, meal: String, atMs: Int64, nowMs: Int64) throws -> UUID {
    let ids = try String.fetchAll(
      db,
      sql: """
        SELECT i.item_id FROM items i CROSS JOIN record_memberships m USING (account_id, item_id)
        WHERE i.account_id = ? AND i.at = ? AND m.meal_id = ? AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
        )
        """, arguments: [owner, atMs, meal])
    let items = ids.compactMap(UUID.init(uuidString:)).map { (itemId: $0, atMs: atMs) }
    return try .recordID(atMs: addedItemIdTimestamp(nowMs: nowMs, atMs: atMs, items: items))
  }

  /// Validates the shown target and writes one immutable save and its paired work.
  func save(capture: CaptureContext, shown: RecordSaveView, atMs: Int64) throws -> UUID {
    guard shown.mealID.isRecordID else { throw RecordStoreError.invalidSave }
    let saveID = try UUID.recordID(atMs: atMs)
    return try commitProtectedDraft(
      capture: capture, expectedRevision: shown.revision, saveID: saveID
    ) { db, _, draft in
      let context = draft.capture.context
      let photo = draft.capture.photo
      guard photo.byteCount <= RecordLimits.photoBytes,
        let appVersion = context.appVersion, !appVersion.isEmpty,
        let captureBuild = context.build, captureBuild > 0, let install = context.installID,
        install.uuid.6 >> 4 == 4, install.uuid.8 >> 6 == 2,
        let media = SaveRecordBodyPhotoMediaType(rawValue: photo.mediaType),
        let itemClock = SaveRecordBodyItemClockSource(rawValue: context.clockSource.rawValue),
        let photoClock = SaveRecordBodyPhotoClockSource(rawValue: context.clockSource.rawValue)
      else { throw RecordStoreError.invalidCapture }
      let drawnMeal = shown.mealID.recordKey
      var links = try arrangementMealLinks(db)
      let target = links.target(drawnMeal)
      let meal = shown.action == .add ? target : drawnMeal
      let count = try visibleDishCount(db, meal: meal)
      if shown.action == .new {
        guard count == 0, shown.count == 1, target == drawnMeal else {
          throw RecordStoreError.staleRevision
        }
      } else {
        guard try count > 0 || anyShownLeadStillLives(db, ids: shown.shownLeadIDs) else {
          throw RecordStoreError.staleRevision
        }
      }
      let winner =
        try shown.action == .add ? displayedPlaceDecision(db, meal: meal, links: links) : nil
      if shown.action == .add && meal == drawnMeal {
        let firstAutomaticDecision =
          shown.shownDecisionID == nil && winner?.decision.origin == .auto
        guard winner?.op == shown.shownDecisionID?.recordKey || firstAutomaticDecision else {
          throw RecordStoreError.staleRevision
        }
      }
      try ensureSavedMeal(db, meal: meal)
      // A decision inherited from an absorbed meal can't be an embedded copy or a parent here.
      let viewed = winner.flatMap { decision in
        decision.decision.mealId == meal
          && (meal != drawnMeal || decision.op == shown.shownDecisionID?.recordKey) ? decision : nil
      }
      let choice: SaveRecordBodyMembershipChoice =
        meal != drawnMeal && shown.choice != .selected
        ? (winner == nil ? .automatic : .kept) : shown.choice
      let save = saveID.recordKey
      let now = recordDate(atMs)
      let name = context.name
      let location = try initialLocation(db, draft: draft, save: save)
      let place = try pairedSavePlace(
        db, selectedPlace: shown.place, surface: shown.surface, choice: choice, viewed: viewed,
        position: location.position,
        resolvedRegion: winner == nil ? location.region : nil,
        meal: meal, save: save, atMs: atMs)
      let day = recordDayKey(
        atMs: context.atMs, offsetMinutes: context.offsetMinutes, wallTime: context.wallTime)
      let kept = choice == .kept ? viewed : nil
      let body = SaveRecordBody(
        owner: owner, op: save, changedAt: now, saveId: save,
        item: .init(
          at: recordDate(context.atMs), offsetMin: context.offsetMinutes,
          zone: context.timeZone, clockSource: itemClock, wallTime: context.wallTime,
          itemId: name.item, saveId: save, savedAt: now, appVersion: appVersion,
          build: captureBuild, installId: install.recordKey),
        photo: .init(
          at: recordDate(context.atMs), offsetMin: context.offsetMinutes,
          zone: context.timeZone, clockSource: photoClock, wallTime: context.wallTime,
          photoId: name.photo, sha256: photo.sha256, byteCount: photo.byteCount,
          mediaType: media, pixelW: photo.pixelWidth, pixelH: photo.pixelHeight,
          orientation: photo.orientation),
        link: .init(itemId: name.item, photoId: name.photo, saveId: save, ordinal: 0),
        membership: .init(
          itemId: name.item, op: save, mealId: meal, saveId: save,
          action: shown.action, basis: shown.basis, rule: shown.rule, dayKey: day,
          shownDecisionId: viewed?.op, choice: choice, decidedAt: now),
        location: location, pairedPlaceId: place?.op,
        shownDecision: try kept.map { try recordWireCopy($0.decision) },
        shownShop: try kept?.shop.map { try recordWireCopy($0) })
      try insertSave(db, body: body)
      try relinkMealMemoOutbox(db, meal: body.membership.mealId)
      try enqueue(
        db, body: body, op: save, kind: body.kind, save: save, meal: meal, atMs: atMs,
        items: [name.item])
      if let place {
        try enqueue(
          db, body: place, op: place.op, kind: place.kind, save: save, meal: meal,
          atMs: atMs, items: arrangementLiveItemKeys(db, meal: meal))
      }
      try saveRollJob(
        db, draft: draft, install: install.recordKey, save: save, meal: meal, atMs: atMs)
    }
  }

  /// Counts the dishes shown in the effective meal, including saves with no arrangement row.
  private func visibleDishCount(_ db: Database, meal: String) throws -> Int {
    try Int.fetchOne(
      db,
      sql: """
        SELECT count(*) FROM record_meal_items m WHERE m.account_id = ? AND m.meal_id = ?
          AND NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = m.account_id AND r.item_id = m.item_id)
        """, arguments: [owner, meal]) ?? 0
  }

  /// Concurrent partial moves can empty a drawn target while leaving its dishes alive.
  private func anyShownLeadStillLives(_ db: Database, ids: [UUID]) throws -> Bool {
    guard !ids.isEmpty else { return false }
    let keys = String(decoding: try JSONEncoder().encode(ids.map(\.recordKey)), as: UTF8.self)
    return try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM json_each(?) AS keys
          CROSS JOIN memberships m ON m.account_id = ? AND m.item_id = keys.value
          WHERE NOT EXISTS (SELECT 1 FROM removed_items r
            WHERE r.account_id = m.account_id AND r.item_id = m.item_id)
        )
        """, arguments: [keys, owner]) == true
  }

  /// Returns current members of the exact meal shown by the caller.
  func liveItemKeys(_ db: Database, meal: String) throws -> [String] {
    try String.fetchAll(
      db,
      sql: """
        SELECT m.item_id FROM memberships m
        JOIN items i USING (account_id, item_id)
        WHERE m.account_id = ? AND m.meal_id = ? AND NOT EXISTS (
          SELECT 1 FROM removed_items r WHERE r.account_id = m.account_id AND r.item_id = m.item_id
        ) ORDER BY m.item_id
        """, arguments: [owner, meal])
  }

  func ensureSavedMeal(_ db: Database, meal: String) throws {
    try db.execute(
      sql: "INSERT INTO meals VALUES (?, ?) ON CONFLICT DO NOTHING", arguments: [owner, meal])
  }

  /// Writes the normalized rows represented by a save body.
  func insertSave(
    _ db: Database, body: SaveRecordBody, batch: ArrangementProjectionBatch? = nil
  ) throws {
    try insertSavedPhotoItem(
      db, item: body.item, photo: PhotoRecord(body), ordinal: body.link.ordinal,
      membership: body.membership, location: body.location)
    try refreshArrangements(db, items: [body.item.itemId], batch: batch)
  }

  func insertSavedPhotoItem(
    _ db: Database, item: some RecordSavedItemFields, photo: PhotoRecord, ordinal: Int = 0,
    membership: some RecordSavedMembershipFields, countsAsLatest: Bool? = nil,
    location: SaveRecordBodyLocation
  ) throws {
    try insertSavedItem(db, item)
    try insertRecordPhoto(db, photo, ordinal: ordinal, itemAt: item.at)
    try insertSavedMembership(db, membership, countsAsLatest: countsAsLatest)
    try insertLocation(db, location)
  }

  func insertRecordPhoto(_ db: Database, _ record: PhotoRecord, ordinal: Int, itemAt: Date) throws {
    let photo = record.photo
    // The non-null column provides a sync sort key even when the photo has no instant.
    let sortAt = recordMilliseconds(photo.capturedAt ?? itemAt)
    try db.execute(
      sql: """
        INSERT INTO photos (account_id, photo_id, at, offset_min, zone, clock_source,
          wall_time, sha256, byte_count, media_type, pixel_w, pixel_h, orientation)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, photo_id) DO NOTHING
        """,
      arguments: [
        owner, photo.photoId, sortAt, photo.offsetMin, photo.zone,
        photo.clockSource.rawValue, photo.wallTime, photo.sha256, photo.byteCount,
        photo.mediaType.rawValue, photo.pixelW, photo.pixelH, photo.orientation,
      ])
    try db.execute(
      sql: "INSERT INTO item_photos VALUES (?, ?, ?, ?, ?)",
      arguments: [owner, record.itemID, photo.photoId, ordinal, record.saveID])
  }

  func insertSavedPhotoSource(
    _ db: Database, _ record: PhotoRecord, source: some SelectedPhotoSource
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO photo_sources (account_id, photo_id, install_id, local_id,
          original_sha256, original_type) VALUES (?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, record.photo.photoId, record.installID, source.localId,
        source.originalSha256, source.originalType,
      ])
  }

  func trackPickedOriginal(
    _ db: Database, photo: String, file: URL, saveGroup: String, atMs: Int64
  ) throws {
    try trackOriginal(photo, file: file, atMs: atMs, in: db, upload: true)
    try db.execute(
      sql: "UPDATE local_photos SET save_group = ? WHERE account_id = ? AND photo_id = ?",
      arguments: [saveGroup, owner, photo])
  }

  /// Projects the item shared by photo and written saves.
  func insertSavedItem(_ db: Database, _ item: some RecordSavedItemFields) throws {
    try db.execute(
      sql: """
        INSERT INTO items (account_id, item_id, save_id, at, offset_min, zone,
          clock_source, wall_time, saved_at, method, platform, app_version, build, install_id)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, item.itemId, item.saveId, recordMilliseconds(item.at), item.offsetMin, item.zone,
        item.clockSource.rawValue, item.wallTime, recordMilliseconds(item.savedAt),
        item.method, item.platform, item.appVersion, item.build, item.installId,
      ])
  }

  /// Projects the original membership before applying the arrangement history.
  func insertSavedMembership(
    _ db: Database, _ membership: some RecordSavedMembershipFields, countsAsLatest: Bool? = nil
  ) throws {
    try insertSavedMembership(
      db,
      fields: [
        "item_id": membership.itemId.databaseValue, "op": membership.op.databaseValue,
        "meal_id": membership.mealId.databaseValue, "save_id": membership.saveId.databaseValue,
        "action": membership.action.rawValue.databaseValue,
        "basis": membership.basis.rawValue.databaseValue, "rule": membership.rule.databaseValue,
        "day_key": membership.dayKey.databaseValue,
        "shown_decision_id": membership.shownDecisionId.databaseValue,
        "choice": membership.choice.rawValue.databaseValue,
        "decided_at": recordMilliseconds(membership.decidedAt).databaseValue,
        "counts_as_latest": countsAsLatest.databaseValue,
      ])
  }

  /// Uses the stored item clock for legacy saves and pre-v10 archived rows.
  func insertSavedMembership(
    _ db: Database, fields: [String: DatabaseValue], ignoringConflict: Bool = false
  ) throws {
    var arguments = fields
    arguments["account_id"] = owner.databaseValue
    arguments["counts_as_latest"] = fields["counts_as_latest"] ?? .null
    try db.execute(
      sql: """
        INSERT INTO memberships (account_id, item_id, op, meal_id, save_id, action, basis,
          rule, day_key, shown_decision_id, choice, decided_at, counts_as_latest)
        VALUES (:account_id, :item_id, :op, :meal_id, :save_id, :action, :basis,
          :rule, :day_key, :shown_decision_id, :choice, :decided_at,
          CASE WHEN (SELECT clock_source FROM items WHERE account_id = :account_id
            AND item_id = :item_id) = 'meal' THEN 0 ELSE coalesce(:counts_as_latest, 1) END)
        \(ignoringConflict ? "ON CONFLICT (account_id, item_id, op) DO NOTHING" : "")
        """,
      arguments: StatementArguments(arguments))
  }

  /// Writes a location observation independently of membership.
  func insertLocation(_ db: Database, _ value: SaveRecordBodyLocation) throws {
    let p = value.position
    let r = value.region
    try db.execute(
      sql: """
        INSERT INTO item_locations (account_id, item_id, op, save_id, state, lat, lon, accuracy_m,
          measured_at, source, reduced, dataset_year, area_code, level, original_name, label,
          dictionary_version, resolved_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        owner, value.itemId, value.op, value.saveId, value.state.rawValue,
        p?.lat, p?.lon, p?.accuracyM, p?.measuredAt.map(recordMilliseconds), p?.source.rawValue,
        p?.reduced, r?.datasetYear, r?.areaCode, r?.level.rawValue, r?.originalName, r?.label,
        r?.dictionaryVersion, value.resolvedAt.map(recordMilliseconds),
      ])
  }

  /// Freezes a generated contract body and its affected items for the sync worker.
  func enqueue<T: Encodable>(
    _ db: Database, body: T, op: String, kind: String, save: String?, meal: String?, atMs: Int64,
    items: [String], saveGroup: String? = nil
  ) throws {
    try enqueue(
      db, bytes: APICodec.encoder().encode(body), op: op, kind: kind, save: save,
      meal: meal, atMs: atMs, items: items, timingAtMs: atMs, saveGroup: saveGroup)
  }

  /// Enqueues an existing wire body without changing its bytes or operation identity.
  func enqueue(
    _ db: Database, bytes: Data, op: String, kind: String, save: String?, meal: String?,
    atMs: Int64,
    items: [String], timingAtMs: Int64? = nil, saveGroup: String? = nil
  ) throws {
    guard bytes.count <= RecordLimits.operationBytes, let build, build.number > 0 else {
      throw RecordStoreError.invalidSave
    }
    try db.execute(
      sql: """
        INSERT INTO outbox (account_id, op, kind, save_id, meal_id, body, enqueued_at,
          attempts, next_at, build) VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?)
        """, arguments: [owner, op, kind, save, meal, bytes, atMs, atMs, build.number])
    if let saveGroup {
      try db.execute(
        sql: "UPDATE outbox SET save_group = ? WHERE account_id = ? AND op = ?",
        arguments: [saveGroup, owner, op])
    }
    for item in items {
      try db.execute(
        sql: "INSERT INTO outbox_items VALUES (?, ?, ?)", arguments: [owner, op, item])
    }
    // Restored wire bytes can carry an old enqueue time. The local wait starts on observation.
    _ = try Self.refreshSyncTiming(
      db, owner: owner, atMs: timingAtMs ?? recordMilliseconds(.now), startingWork: true)
  }

  /// Enqueues one per-installation camera roll job unless the original could already be there.
  func saveRollJob(
    _ db: Database, draft: RecordDraft, install: String, save: String, meal: String, atMs: Int64
  ) throws {
    let photo = draft.capture.context.name.photo
    if let job = try rollJob(db, photo: photo, install: install),
      let state = RollRecordBodyState(rawValue: job["state"]),
      let finished: Int64 = job["finished_at"]
    {
      if state != .written, !(job["uncertain"] as Bool) {
        try db.execute(
          sql: """
            UPDATE roll_jobs SET intent = 'save', state = 'pending', submitted = 0,
              local_id = NULL, finished_at = NULL
            WHERE account_id = ? AND photo_id = ? AND install_id = ?
            """, arguments: [owner, photo, install])
        return
      }
      try enqueueRollResult(
        db, photo: photo, install: install, save: save, meal: meal,
        state: state, localID: state == .written ? job["local_id"] : nil,
        atMs: finished, enqueuedAtMs: atMs)
      return
    }
    guard !draft.suppressAutomaticRoll else { return }
    try db.execute(
      sql: """
        INSERT INTO roll_jobs (account_id, photo_id, install_id, intent, state, submitted, uncertain)
        VALUES (?, ?, ?, 'save', 'pending', 0, 0) ON CONFLICT DO NOTHING
        """, arguments: [owner, draft.capture.context.name.photo, install])
  }
}

/// The common item columns of a save, regardless of its source.
protocol RecordSavedItemFields {
  associatedtype Clock: RawRepresentable where Clock.RawValue == String
  var at: Date { get }
  var offsetMin: Int? { get }
  var zone: String? { get }
  var clockSource: Clock { get }
  var wallTime: String? { get }
  var itemId: String { get }
  var saveId: String { get }
  var savedAt: Date { get }
  var method: String { get }
  var platform: String { get }
  var appVersion: String { get }
  var build: Int { get }
  var installId: String { get }
}

extension SaveRecordBodyItem: RecordSavedItemFields {}
extension WriteRecordBodyItem: RecordSavedItemFields {}
extension PickRecordBodyItem: RecordSavedItemFields {}

/// Membership is projected independently of the source and its allowed wire values.
protocol RecordSavedMembershipFields {
  associatedtype Action: RawRepresentable where Action.RawValue == String
  associatedtype Basis: RawRepresentable where Basis.RawValue == String
  associatedtype Choice: RawRepresentable where Choice.RawValue == String
  var itemId: String { get }
  var op: String { get }
  var mealId: String { get }
  var saveId: String { get }
  var action: Action { get }
  var basis: Basis { get }
  var rule: Int { get }
  var dayKey: String? { get }
  var shownDecisionId: String? { get }
  var choice: Choice { get }
  var decidedAt: Date { get }
}

extension SaveRecordBodyMembership: RecordSavedMembershipFields {}
extension WriteRecordBodyMembership: RecordSavedMembershipFields {}
extension PickRecordBodyMembership: RecordSavedMembershipFields {}

func recordDayKey(atMs: Int64, offsetMinutes: Int?, wallTime: String?) -> String? {
  guard let day = recordDayClock(atMs: atMs, offsetMinutes: offsetMinutes, wallTime: wallTime)?.day
  else { return nil }
  return String(format: "%04d-%02d-%02d", day.y, day.m, day.d)
}
