import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

public struct RecordMealMemoContext: Codable, Equatable, Sendable {
  public let mealID: UUID
  public let value: String?
  public let changedAt: Int64?
  // Absent in drafts from before meals could be joined.
  let sources: [MealMemoSource]?
}

struct MealMemoSource: Codable, Equatable, Sendable {
  let meal: String
  let value: String?
}

public struct RecordMealMemoDraftPayload: Codable, Equatable, Sendable {
  public let start: RecordMealMemoContext
  public var text: String
  /// UTF-16 offsets in the unnormalized text.
  public var selection: Range<Int>?

  public init(start: RecordMealMemoContext) {
    self.start = start
    text = start.value ?? ""
  }

  public var hasEdits: Bool { !text.utf8.elementsEqual((start.value ?? "").utf8) }

  /// The text of the card. Blank space at the end of a stored memo is not shown, and is not an
  /// edit while the rest stays as it was.
  public var shownText: String {
    get { hasEdits ? text : displayedMemo(text) ?? "" }
    set { text = storedMemo(shown: newValue, start: start.value) }
  }
}

public struct RecordMealMemoDraft: Equatable, Sendable {
  public let payload: RecordMealMemoDraftPayload
  public let updatedAt: Int64
  public let revision: Int64
}

public enum RecordMealMemoCompletion: Equatable, Sendable {
  case saved, unchanged, mealGone
}

public enum RecordMealMemoDraftRead: Equatable, Sendable {
  case read(RecordMealMemoDraft)
  case unreadable(mealID: String, revision: Int64)
}

public struct RecordMealMemoDraftEntry: Equatable, Sendable {
  public let mealID: String
  public let isMealAvailable: Bool
  public let draft: RecordMealMemoDraftRead
}

public enum RecordMealMemoPresence: Equatable, Sendable {
  case available, waitingForSync, gone
}

public struct RecordCardDraftCandidate: Equatable, Sendable {
  public enum Target: Equatable, Sendable {
    case item(UUID)
    case mealMemo(UUID)
  }
  public let target: Target
  public let revision: Int64
}

private typealias StoredMealMemoDraft = StoredRecordDraft<RecordMealMemoDraftPayload>

extension StoredRecordDraft where Payload == RecordMealMemoDraftPayload {
  static func read(_ row: Row) throws -> RecordMealMemoDraft {
    let payload = try readPayload(row)
    guard payload.start.mealID.recordKey == (row["meal_id"] as String) else {
      throw RecordEditError.unreadableDraft
    }
    return .init(payload: payload, updatedAt: row["updated_at"], revision: row["revision"])
  }

  static func status(_ row: Row) -> RecordMealMemoDraftRead {
    if let draft = try? read(row) { return .read(draft) }
    return .unreadable(mealID: row["meal_id"], revision: row["revision"])
  }
}

public enum RecordInputDraftCandidate: Equatable, Sendable {
  case card(RecordCardDraftCandidate)
  case write(revision: Int64)
  case pick(revision: Int64)
}

extension RecordStorage {
  /// The card-only presentation still uses the common recovery order.
  public func cardDraftRecoveryOrder() throws -> [RecordCardDraftCandidate] {
    try recordDraftRecoveryOrder().compactMap {
      guard case .card(let candidate) = $0 else { return nil }
      return candidate
    }
  }

  /// Call after photography recovery. An unreadable writing slot can still be opened for its notice.
  public func recordDraftRecoveryOrder() throws -> [RecordInputDraftCandidate] {
    try readRecordRows { db, owner in
      let tables = recordDraftTables.filter { $0 != .capture }
      let inputs = tables.enumerated().map { (index, table) -> String in
        let item = table == .itemEdit ? "item_id" : "NULL"
        let meal = table == .itemEdit || table == .mealMemo ? "meal_id" : "NULL"
        let payload = table == .itemEdit || table == .mealMemo ? "payload" : "NULL"
        return """
          SELECT \(index) AS kind, \(item) AS item_id, \(meal) AS meal_id,
            revision, updated_at, \(payload) AS payload \(table.activeRowsSQL)
          """
      }.joined(separator: " UNION ALL ")
      return try Row.fetchAll(
        db,
        sql: "\(inputs) ORDER BY updated_at DESC, kind, item_id, meal_id",
        arguments: ["owner": owner]
      ).compactMap { row in
        switch tables[row["kind"] as Int] {
        case .itemEdit:
          guard let draft = try? StoredItemEditDraft.read(row) else { return nil }
          return .card(.init(target: .item(draft.payload.start.itemID), revision: draft.revision))
        case .mealMemo:
          guard let draft = try? StoredMealMemoDraft.read(row) else { return nil }
          return .card(
            .init(target: .mealMemo(draft.payload.start.mealID), revision: draft.revision))
        case .write:
          return .write(revision: row["revision"])
        case .pick:
          return .pick(revision: row["revision"])
        case .capture:
          return nil
        }
      }
    }
  }

