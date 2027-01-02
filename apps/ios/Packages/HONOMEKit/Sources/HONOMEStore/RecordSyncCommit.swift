import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

extension RecordStorage {
  /// Applies a complete receipt without advancing the change cursor.
  public func acceptSyncCommit(
    _ response: RecordsCommitResponse, request: RecordsCommitRequest, atMs: Int64
  ) async throws {
    let recoverable = try access { store in
      let (removed, recoverable) = try store.writeWithSaveFiles { db, _, groups in
        let result = try store.acceptSyncCommit(
          db, response: response, request: request, atMs: atMs)
        groups = result.0.saveGroups
        return result
      }
      for pair in removed.files {
        try? store.finishRemovedPhoto(item: pair.itemID, photo: pair.photoID)
      }
      for item in removed.items { notifyLocation(.cancelled(item)) }
      for photo in recoverable {
        store.database.headRequests.noteOriginalProof(photo.id, owner: store.owner)
        try? DurableRecordFiles.remove(store.captureUploadProof(photo.id))
      }
      return recoverable
    }
    try await excludeConfirmedSyncOriginals(recoverable)
  }

}

extension RecordStore {
  /// Verifies result cardinality, position and each operation-specific claim in one transaction.
  func acceptSyncCommit(
    _ db: Database, response: RecordsCommitResponse, request: RecordsCommitRequest, atMs: Int64
  ) throws -> (SyncRemovals, [RecordSyncPhoto]) {
    guard response.owner == owner, request.owner == owner, response.epoch == request.epoch,
      (0...syncMaxNumber).contains(response.high),
      response.results.count == request.operations.count, !response.results.isEmpty
    else { throw RecordSyncError.invalidReply }
    let position = try syncPosition(db)
    guard position.epoch == request.epoch else { throw RecordSyncError.sessionChanged }
    guard response.high >= position.cursor else { throw RecordSyncError.reset(response.epoch) }
    if request.operations.first?.kind == .write, response.results.count == 2,
      response.results[0].result == .committed
    {
      let place = response.results[1].result
      guard place == .committed || place == .purged else { throw RecordSyncError.invalidReply }
    }
    var removed = SyncRemovals()
    var recoverable: [RecordSyncPhoto] = []
    var madeProgress = false
    var settledWork = false
    let primary = request.operations[0]
    var alreadySaved: RecordsCommitResponseResultsItemEntry?
    for (index, pair) in zip(request.operations, response.results).enumerated() {
      let (op, receipt) = pair
      guard receipt.op == op.op else { throw RecordSyncError.invalidReply }
      let sent = try SyncRecordBody(
        kind: op.kind.rawValue, op: op.op, body: Data(op.body.utf8), owner: owner)
      let entry = receipt.entry.map {
        ReceivedRecord(seq: $0.seq, op: $0.op, kind: $0.kind, body: $0.body, digest: $0.digest)
      }
      guard entry.map({ Self.validSyncEnvelope($0) && $0.seq <= response.high }) != false,
        receipt.result == .needPhoto || receipt.photoId == nil
      else { throw RecordSyncError.invalidReply }
      let queued = try Row.fetchOne(
        db,
        sql: """
          SELECT repair, enqueued_at, receipt_epoch, accepted_seq, replay_order FROM outbox
          WHERE account_id = ? AND op = ? AND body = ?
          """, arguments: [owner, op.op, Data(op.body.utf8)])
      if sent.photoRecord != nil, let queued {
        guard (queued["repair"] as Bool) == (request.recordFirst != true),
          (queued["receipt_epoch"] as String?) == nil
        else { throw RecordSyncError.sessionChanged }
      }
      let firstRecordReceipt =
        queued.map {
          !($0["repair"] as Bool) && ($0["accepted_seq"] as Int?) == nil
            && ($0["receipt_epoch"] as String?) == nil && ($0["replay_order"] as Int?) == nil
        } == true
      switch receipt.result {
      case .committed:
        guard let entry, entry.op == op.op, entry.kind == op.kind.rawValue,
          entry.digest == op.digest, entry.body.map({ Data($0.utf8) }) == Data(op.body.utf8)
        else { throw RecordSyncError.invalidReply }
        guard let queued else { continue }
        madeProgress = madeProgress || firstRecordReceipt
        settledWork = true
        if case .attach(let attach) = sent {
          try receiveSyncAttach(db, attach, seq: entry.seq)
          if request.recordFirst != true {
            try preservePhotoReceiptBeforeList(
              db, entry: entry, raw: Data(op.body.utf8), epoch: response.epoch)
          }
        }
        if let record = sent.photoRecord, request.recordFirst == true {
          try protectSyncOriginal(db, photo: record.photo.photoId, recordFirst: true)
          try keepPhotoReceipt(
            db, entry: entry, body: sent, record: record, epoch: response.epoch,
            enqueuedAt: queued["enqueued_at"], atMs: atMs)
        } else {
          try markSyncCommit(db, op: op, seq: entry.seq, epoch: response.epoch)
          if let record = sent.photoRecord {
            let confirmed = try confirmSyncOriginal(db, record, recoverable: &recoverable)
            madeProgress = madeProgress || confirmed
          }
        }
        if let meal = sent.creationMealID, let item = sent.directItem {
          try releaseSyncMealWork(db, item: item, savedMeal: meal, atMs: atMs)
        } else if case .arrange(let operation, _) = sent {
          try releaseSyncMealWork(db, arrangement: operation, atMs: atMs)
        }
      case .needPhoto:
        guard entry == nil, let photo = receipt.photoId, syncID(photo) else {
          throw RecordSyncError.invalidReply
        }
        let save: SyncRecordBody
        if index == 0 {
          save = sent
        } else {
          guard response.results[0].result == .needPhoto, response.results[0].photoId == photo
          else {
            throw RecordSyncError.invalidReply
          }
          save = try SyncRecordBody(
            kind: primary.kind.rawValue, op: primary.op, body: Data(primary.body.utf8), owner: owner
          )
        }
        guard save.photoRecord?.photo.photoId == photo else {
          throw RecordSyncError.invalidReply
        }
        guard queued != nil else { continue }
        try db.execute(
          sql:
            "UPDATE local_photos SET confirmed_epoch = NULL WHERE account_id = ? AND photo_id = ?",
          arguments: [owner, photo])
      case .purged:
        guard let entry, entry.op == op.op, entry.kind == "purged" else {
          throw RecordSyncError.invalidReply
        }
        if case .write = sent, try hasLiveWrittenSave(db, op: op.op) {
          // A bodyless receipt alone cannot authorize removing the only copy of the name.
          throw RecordSyncError.invalidReply
        }
        if case .mealMemo(let memo) = sent {
          guard memo.memo.value != nil else { throw RecordSyncError.invalidReply }
          try forgetPurgedSyncOperation(db, op: op.op)
          try purgeEmptyMealMemo(db, meal: memo.mealId)
        } else if case .place = sent, queued != nil,
          try Bool.fetchOne(
            db,
            sql: """
              SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND seq = ?
                AND op = ? AND kind = 'place' AND raw = ? AND applied = 1)
              """, arguments: [owner, entry.seq, op.op, Data(op.body.utf8)]) == true
        {
          // A rechecked choice has lost its original stream body. The replacement has its own op.
          try forgetPurgedSyncOperation(db, op: op.op)
          try db.execute(
            sql: "DELETE FROM place_decisions WHERE account_id = ? AND decision_id = ? AND seq = ?",
            arguments: [owner, op.op, entry.seq])
        } else {
          try db.execute(
            sql: "DELETE FROM outbox WHERE account_id = ? AND op = ? AND body = ?",
            arguments: [owner, op.op, Data(op.body.utf8)])
        }
        settledWork = true
      case .voidRemove:
        guard let entry, entry.op == op.op, entry.kind == "voidRemove",
          case .remove(let local) = sent,
          case .voidRemove(let correction) = try checkedSyncBody(entry),
          local.itemId == correction.itemId
        else { throw RecordSyncError.invalidReply }
        try materializeSyncRecord(
          db, body: .voidRemove(correction), seq: entry.seq, atMs: atMs, removals: &removed)
        settledWork = true
      case .removed:
        guard let entry, entry.kind == "remove",
          case .remove(let deletion) = try checkedSyncBody(entry),
          try itemForSyncReceipt(db, sent: sent) == deletion.itemId
        else { throw RecordSyncError.invalidReply }
        let firstRemoval = try awaitsSyncRemovalReceipt(db, item: deletion.itemId)
        try receiveSyncRemoval(db, deletion, removals: &removed)
        try keepSyncRemovalReceipt(
          db, entry: entry, deletion: deletion, epoch: response.epoch, atMs: atMs)
        madeProgress = madeProgress || firstRemoval
        settledWork = true
      case .alreadySaved:
        if index > 0, case .place = sent, alreadySaved == receipt.entry { continue }
        guard let entry, case .save(let old) = sent,
          case .save(let found) = try checkedSyncBody(entry),
          old.item.itemId == found.item.itemId, old.photo == found.photo, found.op != old.op
        else { throw RecordSyncError.invalidReply }
        alreadySaved = receipt.entry
        guard let queued, try !isSyncRemoved(db, item: found.item.itemId) else { continue }
        try receiveSyncSave(db, found, atMs: atMs)
        try keepPhotoReceipt(
          db, entry: entry, body: .save(found), record: PhotoRecord(found), epoch: response.epoch,
          enqueuedAt: queued["enqueued_at"], atMs: atMs)
        madeProgress = madeProgress || firstRecordReceipt
        settledWork = true
      case .emptyMeal:
        guard entry == nil else { throw RecordSyncError.invalidReply }
        switch sent {
        case .place: break
        case .mealMemo(let memo) where memo.memo.value != nil: break
        default: throw RecordSyncError.invalidReply
        }
        try db.execute(
          sql: """
            UPDATE outbox SET last_code = 'emptyMeal', next_at = ?,
              replay_order = CASE WHEN kind = 'mealMemo' THEN NULL ELSE replay_order END
            WHERE account_id = ? AND op = ? AND body = ?
            """, arguments: [atMs + 60_000, owner, op.op, Data(op.body.utf8)])
        settledWork = true
      case .unknown:
        throw RecordSyncError.invalidReply
      }
    }
    try pruneUnusedPlaces(db)
    if madeProgress {
      try Self.recordSyncProgress(db, owner: owner, atMs: atMs)
    } else if settledWork {
      try clearSyncWaitIfIdle(db)
    }
    return (removed, recoverable)
  }

