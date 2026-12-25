import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation

/// A terminal measurement saved on a draft before it becomes a record.
struct RecordDraftFix: Codable, Equatable, Sendable {
  let state: SaveRecordBodyLocationState
  let position: CapturePosition?
  let region: SaveRecordBodyLocationRegion?
  let atMs: Int64
}

/// A persisted window that can be returned to the foreground location tracker.
public struct RecordLocationJob: Equatable, Sendable {
  public let itemID: UUID
  public let window: FixWindow
}

extension RecordStorage {
  /// Persists the tracker checkpoint for an extant draft or a saved pending item.
  public func checkpointLocation(itemID: UUID, window: FixWindow) throws {
    try access { store in
      try store.write { db, _ in
        guard let target = try store.fixTarget(db, item: itemID.recordKey),
          recordMilliseconds(window.capturedAt) == target.atMs
        else { return }
        let previous = try store.fixWindow(db, item: itemID.recordKey)
        try store.persistFixWindow(db, item: itemID.recordKey, window: window)
        if let draft = target.draft, previous?.best != window.best {
          try store.writeDraftFix(db, draft: draft, fix: nil)
        }
      }
    }
  }

  /// Reads unfinished window budgets, including time charged before an interrupted measuring session.
  public func locationJobs(atMs: Int64) throws -> [RecordLocationJob] {
    try access { store in
      try store.read { db, owner in
        try Row.fetchAll(
          db,
          sql: """
            SELECT item_id, candidate FROM pending_fixes WHERE account_id = ? ORDER BY deadline_at, item_id
            """, arguments: [owner]
        ).compactMap { row in
          let key: String = row["item_id"]
          guard let id = UUID(uuidString: key), try store.fixTarget(db, item: key) != nil,
            let bytes: Data = try row.decode(forColumn: "candidate"),
            var window = try? JSONDecoder().decode(FixWindow.self, from: bytes)
          else { return nil }
          window.pause(at: recordDate(atMs))
          return .init(itemID: id, window: window)
        }
      }
    }
  }

  /// Applies one terminal result before or after save, ignoring results for removed records.
  public func finishLocation(itemID: UUID, status: LocationStatus, atMs: Int64) throws {
    try access { try $0.finishLocation(item: itemID.recordKey, status: status, atMs: atMs) }
  }
}

/// Serializes tracker events before handing them to record storage, without holding a database lock.
@MainActor
public final class RecordLocationSession {
  private enum Event: Sendable {
    case checkpoint(UUID, FixWindow?)
    case state(UUID, LocationStatus)
  }

  public let tracker: LocationTracker
  private let storage: RecordStorage
  private let events: Task<Void, Never>

  /// Bridges the existing tracker and injectable region resolver to the account's storage.
  public init(
    storage: RecordStorage, driver: any LocationDriving, resolver: any RegionResolving,
    time: @escaping () -> LocationTracker.Time = LocationTracker.Time.current,
    onState: @escaping (UUID, LocationStatus) -> Void = { _, _ in },
    onFinderLocation: @escaping (CaptureLocation?) -> Void = { _ in },
    onError: @escaping (any Error) -> Void
  ) {
    self.storage = storage
    let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
    self.tracker = LocationTracker(
      driver: driver, resolver: resolver, time: time,
      onState: { id, state in
        continuation.yield(.state(id, state))
        onState(id, state)
      },
      onCheckpoint: { id, window in continuation.yield(.checkpoint(id, window)) },
      onFinderLocation: onFinderLocation)
    self.events = Task {
      var denied: Set<UUID> = []
      for await event in stream {
        do {
          switch event {
          case .checkpoint(let id, .some(let window)):
            try await storage.checkpointLocation(itemID: id, window: window)
          case .checkpoint(let id, nil):
            if denied.remove(id) != nil {
              try await storage.finishLocation(
                itemID: id, status: .denied, atMs: recordMilliseconds(time().wall))
            }
          case .state(let id, .pending): denied.remove(id)
          case .state(let id, .denied): denied.insert(id)
          case .state(let id, let status):
            denied.remove(id)
            try await storage.finishLocation(
              itemID: id, status: status, atMs: recordMilliseconds(time().wall))
          }
        } catch { onError(error) }
      }
    }
  }

  deinit { events.cancel() }

  /// Continues the original windows on account recovery. The screen controls foreground and permission.
  public func resume(atMs: Int64) async throws {
    for job in try await storage.locationJobs(atMs: atMs) {
      tracker.restore(id: job.itemID, window: job.window)
    }
  }
}