  public func mealMemoPresence(_ mealID: UUID) throws -> RecordMealMemoPresence {
    try access { store in
      try store.read { db, _ in try store.mealMemoPresence(db, meal: mealID.recordKey) }
    }
  }

  /// Watches both the meal's membership and the end of the current server read.
  public func observeMealMemoPresence(_ mealID: UUID) throws
    -> AsyncValueObservation<RecordMealMemoPresence>
  {
    try access { store in
      ValueObservation.tracking { db in
        try store.authenticate(db)
        return try store.mealMemoPresence(db, meal: mealID.recordKey)
      }.removeDuplicates().values(in: store.database.queue, bufferingPolicy: .bufferingNewest(1))
    }
  }

  /// One account's saved input, newest first, including meals with no current member.
  public func mealMemoDrafts() throws -> [RecordMealMemoDraftEntry] {
    try access { store in
      try store.read { db, owner in
        let rows = try Row.fetchAll(
          db,
          sql: """
            SELECT * FROM meal_memo_drafts WHERE account_id = ? AND payload IS NOT NULL
            ORDER BY updated_at DESC, meal_id
            """, arguments: [owner])
        guard !rows.isEmpty else { return [] }
        var links = try store.arrangementMealLinks(db)
        return try rows.map { row in
          let meal: String = row["meal_id"]
          let live = try store.hasDisplayedMealItems(db, meal: links.target(meal))
          return .init(
            mealID: meal, isMealAvailable: live, draft: StoredMealMemoDraft.status(row))
        }
      }
    }
  }

  /// Opens the baseline, saved input and revision in the same read.
  public func openMealMemo(_ mealID: UUID) throws
    -> (context: RecordMealMemoContext?, draft: RecordMealMemoDraftRead?, revision: Int64)
  {
    try access { store in
      try store.read { db, _ in
        let meal = mealID.recordKey
        let row = try store.mealMemoDraftRow(db, meal: meal)
        let revision: Int64 = row?["revision"] ?? 0
        let draft: RecordMealMemoDraftRead? = row.flatMap { row in
          guard (row["payload"] as Data?) != nil else { return nil }
          return StoredMealMemoDraft.status(row)
        }
        var links = try store.arrangementMealLinks(db)
        let target = links.target(meal)
        guard try store.hasDisplayedMealItems(db, meal: target) else {
          return (nil, draft, revision)
        }
        let baseline = try store.mealMemoSources(db, meal: target, links: links)
        let latest = try store.latestMealMemo(db, meal: meal)
        return (
          .init(
            mealID: mealID, value: joinedArrangementMemos(baseline.map(\.value)),
            changedAt: latest?.changedAt, sources: baseline),
          draft, revision
        )
      }
    }
  }

  public func writeMealMemoDraft(
    _ payload: RecordMealMemoDraftPayload, expectedRevision: Int64, updatedAt: Int64
  ) throws -> Int64 {
    try access { store in
      try store.write { db, _ in
        let meal = payload.start.mealID.recordKey
        let row = try store.mealMemoDraftRow(db, meal: meal)
        let next = try store.nextMealMemoRevision(row, expected: expectedRevision)
        if !payload.hasEdits, (row?["payload"] as Data?) == nil { return expectedRevision }
        let raw =
          payload.hasEdits ? try JSONEncoder().encode(StoredMealMemoDraft(payload: payload)) : nil
        try store.setMealMemoDraft(
          db, meal: meal, revision: next, atMs: store.nextDraftUpdate(db, atMs: updatedAt),
          payload: raw)
        return next
      }
    }
  }