  /// A winning deletion can acknowledge a local removal under a different operation ID.
  func awaitsSyncRemovalReceipt(_ db: Database, item: String) throws -> Bool {
    try Bool.fetchOne(
      db,
      sql: """
        SELECT EXISTS (
          SELECT 1 FROM removed_items r JOIN outbox o USING (account_id, op)
          WHERE r.account_id = ? AND r.item_id = ? AND r.accepted_at IS NULL
            AND o.kind = 'remove' AND o.accepted_seq IS NULL AND o.receipt_epoch IS NULL
            AND o.replay_order IS NULL
        )
        """, arguments: [owner, item]) == true
  }

  /// A late creation can establish both the original meal and the meal that displays the dish.
  func releaseSyncMealWork(_ db: Database, item: String, savedMeal: String, atMs: Int64) throws {
    let shownMeal = try String.fetchOne(
      db,
      sql: """
        SELECT lead.meal_id FROM arranged_items a
        JOIN record_memberships lead ON lead.account_id = a.account_id AND lead.item_id = a.lead_id
        WHERE a.account_id = ? AND a.item_id = ?
        """, arguments: [owner, item])
    for meal in Set([savedMeal, shownMeal ?? savedMeal]) {
      try relinkMealMemoOutbox(db, meal: meal)
      try releaseSyncMealPlaces(db, meal: meal, atMs: atMs)
    }
  }

