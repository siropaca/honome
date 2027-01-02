import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

struct RecordWriteReceiveTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private let build = RecordBuild(version: "1", number: 1130)
  private let epoch = UUID().recordKey

  @Test(arguments: [false, true])
  func writtenItemConvergesInEveryDeliveryOrder(removed: Bool) async throws {
    let source = try openStorage()
    let completed = try await saveWrittenItem(source)
    _ = try await source.finishLocation(
      itemID: completed.itemID, status: .denied, atMs: fixtureTime + 2)
    let destination = try rid()
    let split = try SplitArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 3),
      from: completed.mealID.recordKey, itemId: completed.itemID.recordKey,
      to: destination.recordKey, items: [completed.itemID.recordKey], pending: nil)
    let emptyNameEdit = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 4),
      itemId: completed.itemID.recordKey, installId: install.recordKey, build: 1129,
      offsetMin: 540, name: .init(value: nil), memo: .init(value: "Edited memo"), feeling: nil)
    let removal = try RemoveRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 5),
      itemId: completed.itemID.recordKey, removedAt: recordDate(fixtureTime + 5), photoId: nil)
    var changes = try await queued(source)
    let written = try #require(changes.first(where: { $0.kind == "write" }))
    changes += try [
      Change(split.op, "arrange", split), Change(emptyNameEdit.op, "edit", emptyNameEdit),
    ]
    if removed { changes.append(try Change(removal.op, "remove", removal)) }

    let seed = try SQLiteAccountDatabase.connect()
    _ = try SQLiteAccountDatabase.make(
      queue: seed, build: build.number, at: recordDate(fixtureTime), restoring: account)
    for order in permutations(changes) {
      let queue = try SQLiteAccountDatabase.connect()
      try seed.backup(to: queue)
      let db = SQLiteAccountDatabase(queue: queue, recordsFolder: workspace.directory)
      let target = db.recordStorage(ticket: ticket, build: build)
      try await head(target, high: changes.count)
      for (index, change) in order.enumerated() {
        try await receive(target, change, seq: index + 1, high: changes.count)
        for mealID in [completed.mealID, destination] {
          if let meal = try await target.mealSnapshot(id: mealID) {
            for item in meal.items {
              #expect(item.isWrittenWithoutPhoto && item.name == "Written dish")
            }
          }
        }
      }
      let meal = try await target.mealSnapshot(id: destination)
      #expect(try await target.mealSnapshot(id: completed.mealID) == nil)
      let status = try await target.syncStatus()
      #expect(status.totalCount == (removed ? 0 : 1))
      #expect(
        status.heldCount == 0 && status.unsyncedItemCount == 0 && status.otherPhonePhotoCount == 0)
      if removed {
        #expect(meal == nil)
      } else {
        let item = try #require(meal?.items.first)
        #expect(meal?.items.count == 1 && item.id == completed.itemID && item.photoID == nil)
        #expect(
          item.name == "Written dish" && item.nameOp == written.op && item.memo == "Edited memo")
      }
      try await target.read { (db, _) throws -> Void in
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM photos") == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_photos") == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM local_photos") == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_edits") == (removed ? 0 : 3))
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM place_decisions") == 1)
        let raw = try Data.fetchOne(db, sql: "SELECT raw FROM inbox WHERE kind = 'write'")
        #expect(raw == (removed ? nil : written.raw))
        #expect(
          try String.fetchAll(db, sql: "SELECT state FROM item_locations ORDER BY state")
            == (removed ? [] : ["denied", "pending"]))
      }
    }
  }

  @Test func v8InboxRetriesOnLaunchAndPurgesOlderRemovedWrites() async throws {
    let source = try openStorage()
    let completed = try await saveWrittenItem(source)
    let changes = try await queued(source)
    let written = try #require(changes.first(where: { $0.kind == "write" }))
    let removed = try writtenWithName(written, name: .original)
    let removedBody = try APICodec.decoder().decode(WriteRecordBody.self, from: removed.raw)
    let files = SQLiteAccountFiles(folder: workspace.directory)
    let legacy = try SQLiteAccountDatabase.connect(path: files.file.path)
    _ = try SQLiteAccountDatabase.make(
      queue: legacy, build: 1129, at: recordDate(fixtureTime), restoring: account, through: "v8")
    let held = changes + [removed]
    let epoch = epoch
    try await legacy.write { db in
      try db.execute(
        sql: """
          INSERT INTO sync_state (account_id, epoch, cursor, anchor, decoder_version)
          VALUES (?, ?, ?, ?, 4)
          """, arguments: [ticket.accountId, epoch, held.count, removed.op])
      for (index, change) in held.enumerated() {
        try db.execute(
          sql: """
            INSERT INTO inbox (account_id, seq, op, kind, raw, digest, applied, reason)
            VALUES (?, ?, ?, ?, ?, ?, 0, ?)
            """,
          arguments: [
            ticket.accountId, index + 1, change.op, change.kind, change.raw,
            OriginalPhoto.digest(change.raw), change.kind == "write" ? "unknown_kind" : nil,
          ])
      }
      try db.execute(
        sql: "INSERT INTO removed_items VALUES (?, ?, ?, ?, ?, NULL)",
        arguments: [
          ticket.accountId, removedBody.item.itemId, removed.op, fixtureTime, fixtureTime,
        ])
    }
    try legacy.close()
    guard case .ready(let opened) = try files.openExisting(),
      let upgraded = opened as? SQLiteAccountDatabase
    else { throw RecordStoreError.unavailable }
    let target = upgraded.recordStorage(ticket: ticket, build: build)
    _ = try await target.recoverOnLaunch()
    try await target.retryUpdatedSyncDecoder()
    let meal = try #require(try await target.mealSnapshot(id: completed.mealID))
    #expect(meal.items.map(\.name) == ["Written dish"])
    #expect(meal.place.selection == .home)
    #expect(try await target.syncPosition().cursor == held.count)
    try await target.read { (db, _) throws -> Void in
      #expect(try db.tableExists("write_drafts"))
      #expect(try Int.fetchOne(db, sql: "SELECT decoder_version FROM sync_state") == 5)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM items") == 1)
      #expect(
        try Bool.fetchOne(
          db, sql: "SELECT raw IS NULL AND applied = 1 FROM inbox WHERE op = ?",
          arguments: [removed.op]) == true)
    }
  }

  @Test func unreadableNamesStayHeldAndCountAsItems() async throws {
    let source = try openStorage()
    _ = try await saveWrittenItem(source)
    let writes = try await queued(source)
    let written = try #require(writes.first(where: { $0.kind == "write" }))
    let held = try [NameShape.missing, .null, .nullValue].map {
      try writtenWithName(written, name: $0)
    }
    let target = try openStorage()
    try await head(target, high: held.count)
    for (index, change) in held.enumerated() {
      try await receive(target, change, seq: index + 1, high: held.count)
    }
    let status = try await target.syncStatus()
    #expect(status.unreadableItemCount == held.count && status.totalCount == 0)
    try await target.read { (db, _) throws -> Void in
      #expect(
        try String.fetchAll(db, sql: "SELECT reason FROM inbox ORDER BY seq")
          == Array(repeating: "unknown_kind", count: held.count))
      #expect(try Data.fetchAll(db, sql: "SELECT raw FROM inbox ORDER BY seq") == held.map(\.raw))
    }
  }

  @Test func libraryPhotoOperationsStayHeldWithoutBlockingLaterChanges() async throws {
    let source = try openStorage()
    _ = try await saveWrittenItem(source)
    let known = try await queued(source)
    let pick = try rid().recordKey
    let attach = try rid().recordKey
    let item = try rid().recordKey
    let held = [
      Change(
        op: pick, kind: "pick",
        raw: Data(
          """
          {"kind":"pick", "owner":"\(ticket.accountId)", "op":"\(pick)",
           "item":{"itemId":"\(item)"}, "futureField":true}
          """.utf8)),
      Change(
        op: attach, kind: "attach",
        raw: Data(
          """
          {"kind":"attach", "owner":"\(ticket.accountId)", "op":"\(attach)", "itemId":"\(item)"}
          """.utf8)),
    ]
    let target = try openStorage()
    let changes = held + known
    try await head(target, high: changes.count)
    for (index, change) in changes.enumerated() {
      try await receive(target, change, seq: index + 1, high: changes.count)
    }
    #expect(try await target.syncPosition().cursor == changes.count)
    let status = try await target.syncStatus()
    #expect(status.unreadableItemCount == 1 && status.totalCount == 1)
    try await target.read { (db, _) throws -> Void in
      let rows = try Row.fetchAll(
        db, sql: "SELECT reason, raw FROM inbox WHERE kind IN ('pick', 'attach') ORDER BY seq")
      #expect(rows.map { $0["reason"] as String } == ["unknown_kind", "unknown_kind"])
      #expect(rows.map { $0["raw"] as Data } == held.map(\.raw))
    }
  }

  @Test func queuedWriteCountsAndSettlesOnItsOwnStreamReceipt() async throws {
    let storage = try openStorage()
    let observations = try await storage.observeQueuedRecordOperations(excludingCameraSaves: true)
    var iterator = observations.makeAsyncIterator()
    #expect(try await iterator.next() == [])
    let completed = try await saveWrittenItem(storage)
    let pending = try await queued(storage)
    #expect(pending.map(\.kind) == ["place", "write"])
    #expect(try await storage.syncStatus().unsyncedItemCount == 1)
    #expect(try await storage.recordSignOutSummary().unsentCount == 1)
    #expect(try await iterator.next() == Set(pending.filter { $0.kind == "write" }.map(\.op)))
    try await head(storage, high: pending.count)
    for (index, change) in pending.enumerated() {
      try await receive(storage, change, seq: index + 1, high: pending.count)
    }
    #expect(try await queued(storage).isEmpty)
    #expect(try await storage.syncStatus().unsyncedItemCount == 0)
    let meal = try #require(try await storage.mealSnapshot(id: completed.mealID))
    #expect(meal.items.map(\.name) == ["Written dish"] && meal.place.selection == .home)
  }

  @Test(arguments: [false, true])
  func purgedWriteOrPairedPlacePreservesTheLiveName(purgedWrite: Bool) async throws {
    let storage = try openStorage()
    let completed = try await saveWrittenItem(storage)
    try await head(storage, high: 0)
    let batch = try #require(
      try await storage.syncOutbound(atMs: fixtureTime + 2, excluding: []).first)
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: fixtureTime + 2)
    let results: [RecordsCommitResponseResultsItem] = request.operations.enumerated().map {
      index, operation in
      let purged = index == 1 || purgedWrite
      return .init(
        op: operation.op, result: purged ? .purged : .committed,
        entry: .init(
          seq: index + 1, op: operation.op, kind: purged ? "purged" : operation.kind.rawValue,
          body: purged ? nil : operation.body, digest: purged ? nil : operation.digest),
        photoId: nil)
    }
    let high = results.count
    let response = RecordsCommitResponse(
      owner: ticket.accountId, epoch: epoch, high: high, results: results)
    if purgedWrite {
      await #expect(throws: RecordSyncError.invalidReply) {
        try await storage.acceptSyncCommit(response, request: request, atMs: fixtureTime + 3)
      }
    } else {
      try await storage.acceptSyncCommit(response, request: request, atMs: fixtureTime + 3)
    }
    let entries = results.compactMap(\.entry).map {
      RecordsChangesResponseEntriesItem(
        seq: $0.seq, op: $0.op, kind: $0.kind, body: $0.body, digest: $0.digest)
    }
    try await storage.receiveSyncPage(
      .init(owner: ticket.accountId, epoch: epoch, high: high, entries: entries, more: false),
      through: high, atMs: fixtureTime + 4)
    #expect(
      try await storage.mealSnapshot(id: completed.mealID)?.items.map(\.name) == ["Written dish"])
    let pending = try await queued(storage)
    #expect(pending.map(\.kind) == (purgedWrite ? ["place", "write"] : []))
  }

  @Test func cameraSaveStillMaterializesPhotoMetadataWithTheItem() async throws {
    let source = try openStorage()
    let capture = try cap()
    let shown = try await take(source, capture)
    let changes = try await queued(source)
    let target = try openStorage()
    try await head(target, high: changes.count)
    for (index, change) in changes.enumerated() {
      try await receive(target, change, seq: index + 1, high: changes.count)
    }
    let meal = try #require(try await target.mealSnapshot(id: shown.mealID))
    let item = try #require(meal.items.first)
    #expect(item.id == capture.itemID && item.photoID == capture.photoID && item.name == nil)
    #expect(!item.isWrittenWithoutPhoto)
    let status = try await target.syncStatus()
    #expect(status.totalCount == 1 && status.unsyncedItemCount == 0)
    try await target.read { (db, _) throws -> Void in
      #expect(try String.fetchOne(db, sql: "SELECT state FROM local_photos") == "awaiting")
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM item_edits") == 0)
    }
  }

  @Test(arguments: [false, true])
  func recoversArchivedWriteAndDraft(draftOnly: Bool) async throws {
    let active = try openDatabase()
    let folder = try #require(active.recordsFolder?.deletingLastPathComponent())
    let target = active.recordStorage(ticket: ticket, build: build)
    try await head(target, high: 0)
    try await target.finishSyncRead(through: 0, atMs: fixtureTime)
    let tree = folder.appending(path: "honome.unreadable-write.sqlite.records")
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let archiveFile = tree.deletingPathExtension()
    let queue = try SQLiteAccountDatabase.connect(path: archiveFile.path)
    _ = try SQLiteAccountDatabase.make(
      queue: queue, build: build.number, at: recordDate(fixtureTime), restoring: account)
    let archive = SQLiteAccountDatabase(
      queue: queue, recordsFolder: folder.appending(path: "source"))
    let source = archive.recordStorage(ticket: ticket, build: build)
    let completed = draftOnly ? nil : try await saveWrittenItem(source)
    let pending = try await queued(source)
    _ = try await writeDraft(source, name: "Unfinished dish", at: fixtureTime + 10)
    let original = try #require(try await source.openWriteDraft().draft?.payload.measurementItemID)
    try await source.write { db, owner in
      try db.execute(
        sql: """
          UPDATE pending_fixes SET deadline_at = ?, remaining_ms = ?
          WHERE account_id = ? AND item_id = ?
          """, arguments: [fixtureTime + 4_000, 3_000, owner, original.recordKey])
      #expect(db.changesCount == 1)
    }
    try queue.close()
    let batch = try #require(try await target.recoveryBatches().first)
    _ = try await target.reconcile(batch)
    #expect(try await target.recoveryBatches().isEmpty)
    #expect(try await queued(target) == pending)
    #expect(try await target.syncStatus().hasDraft)
    let draft = try #require(try await target.openWriteDraft().draft)
    #expect(draft.payload.items.map(\.name) == ["Unfinished dish"])
    let recoveredID = try #require(draft.payload.measurementItemID)
    #expect(recoveredID != original)
    try await target.read { (db, _) throws -> Void in
      #expect(
        try Int.fetchOne(
          db, sql: "SELECT remaining_ms FROM pending_fixes WHERE item_id = ?",
          arguments: [recoveredID.recordKey]) == 3_000)
    }
    if let completed {
      let meal = try #require(try await target.mealSnapshot(id: completed.mealID))
      #expect(meal.items.map(\.name) == ["Written dish"] && meal.place.selection == .home)
      #expect(try await target.syncStatus().unsyncedItemCount == 1)
    }
  }

  @Test func recoversArchivedDraftAfterSavingBeforeTheFirstReceive() async throws {
    let active = try openDatabase()
    let target = active.recordStorage(ticket: ticket, build: build)
    try await archiveDraft(for: active)
    let batch = try #require(try await target.recoveryBatches().first)
    let revision = try await writeDraft(target, name: "New dish", at: fixtureTime + 100)
    _ = try await target.completeWriteDraft(expectedRevision: revision, atMs: fixtureTime + 101)
    await #expect(throws: RecordStoreError.recoveryNotReady) {
      try await target.reconcile(batch)
    }

    try await finishInitialReceive(target)
    _ = try await target.reconcile(batch)

    let recovered = try #require(try await target.openWriteDraft().draft)
    #expect(recovered.payload.items.map(\.name) == ["Archived draft"])
    #expect(try await target.recoveryBatches().isEmpty)
  }

  @Test(arguments: [-100, 100])
  func waitsUntilTheLocalDraftIsCleared(timeDifference: Int64) async throws {
    let active = try openDatabase()
    let firstSession = active.recordStorage(ticket: ticket, build: build)
    try await archiveDraft(for: active)
    let revision = try await writeDraft(
      firstSession, name: "Local draft", at: fixtureTime + timeDifference)
    let target = active.recordStorage(ticket: ticket, build: build)
    try await finishInitialReceive(target)
    let batch = try #require(try await target.recoveryBatches().first)

    _ = try await target.reconcile(batch)
    #expect(try await target.recoveryBatches() == [batch])
    let opened = try #require(try await target.openWriteDraft().draft)
    #expect(opened.payload.items.map(\.name) == ["Local draft"])
    #expect(opened.revision == revision)

    try await target.discardWriteDraft(expectedRevision: opened.revision, atMs: fixtureTime + 200)
    _ = try await target.reconcile(batch)
    #expect(
      try await target.openWriteDraft().draft?.payload.items.map(\.name) == ["Archived draft"])
    #expect(try await target.recoveryBatches().isEmpty)
  }

  @Test(arguments: [false, true])
  func defersArchivedDraftWhileAnEditorHasNoMeasurement(save: Bool) async throws {
    let active = try openDatabase()
    let target = active.recordStorage(ticket: ticket, build: build)
    try await archiveDraft(for: active)
    try await finishInitialReceive(target)
    let batch = try #require(try await target.recoveryBatches().first)
    let opened = try await target.openWriteDraft()
    #expect(opened.revision == 0)

    _ = try await target.reconcile(batch)
    #expect(try await target.recoveryBatches() == [batch])
    if save {
      let meal = try rid()
      let snapshot = RecordWriteMealSnapshot(
        mealID: meal, startedAt: fixtureTime, startedOffsetMinutes: 540, lastAt: fixtureTime,
        lastOffsetMinutes: 540, wasCurrent: true, decision: nil, shop: nil)
      let input = RecordWriteDraftPayload(
        openedAt: fixtureTime, offsetMinutes: 540, entry: .add(to: snapshot),
        items: [.init(name: "Added dish")], mealChoice: .current)
      let revision = try await target.updateWriteDraft(
        input, expectedRevision: opened.revision, updatedAt: fixtureTime + 10)
      let saved = try await target.completeWriteDraft(
        expectedRevision: revision, atMs: fixtureTime + 11)
      #expect(try await target.mealSnapshot(id: saved.mealID)?.items.map(\.name) == ["Added dish"])
    } else {
      try await target.discardWriteDraft(expectedRevision: opened.revision, atMs: fixtureTime + 10)
    }

    _ = try await target.reconcile(batch)
    #expect(
      try await target.openWriteDraft().draft?.payload.items.map(\.name) == ["Archived draft"])
    #expect(try await target.recoveryBatches().isEmpty)
  }

  @Test func emptyArchivedDraftDoesNotAdvanceAnOpenRevision() async throws {
    let active = try openDatabase()
    let target = active.recordStorage(ticket: ticket, build: build)
    try await archiveDraft(for: active, empty: true)
    try await finishInitialReceive(target)
    let opened = try await target.openWriteDraft()

    for batch in try await target.recoveryBatches() {
      _ = try await target.reconcile(batch)
    }

    #expect(try await target.recoveryBatches().isEmpty)
    #expect(try await target.openWriteDraft().revision == opened.revision)
    try await target.discardWriteDraft(expectedRevision: opened.revision, atMs: fixtureTime + 10)
  }

  @Test(arguments: [false, true])
  func doesNotRestoreAConsumedDraftWhenTheBatchIsRetried(save: Bool) async throws {
    let active = try openDatabase()
    let target = active.recordStorage(ticket: ticket, build: build)
    try await archiveDraft(for: active, incompleteQueue: true)
    try await finishInitialReceive(target)
    let batch = try #require(try await target.recoveryBatches().first)
    _ = try await target.reconcile(batch)
    #expect(try await target.recoveryBatches() == [batch])
    let draft = try #require(try await target.openWriteDraft().draft)
    #expect(draft.payload.items.map(\.name) == ["Archived draft"])
    if save {
      _ = try await target.completeWriteDraft(
        expectedRevision: draft.revision, atMs: fixtureTime + 10)
    } else {
      try await target.discardWriteDraft(expectedRevision: draft.revision, atMs: fixtureTime + 10)
    }

    let restarted = active.recordStorage(ticket: ticket, build: build)
    _ = try await restarted.reconcile(batch)
    #expect(try await restarted.openWriteDraft().draft == nil)
    #expect(try await restarted.recoveryBatches() == [batch])
  }

  @Test func restoresWriteWaitingForItsPairedPlaceAcrossServerGenerations() async throws {
    let source = try openStorage()
    let completed = try await saveWrittenItem(source)
    let pending = try await queued(source)
    let written = try #require(pending.first { $0.kind == "write" })
    let place = try #require(pending.first { $0.kind == "place" })
    let target = try openStorage()
    try await head(target, high: 2)
    try await receive(target, written, seq: 1, high: 2)
    #expect(try await target.mealSnapshot(id: completed.mealID) == nil)
    try await target.read { (db, owner) throws -> Void in
      #expect(
        try String.fetchOne(
          db, sql: "SELECT reason FROM inbox WHERE account_id = ? AND op = ?",
          arguments: [owner, written.op]) == "dependency")
    }

    let replacement = UUID().recordKey
    try await target.resetSync(epoch: replacement)
    try await target.finishSyncRead(through: 0, atMs: fixtureTime + 7)
    #expect(try await target.mealSnapshot(id: completed.mealID) == nil)
    try await receive(target, place, seq: 1, high: 1, epoch: replacement)
    try await target.finishSyncRead(through: 1, atMs: fixtureTime + 8)

    let restored = try #require(try await target.mealSnapshot(id: completed.mealID))
    #expect(restored.items.map(\.name) == ["Written dish"])
    #expect(restored.place.selection == .home)
    #expect(try await queued(target) == pending)
    try await target.read { (db, owner) throws -> Void in
      #expect(
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM retained_changes WHERE account_id = ? AND op = ?",
          arguments: [owner, written.op]) == 0)
    }
  }

  private func archiveDraft(
    for active: SQLiteAccountDatabase, empty: Bool = false, incompleteQueue: Bool = false
  ) async throws {
    let folder = try #require(active.recordsFolder?.deletingLastPathComponent())
    let tree = folder.appending(path: "honome.unreadable-draft.sqlite.records")
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let queue = try SQLiteAccountDatabase.connect(path: tree.deletingPathExtension().path)
    _ = try SQLiteAccountDatabase.make(
      queue: queue, build: build.number, at: recordDate(fixtureTime), restoring: account)
    let archive = SQLiteAccountDatabase(queue: queue, recordsFolder: tree)
    let source = archive.recordStorage(ticket: ticket, build: build)
    if incompleteQueue {
      _ = try await saveWrittenItem(source)
      try await source.write { db, owner in
        try db.execute(
          sql: "UPDATE outbox SET body = ? WHERE account_id = ? AND kind = 'write'",
          arguments: [Data(), owner])
      }
    }
    let revision = try await writeDraft(source, name: "Archived draft", at: fixtureTime + 10)
    if empty {
      try await source.discardWriteDraft(expectedRevision: revision, atMs: fixtureTime + 11)
    }
    try queue.close()
  }

  private func finishInitialReceive(_ storage: RecordStorage) async throws {
    try await head(storage, high: 0)
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
  }

  private struct Change: Equatable, Sendable {
    let op: String
    let kind: String
    let raw: Data

    init(op: String, kind: String, raw: Data) {
      self.op = op
      self.kind = kind
      self.raw = raw
    }

    init(_ op: String, _ kind: String, _ value: some Encodable) throws {
      self.init(op: op, kind: kind, raw: try APICodec.encoder().encode(value))
    }
  }

  private enum NameShape { case original, missing, null, nullValue }

  private func writtenWithName(_ input: Change, name: NameShape) throws -> Change {
    var body = try #require(JSONSerialization.jsonObject(with: input.raw) as? [String: Any])
    var item = try #require(body["item"] as? [String: Any])
    var member = try #require(body["membership"] as? [String: Any])
    let op = try rid().recordKey
    let itemID = try rid().recordKey
    body["op"] = op
    body["saveId"] = op
    body["pairedPlaceId"] = NSNull()
    item["itemId"] = itemID
    item["saveId"] = op
    member["itemId"] = itemID
    member["saveId"] = op
    member["op"] = op
    member["shownDecisionId"] = NSNull()
    member["choice"] = "automatic"
    body["item"] = item
    body["membership"] = member
    if var location = body["location"] as? [String: Any] {
      location["itemId"] = itemID
      location["op"] = op
      location["saveId"] = op
      body["location"] = location
    }
    switch name {
    case .original: break
    case .missing: body.removeValue(forKey: "name")
    case .null: body["name"] = NSNull()
    case .nullValue: body["name"] = ["value": NSNull()]
    }
    return try .init(op: op, kind: "write", raw: JSONSerialization.data(withJSONObject: body))
  }

  private var account: RememberedAccount {
    .init(ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime))
  }

  private func writeDraft(
    _ storage: RecordStorage, name: String, at: Int64
  ) async throws -> Int64 {
    let prior = try await storage.openWriteDraft().revision
    let item = try await storage.beginWriteDraftLocation(openedAt: at, expectedRevision: prior)
    let payload = RecordWriteDraftPayload(
      openedAt: at, offsetMinutes: 540, entry: .plus(currentMeal: nil),
      items: [.init(name: name)], selectedPlace: .home, mealChoice: .new,
      measurementItemID: item)
    return try await storage.updateWriteDraft(payload, expectedRevision: prior, updatedAt: at)
  }

  private func saveWrittenItem(_ storage: RecordStorage) async throws -> RecordWriteCompletion {
    let revision = try await writeDraft(storage, name: "Written dish", at: fixtureTime)
    return try await storage.completeWriteDraft(expectedRevision: revision, atMs: fixtureTime + 1)
  }

  private func queued(_ storage: RecordStorage) async throws -> [Change] {
    try await storage.read { db, _ in
      try Row.fetchAll(db, sql: "SELECT op, kind, body FROM outbox ORDER BY kind, op").map {
        Change(op: $0["op"], kind: $0["kind"], raw: $0["body"])
      }
    }
  }

  private func head(_ storage: RecordStorage, high: Int) async throws {
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
  }

  private func receive(
    _ storage: RecordStorage, _ change: Change, seq: Int, high: Int, epoch: String? = nil
  ) async throws {
    let entry = RecordsChangesResponseEntriesItem(
      seq: seq, op: change.op, kind: change.kind, body: String(decoding: change.raw, as: UTF8.self),
      digest: OriginalPhoto.digest(change.raw))
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch ?? self.epoch, high: high, entries: [entry],
        more: seq < high),
      through: high, atMs: fixtureTime + 6)
  }

  private func permutations<T>(_ values: [T]) -> [[T]] {
    guard !values.isEmpty else { return [[]] }
    return values.indices.flatMap { index in
      var rest = values
      let first = rest.remove(at: index)
      return permutations(rest).map { [first] + $0 }
    }
  }
}