  public func discardMealMemoDraft(
    _ mealID: UUID, expectedRevision: Int64, atMs: Int64, onlyIfGone: Bool = false
  ) throws {
    try access { store in
      try store.write { db, _ in
        let meal = mealID.recordKey
        let row = try store.mealMemoDraftRow(db, meal: meal)
        let next = try store.nextMealMemoRevision(
          row, expected: expectedRevision, allowUnreadable: true)
        if (row?["payload"] as Data?) != nil {
          let presence = try store.mealMemoPresence(db, meal: meal)
          if presence == .waitingForSync || (onlyIfGone && presence != .gone) {
            throw RecordMemoError.mealAvailabilityChanged
          }
        }
        try store.setMealMemoDraft(
          db, meal: meal, revision: next, atMs: store.nextDraftUpdate(db, atMs: atMs), payload: nil)
      }
    }
  }

  public func completeMealMemo(
    _ payload: RecordMealMemoDraftPayload, expectedRevision: Int64, atMs: Int64,
    offsetMinutes: Int, usage: RecordEditUsageConsent? = nil
  ) throws -> RecordMealMemoCompletion {
    try access { store in
      try store.writeWithEditUsage(usage) { db, usage in
        let meal = payload.start.mealID.recordKey
        var links = try store.arrangementMealLinks(db)
        let target = links.target(meal)
        guard try store.hasDisplayedMealItems(db, meal: target) else { return .mealGone }
        let items = try store.arrangementLiveItemKeys(db, meal: target)
        let row = try store.mealMemoDraftRow(db, meal: meal)
        let next = try store.nextMealMemoRevision(row, expected: expectedRevision)
        let completion = finalizeMemo(payload.text, previous: payload.start.value)
        switch completion {
        case .unchanged: break
        case .invalidText: throw RecordEditError.invalidText
        case .tooLong: throw RecordEditError.operationTooLarge
        case .changed(let value):
          let latest = try store.latestMealMemo(db, meal: meal)?.changedAt
          let observed = [payload.start.changedAt, latest].compactMap { $0 }.max()
          try store.writeMealMemo(
            db, meal: meal, value: value, after: observed, atMs: atMs,
            offsetMinutes: offsetMinutes, items: items)
          let current = Set(links.sources(for: target).memoOrder)
          for source in payload.start.sources ?? [] where source.meal != meal {
            guard current.contains(source.meal), let shown = source.value, !shown.isEmpty,
              let latest = try store.latestMealMemo(db, meal: source.meal),
              let stored = latest.value, stored.utf8.elementsEqual(shown.utf8)
            else { continue }
            try store.writeMealMemo(
              db, meal: source.meal, value: nil, after: latest.changedAt, atMs: atMs,
              offsetMinutes: offsetMinutes, items: items)
          }
          try store.recordEditUsage(
            db, events: [value == nil ? .mealMemoCleared : .mealMemoSet], atMs: atMs, consent: usage
          )
        }
        try store.setMealMemoDraft(db, meal: meal, revision: next, atMs: atMs, payload: nil)
        return completion == .unchanged ? .unchanged : .saved
      }
    }
  }
}

public enum RecordMemoError: Error, Equatable {
  case mealGone, mealAvailabilityChanged, removalConfirmationChanged
}