extension CaptureLocation {
  var recordPosition: CapturePosition {
    .init(
      point: .init(lat: latitude, lon: longitude, accuracyM: accuracy),
      measuredAtMs: recordMilliseconds(measuredAt), source: .device, reduced: reduced)
  }
}

extension Region {
  var recordRegion: SaveRecordBodyLocationRegion {
    let wireLevel: SaveRecordBodyLocationRegionLevel
    switch level {
    case .town: wireLevel = .town
    case .groupedTown: wireLevel = .group
    case .municipality: wireLevel = .municipality
    }
    return .init(
      datasetYear: datasetYear, areaCode: areaCode, level: wireLevel,
      originalName: originalName, label: label, dictionaryVersion: dictionaryVersion)
  }
}

extension RecordStore {
  struct FixTarget {
    let atMs: Int64
    let draft: RecordDraft?
    let save: String?
    let meal: String?
  }

  /// Finds only records that can still accept a measurement.
  func fixTarget(_ db: Database, item: String) throws -> FixTarget? {
    if let row = try Row.fetchOne(
      db,
      sql: """
        SELECT metadata, revision FROM drafts WHERE account_id = ? AND item_id = ?
        AND status IN ('editing', 'recovered')
        """, arguments: [owner, item])
    {
      let draft = try decodeDraft(row)
      guard draft.fix == nil else { return nil }
      return .init(atMs: draft.capture.context.atMs, draft: draft, save: nil, meal: nil)
    }
    guard
      let row = try Row.fetchOne(
        db,
        sql: """
          SELECT i.at, i.save_id, m.meal_id FROM items i JOIN memberships m USING (account_id, item_id)
          JOIN item_locations l ON l.account_id = i.account_id AND l.item_id = i.item_id AND l.op = i.save_id
          WHERE i.account_id = ? AND i.item_id = ? AND l.state = 'pending'
          AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
          AND NOT EXISTS (SELECT 1 FROM item_locations x WHERE x.account_id = i.account_id AND x.item_id = i.item_id
            AND x.op <> i.save_id)
          """, arguments: [owner, item])
    else { return nil }
    return .init(atMs: row["at"], draft: nil, save: row["save_id"], meal: row["meal_id"])
  }

  /// Creates a recoverable wait at the time the original becomes protected.
  func seedLocation(_ db: Database, draft: RecordDraft) throws {
    let context = draft.capture.context
    let recent: [CaptureLocation]
    if let position = context.position, position.source == .device,
      let accuracy = position.point.accuracyM, let time = position.measuredAtMs,
      let fix = CaptureLocation(
        latitude: position.point.lat, longitude: position.point.lon,
        accuracy: accuracy, measuredAt: recordDate(time), reduced: position.reduced)
    {
      recent = [fix]
    } else {
      recent = []
    }
    if draft.fix == nil && context.position?.source != .photo {
      try persistFixWindow(
        db, item: context.name.item,
        window: .init(capturedAt: recordDate(context.atMs), recent: recent))
    }
  }

  /// Stores the full tracker state so its active-time and movement rules survive interruptions.
  func persistFixWindow(_ db: Database, item: String, window: FixWindow) throws {
    let budget = window.remaining(at: window.startedAt ?? window.capturedAt)
    try db.execute(
      sql: """
        INSERT INTO pending_fixes (account_id, item_id, deadline_at, remaining_ms, started_at, candidate)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, item_id) DO UPDATE SET deadline_at = excluded.deadline_at,
          remaining_ms = excluded.remaining_ms, started_at = excluded.started_at, candidate = excluded.candidate
        """,
      arguments: [
        owner, item, recordMilliseconds(window.deadline), Int64((budget * 1000).rounded()),
        window.startedAt.map(recordMilliseconds), try JSONEncoder().encode(window),
      ])
  }

  /// Reads a surviving measurement checkpoint without synthesizing a device fix.
  func fixWindow(_ db: Database, item: String) throws -> FixWindow? {
    try Data.fetchOne(
      db,
      sql: """
        SELECT candidate FROM pending_fixes WHERE account_id = ? AND item_id = ?
        """, arguments: [owner, item]
    ).flatMap { try? JSONDecoder().decode(FixWindow.self, from: $0) }
  }

  /// Resolves the most recent known draft position, including while its region is being looked up.
  func draftPosition(_ db: Database, draft: RecordDraft) throws -> CapturePosition? {
    if let fix = draft.fix { return fix.position }
    let context = draft.capture.context
    return try fixWindow(db, item: context.name.item)?.best?.recordPosition ?? context.position
  }