  /// A receipt can establish a destination using saves that have already reached the server.
  func releaseSyncMealWork(
    _ db: Database, arrangement: ArrangementOperation, atMs: Int64,
    links cachedLinks: MealLinks? = nil
  ) throws {
    var links = try cachedLinks ?? arrangementMealLinks(db)
    let touched = Set([arrangement.from, arrangement.replayMeal] + arrangement.mergeMeals)
    for meal in touched.union(touched.map { links.target($0) }) {
      try relinkMealMemoOutbox(db, meal: meal)
      try releaseSyncMealPlaces(db, meal: meal, atMs: atMs)
    }
  }

  /// Makes a meal's deferred places and text eligible for selection again.
  private func releaseSyncMealPlaces(_ db: Database, meal: String, atMs: Int64) throws {
    try db.execute(
      sql: """
        UPDATE outbox SET next_at = ?, last_code = NULL WHERE account_id = ? AND meal_id = ?
        AND kind IN ('place', 'mealMemo') AND last_code = 'emptyMeal'
        """, arguments: [atMs, owner, meal])
  }

  /// Preserves the save receipt while making the original-only job independently schedulable.
  private func keepPhotoReceipt(
    _ db: Database, entry: ReceivedRecord, body: SyncRecordBody, record: PhotoRecord, epoch: String,
    enqueuedAt: Int64, atMs: Int64
  ) throws {
    guard let raw = entry.body.map({ Data($0.utf8) }) else { return }
    if try queueSyncOriginalRepair(db, body: body, raw: raw, atMs: atMs, enqueuedAt: enqueuedAt) {
      try preservePhotoReceiptBeforeList(db, entry: entry, raw: raw, epoch: epoch)
      return
    }
    if try Bool.fetchOne(
      db,
      sql:
        "SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND applied = 1 AND raw = ?)",
      arguments: [owner, entry.op, raw]) == true
    {
      return
    }
    if let existing = try Data.fetchOne(
      db, sql: "SELECT body FROM outbox WHERE account_id = ? AND op = ?",
      arguments: [owner, entry.op])
    {
      guard existing == raw else { throw RecordSyncError.invalidReply }
    } else {
      try enqueue(
        db, bytes: raw, op: record.op, kind: record.kind.rawValue, save: record.saveID,
        meal: body.creationMealID, atMs: enqueuedAt, items: [record.itemID],
        timingAtMs: atMs)
    }
    try db.execute(
      sql:
        "UPDATE outbox SET accepted_seq = ?, receipt_epoch = ?, last_code = NULL WHERE account_id = ? AND op = ?",
      arguments: [entry.seq, epoch, owner, entry.op])
    if record.kind != .save {
      try preservePhotoReceiptBeforeList(db, entry: entry, raw: raw, epoch: epoch)
    }
  }