extension RecordStore {
  func mealMemoPresence(_ db: Database, meal: String) throws -> RecordMealMemoPresence {
    var links = try arrangementMealLinks(db)
    if try hasDisplayedMealItems(db, meal: links.target(meal)) { return .available }
    let reading =
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (
            SELECT 1 FROM sync_state WHERE account_id = ?
            AND (missing_check_id IS NOT NULL
              OR (epoch IS NOT NULL AND (initial_done = 0 OR mode <> 'normal'))))
          """, arguments: [owner]) == true
    return reading ? .waitingForSync : .gone
  }

  static func mealMemoValueTypeSQL(body: String) -> String {
    "CASE WHEN json_valid(CAST(\(body) AS TEXT)) THEN json_type(CAST(\(body) AS TEXT), '$.memo.value') END"
  }

  fileprivate func mealMemoSources(_ db: Database, meal: String, links: MealLinks) throws
    -> [MealMemoSource]
  {
    try links.sources(for: meal).memoOrder.map {
      try .init(meal: $0, value: latestMealMemo(db, meal: $0)?.value)
    }
  }

  func displayedMealMemo(_ db: Database, meal: String, links: MealLinks) throws -> String? {
    try joinedArrangementMemos(mealMemoSources(db, meal: meal, links: links).map(\.value))
  }

  func latestMealMemo(_ db: Database, meal: String) throws -> MealMemoEdit? {
    try Row.fetchOne(
      db,
      sql: """
        SELECT op, value, changed_at FROM meal_memos WHERE account_id = ? AND meal_id = ?
        ORDER BY changed_at DESC, op DESC LIMIT 1
        """, arguments: [owner, meal]
    ).map { .init(op: $0["op"], changedAt: $0["changed_at"], value: $0["value"]) }
  }

  func mealMemoDraftRow(_ db: Database, meal: String) throws -> Row? {
    try Row.fetchOne(
      db,
      sql: """
        SELECT meal_id, revision, updated_at, payload FROM meal_memo_drafts
        WHERE account_id = ? AND meal_id = ?
        """, arguments: [owner, meal])
  }

  func nextMealMemoRevision(
    _ row: Row?, expected: Int64, allowUnreadable: Bool = false
  ) throws -> Int64 {
    let current = try checkedDraftRevision(row, expected: expected)
    if !allowUnreadable, let row, (row["payload"] as Data?) != nil {
      _ = try StoredMealMemoDraft.read(row)
    }
    return try nextDraftCounter(current)
  }

  func setMealMemoDraft(
    _ db: Database, meal: String, revision: Int64, atMs: Int64, payload: Data?
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO meal_memo_drafts VALUES (?, ?, ?, ?, ?)
        ON CONFLICT (account_id, meal_id) DO UPDATE SET revision = excluded.revision,
          updated_at = excluded.updated_at, payload = excluded.payload
        """, arguments: [owner, meal, revision, atMs, payload])
  }

  func writeMealMemo(
    _ db: Database, meal: String, value: String?, after: Int64?, atMs: Int64,
    offsetMinutes: Int, items: [String]
  ) throws {
    guard let build, (-840...840).contains(offsetMinutes),
      let install = try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1"),
      after != Int64.max
    else { throw RecordEditError.invalidEdit }
    let changed = max(atMs, after.map { $0 + 1 } ?? atMs)
    guard (0...253_402_300_799_999).contains(changed) else { throw RecordEditError.invalidEdit }
    let op = try UUID.recordID(atMs: atMs).recordKey
    let body = MealMemoRecordBody(
      owner: owner, op: op, changedAt: recordDate(changed), mealId: meal, installId: install,
      build: build.number, offsetMin: offsetMinutes, memo: .init(value: value))
    let bytes = try APICodec.encoder().encode(body)
    guard bytes.count <= RecordLimits.operationBytes else {
      throw RecordEditError.operationTooLarge
    }
    try enqueue(
      db, bytes: bytes, op: op, kind: body.kind, save: nil, meal: meal, atMs: atMs, items: items)
    try projectMealMemo(db, body)
  }

  func projectMealMemo(_ db: Database, _ value: MealMemoRecordBody) throws {
    try db.execute(
      sql: """
        INSERT INTO meal_memos VALUES (?, ?, ?, ?, ?)
        ON CONFLICT (account_id, op) DO NOTHING
        """,
      arguments: [
        owner, value.op, value.mealId, value.memo.value, recordMilliseconds(value.changedAt),
      ])
    try purgeEmptyMealMemo(db, meal: value.mealId)
  }

  func relinkMealMemoOutbox(_ db: Database, meal: String) throws {
    guard
      try Bool.fetchOne(
        db,
        sql: """
          SELECT EXISTS (SELECT 1 FROM outbox WHERE account_id = ? AND meal_id = ? AND kind = 'mealMemo')
          """, arguments: [owner, meal]) == true
    else { return }
    try db.execute(
      sql: """
        DELETE FROM outbox_items WHERE account_id = ? AND op IN (
          SELECT op FROM outbox WHERE account_id = ? AND meal_id = ? AND kind = 'mealMemo')
        """, arguments: [owner, owner, meal])
    var links = try arrangementMealLinks(db)
    let items = try arrangementLiveItemKeys(db, meal: links.target(meal))
    if items.isEmpty {
      try db.execute(
        sql: """
          UPDATE outbox SET replay_order = NULL,
            accepted_seq = CASE WHEN receipt_epoch IS NULL THEN NULL ELSE accepted_seq END
          WHERE account_id = ? AND meal_id = ? AND kind = 'mealMemo' AND replay_order IS NOT NULL
            AND coalesce(\(Self.mealMemoValueTypeSQL(body: "body")), '') <> 'null'
          """, arguments: [owner, meal])
    }
    for item in items {
      try db.execute(
        sql: """
          INSERT INTO outbox_items (account_id, op, item_id)
          SELECT account_id, op, ? FROM outbox WHERE account_id = ? AND meal_id = ? AND kind = 'mealMemo'
          """, arguments: [item, owner, meal])
    }
  }

  func purgeEmptyMealMemo(_ db: Database, meal: String) throws {
    guard let latest = try latestMealMemo(db, meal: meal), latest.value == nil else { return }
    var links = try arrangementMealLinks(db)
    guard try !hasDisplayedMealItems(db, meal: links.target(meal)) else { return }
    try db.execute(
      sql: """
        DELETE FROM meal_memos WHERE account_id = ? AND meal_id = ? AND value IS NOT NULL
        """, arguments: [owner, meal])
    let dateBytes = try APICodec.encoder().encode(recordDate(latest.changedAt))
    let cutoff = try JSONDecoder().decode(String.self, from: dateBytes)
    // Earlier text is erased even if a valid JSON body's digest or envelope was rejected.
    for table in ["outbox", "retained_changes", "inbox"] {
      let raw = table == "outbox" ? "body" : "raw"
      let json = "CASE WHEN json_valid(CAST(\(raw) AS TEXT)) THEN CAST(\(raw) AS TEXT) END"
      let mutation =
        table == "inbox"
        ? "UPDATE inbox SET kind = 'purged', raw = NULL, digest = NULL, reason = NULL, applied = 1"
        : "DELETE FROM \(table)"
      try db.execute(
        sql: """
          \(mutation) WHERE account_id = ? AND kind = 'mealMemo'
          AND json_extract(\(json), '$.mealId') = ? AND json_type(\(json), '$.memo.value') IS NOT 'null'
          AND (json_extract(\(json), '$.changedAt') IS NULL
            OR (json_extract(\(json), '$.changedAt'), op) < (?, ?))
          """, arguments: [owner, meal, cutoff, latest.op])
    }
  }
}