  /// Builds the initial save location from the current durable measurement and the original.
  func initialLocation(_ db: Database, draft: RecordDraft, save: String) throws
    -> SaveRecordBodyLocation
  {
    let context = draft.capture.context
    let position = try draftPosition(db, draft: draft)
    let state: SaveRecordBodyLocationState
    if let fix = draft.fix {
      state = fix.state
    } else if position?.source == .photo {
      state = .fixed
    } else {
      state = .pending
    }
    if state == .pending, try fixWindow(db, item: context.name.item) == nil {
      try seedLocation(db, draft: draft)
    }
    return .init(
      itemId: context.name.item, op: save, saveId: save, state: state,
      position: position?.wirePosition, region: draft.fix?.region,
      resolvedAt: draft.fix.map { recordDate($0.atMs) })
  }

  /// Finalizes a measurement and any automatic region in the same database write.
  func finishLocation(item: String, status: LocationStatus, atMs: Int64) throws {
    try write { db, _ in
      guard let target = try fixTarget(db, item: item),
        let fix = try terminalFix(db, item: item, target: target, status: status, atMs: atMs)
      else { return }
      if let draft = target.draft {
        try writeDraftFix(db, draft: draft, fix: fix)
      } else if let save = target.save, let meal = target.meal {
        try insertLateFix(db, item: item, save: save, meal: meal, fix: fix)
      }
      try db.execute(
        sql: "DELETE FROM pending_fixes WHERE account_id = ? AND item_id = ?",
        arguments: [owner, item])
    }
  }

  /// Advances the shown revision when a location change can change the displayed selection.
  func writeDraftFix(_ db: Database, draft: RecordDraft, fix: RecordDraftFix?) throws {
    guard draft.revision < Int.max else { throw RecordStoreError.staleRevision }
    let revised = RecordDraft(
      capture: draft.capture, revision: draft.revision + 1,
      preview: draft.preview, suppressAutomaticRoll: draft.suppressAutomaticRoll, fix: fix)
    try db.execute(
      sql: "UPDATE drafts SET revision = ?, metadata = ? WHERE account_id = ? AND item_id = ?",
      arguments: [
        revised.revision, try JSONEncoder().encode(revised), owner, draft.capture.context.name.item,
      ])
  }

  /// Accepts a resolved candidate only if the tracker acquired it within the persisted window.
  private func terminalFix(
    _ db: Database, item: String, target: FixTarget, status: LocationStatus, atMs: Int64
  ) throws -> RecordDraftFix? {
    switch status {
    case .pending: return nil
    case .denied: return .init(state: .denied, position: nil, region: nil, atMs: atMs)
    case .unavailable: return .init(state: .unavailable, position: nil, region: nil, atMs: atMs)
    case .located(let location, let region):
      let window = try fixWindow(db, item: item)
      guard window?.isResolving == true, window?.best == location,
        location.measuredAt <= recordDate(atMs),
        location.measuredAt <= recordDate(target.atMs).addingTimeInterval(120)
      else { return nil }
      return .init(
        state: .fixed, position: location.recordPosition, region: region?.recordRegion, atMs: atMs)
    }
  }

  /// Enqueues the late fix and, for a meal without a decision, its paired region.
  func insertLateFix(
    _ db: Database, item: String, save: String, meal: String, fix: RecordDraftFix
  ) throws {
    let op = try UUID.recordID(atMs: fix.atMs).recordKey
    let value = SaveRecordBodyLocation(
      itemId: item, op: op, saveId: save, state: fix.state,
      position: fix.position?.wirePosition, region: fix.region, resolvedAt: recordDate(fix.atMs))
    try insertLocation(db, value)
    var place: PlaceRecordBody?
    if let region = fix.region, try decisionWinner(db, meal: meal) == nil {
      place = try writePlace(
        db, place: .region(recordWireCopy(region)), meal: meal, save: save,
        parent: nil, automatic: true, surface: .location, position: nil, atMs: fix.atMs)
    }
    let body = try LocateRecordBody(
      owner: owner, op: op, changedAt: recordDate(fix.atMs),
      itemId: item, saveId: save, location: recordWireCopy(value), pairedPlaceId: place?.op)
    try enqueue(
      db, body: body, op: op, kind: body.kind, save: save, meal: meal, atMs: fix.atMs, items: [item]
    )
    if let place {
      try enqueue(
        db, body: place, op: place.op, kind: place.kind, save: save, meal: meal,
        atMs: fix.atMs, items: liveItemKeys(db, meal: meal))
    }
  }
}