  /// A locally projected record can prove edit dependencies before the list cursor reaches it.
  private func preservePhotoReceiptBeforeList(
    _ db: Database, entry: ReceivedRecord, raw: Data, epoch: String
  ) throws {
    let position = try syncPosition(db)
    guard entry.seq > position.cursor else { return }
    let existing = try Row.fetchAll(
      db,
      sql: "SELECT seq, op, kind, digest FROM inbox WHERE account_id = ? AND (seq = ? OR op = ?)",
      arguments: [owner, entry.seq, entry.op])
    if !existing.isEmpty {
      guard existing.count == 1, let row = existing.first, row["seq"] as Int == entry.seq,
        row["op"] as String == entry.op, row["kind"] as String == entry.kind,
        row["digest"] as String? == entry.digest
      else { throw RecordSyncError.reset(epoch) }
      return
    }
    try db.execute(
      sql: """
        INSERT INTO inbox (account_id, seq, op, kind, raw, digest, reason, applied)
        VALUES (?, ?, ?, ?, ?, ?, ?, 1)
        """,
      arguments: [
        owner, entry.seq, entry.op, entry.kind, raw, entry.digest, Self.saveReceiptAwaitingList,
      ])
  }

  /// Keeps the winning deletion's exact receipt until its stream entry is written.
  private func keepSyncRemovalReceipt(
    _ db: Database, entry: ReceivedRecord, deletion: RemoveRecordBody, epoch: String, atMs: Int64
  ) throws {
    guard let body = entry.body,
      try Bool.fetchOne(
        db,
        sql: "SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND applied = 1)",
        arguments: [owner, entry.op]) == false
    else { return }
    try enqueue(
      db, bytes: Data(body.utf8), op: entry.op, kind: "remove", save: nil, meal: nil,
      atMs: atMs, items: [deletion.itemId])
    try db.execute(
      sql: "UPDATE outbox SET accepted_seq = ?, receipt_epoch = ? WHERE account_id = ? AND op = ?",
      arguments: [entry.seq, epoch, owner, entry.op])
  }