extension RecordStore {
  func restoreMealMemoDraft(_ db: Database, row: Row) throws {
    let meal: String = try row.decode(forColumn: "meal_id")
    let revision: Int64 = try row.decode(forColumn: "revision")
    let updatedAt: Int64? = try row.decode(forColumn: "updated_at")
    let payload: Data? = try row.decode(forColumn: "payload")
    guard (1..<Int64.max).contains(revision), payload == nil || updatedAt != nil else { return }
    let current = try mealMemoDraftRow(db, meal: meal)
    let currentRevision: Int64 = current?["revision"] ?? 0
    let currentTime: Int64? = current?["updated_at"]
    guard current == nil || (updatedAt ?? .min, revision) > (currentTime ?? .min, currentRevision),
      currentRevision < Int64.max
    else { return }
    try setMealMemoDraft(
      db, meal: meal, revision: max(revision, currentRevision) + 1,
      atMs: updatedAt ?? .min, payload: payload)
  }

  func restoreRetainedMealMemos(_ db: Database, atMs: Int64) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT op, raw, digest FROM retained_changes
        WHERE account_id = ? AND kind = 'mealMemo' AND reason IN ('dependency', 'unknown_kind')
        ORDER BY op
        """, arguments: [owner])
    for row in rows {
      let op: String = row["op"]
      let raw: Data = row["raw"]
      let digest: String? = row["digest"]
      guard OriginalPhoto.digest(raw) == digest,
        let body = try? SyncRecordBody(kind: "mealMemo", op: op, body: raw, owner: owner),
        case .mealMemo(let memo) = body
      else { continue }
      let received = try Row.fetchOne(
        db, sql: "SELECT kind, raw, applied FROM inbox WHERE account_id = ? AND op = ?",
        arguments: [owner, op])
      if let received {
        guard received["applied"] as Bool,
          (received["kind"] as String) == "purged"
            || ((received["kind"] as String) == "mealMemo" && (received["raw"] as Data?) == raw)
        else { continue }
      } else {
        let existing = try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
          arguments: [owner, op])
        guard existing == nil || existing == raw else { continue }
        if existing == nil {
          var links = try arrangementMealLinks(db)
          try enqueue(
            db, bytes: raw, op: op, kind: "mealMemo", save: nil, meal: memo.mealId,
            atMs: atMs, items: arrangementLiveItemKeys(db, meal: links.target(memo.mealId)))
        }
        try projectMealMemo(db, memo)
      }
      try db.execute(
        sql: "DELETE FROM retained_changes WHERE account_id = ? AND op = ?",
        arguments: [owner, op])
    }
  }
}