  /// Reads an authenticated receipt body only if its digest and identity match its envelope.
  private func checkedSyncBody(_ entry: ReceivedRecord) throws -> SyncRecordBody {
    guard let raw = entry.body.map({ Data($0.utf8) }), OriginalPhoto.digest(raw) == entry.digest
    else {
      throw RecordSyncError.invalidReply
    }
    do {
      return try SyncRecordBody(kind: entry.kind, op: entry.op, body: raw, owner: owner)
    } catch {
      throw RecordSyncError.invalidReply
    }
  }

  /// Finds the precise item for outcomes whose wire body only names a photo.
  private func itemForSyncReceipt(_ db: Database, sent: SyncRecordBody) throws -> String? {
    if case .roll(let roll) = sent {
      return try String.fetchOne(
        db,
        sql: """
          SELECT item_id FROM item_photos WHERE account_id = ? AND photo_id = ? AND save_id = ?
          UNION ALL SELECT item_id FROM removed_items WHERE account_id = ? AND photo_id = ? LIMIT 1
          """, arguments: [owner, roll.photoId, roll.saveId, owner, roll.photoId])
    }
    return sent.directItem
  }

  /// Keeps the receipt until the stream writes the matching operation into the inbox.
  private func markSyncCommit(
    _ db: Database, op: RecordsCommitRequestOperationsItem, seq: Int, epoch: String
  ) throws {
    try db.execute(
      sql: """
        UPDATE outbox SET accepted_seq = ?, receipt_epoch = ?, last_code = NULL
        WHERE account_id = ? AND op = ? AND body = ?
        """, arguments: [seq, epoch, owner, op.op, Data(op.body.utf8)])
    // Repair commits can confirm an entry that this device already read.
    try db.execute(
      sql: """
        DELETE FROM outbox AS o WHERE o.account_id = ? AND o.op = ?
        AND EXISTS (SELECT 1 FROM inbox i WHERE i.account_id = o.account_id
          AND i.seq = ? AND i.op = o.op AND i.applied = 1
          AND (i.raw = o.body OR (i.kind = 'place' AND i.redacted_shop_id IS NOT NULL
            AND i.raw IS NULL AND i.digest = ?)))
        """, arguments: [owner, op.op, seq, op.digest])
  }

  /// Makes a confirmed and still linked original eligible for backup exclusion.
  private func confirmSyncOriginal(
    _ db: Database, _ record: PhotoRecord, recoverable: inout [RecordSyncPhoto]
  ) throws -> Bool {
    let id = record.photo.photoId
    guard let photo = try syncPhoto(db, id: id),
      photo.itemID == record.itemID, photo.saveID == record.saveID,
      photo.original.sha256 == record.photo.sha256,
      photo.original.byteCount == record.photo.byteCount
    else { throw RecordSyncError.invalidReply }
    let wasWaiting = try waitsForSyncOriginal(db, photo: id)
    try db.execute(
      sql: """
        UPDATE local_photos SET needs_upload = 0, first_upload = NULL,
          confirmed_epoch = (SELECT epoch FROM sync_state WHERE account_id = ?)
        WHERE account_id = ? AND photo_id = ?
        """,
      arguments: [owner, owner, id])
    recoverable.append(photo)
    return wasWaiting
  }
}
