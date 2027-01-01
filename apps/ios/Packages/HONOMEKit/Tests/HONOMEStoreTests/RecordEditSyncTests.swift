import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

@Suite struct RecordEditSyncTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  let label = "Fixture unnamed"

  @Test func declinedRepairsAlreadyProjectedLegacyEdit() async throws {
    let target = try openStorage()
    let capture = try cap()
    let saved = try await take(target, capture)
    let body = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 1),
      itemId: capture.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 0,
      name: .init(value: "fixture"), memo: .init(value: "memo"),
      feeling: .init(
        value: nil, answeredAt: recordDate(fixtureTime), surface: "card", declined: true))
    try await target.access { store in
      try store.write { db, _ in
        try store.projectItemEdit(db, body)
        try db.execute(sql: "UPDATE item_edits SET value = NULL WHERE field = 'feeling'")
        try store.projectItemEdit(db, body)
      }
    }
    let item = try #require(
      try await target.recordSnapshot(req(fixtureTime + 1, sheet: saved.mealID)).sheet?.items.first)
    #expect(item.editFields.feeling.answer == .declined)
    #expect(item.name == "fixture")
    #expect(item.memo == "memo")
  }

  @Test func lateSaveReleasesReverseOrderedEdits() async throws {
    let source = try openStorage()
    let target = try openStorage()
    let capture = try cap()
    _ = try await take(source, capture)
    let save = try await saveBody(source, capture)
    let newer = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 5),
      itemId: capture.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 0,
      name: .init(value: "new"),
      feeling: .init(
        value: .love, answeredAt: recordDate(fixtureTime + 2),
        surface: "futureSurface"))
    let older = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 1),
      itemId: capture.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 0,
      name: .init(value: "old"), memo: .init(value: "memo"))
    let epoch = UUID().recordKey
    try await head(target, epoch, high: 3)
    try await page(
      target, epoch, high: 3,
      entries: [
        entry(1, newer.op, "edit", newer), entry(2, older.op, "edit", older),
      ])
    let holds = try await target.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT reason FROM inbox WHERE account_id = ? ORDER BY seq",
        arguments: [owner])
    }
    #expect(holds == ["dependency", "dependency"])
    try await page(target, epoch, high: 3, entries: [entry(3, save.op, "save", save)])
    let fields = try await target.itemEditContext(capture.itemID).fields
    #expect(fields.name.value == "new")
    #expect(fields.memo.value == "memo")
    #expect(fields.feeling.value == .love)
    #expect(fields.feeling.answeredAt == fixtureTime + 2)
  }

  @Test(arguments: [true, false])
  func olderDecoderReplayKeepsExactBody(upgradeBeforeReset: Bool) async throws {
    let source = try openStorage()
    let target = try openStorage()
    let capture = try cap()
    _ = try await take(source, capture)
    let save = try await saveBody(source, capture)
    let edit = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 1),
      itemId: capture.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 0,
      name: .init(value: "fixture"))
    let old = UUID().recordKey
    let change = try entry(2, edit.op, "edit", edit)
    try await head(target, old, high: 2)
    try await page(target, old, high: 2, entries: [entry(1, save.op, "save", save)])
    try await target.write { db, owner in
      try db.execute(
        sql: """
          UPDATE sync_state SET decoder_version = 1, cursor = 2, anchor = ?,
            initial_done = 1, missing_checked_epoch = epoch WHERE account_id = ?
          """,
        arguments: [change.op, owner])
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id,seq,op,kind,raw,digest,applied,reason)
          VALUES (?,2,?,'edit',?,?,0,'unknown_kind')
          """, arguments: [owner, change.op, change.body.map { Data($0.utf8) }, change.digest])
    }
    if upgradeBeforeReset {
      #expect(try await !retentionIsSafe(target))
      _ = try await target.recoverOnLaunch()
      #expect(try await target.itemEditContext(capture.itemID).fields.name.value == "fixture")
      #expect(try await retentionIsSafe(target))
    }
    let epoch = UUID().recordKey
    try await target.resetSync(epoch: epoch)
    if !upgradeBeforeReset { _ = try await target.recoverOnLaunch() }
    try await head(target, epoch, high: 1)
    try await page(target, epoch, high: 1, entries: [entry(1, save.op, "save", save)])
    try await target.finishSyncRead(through: 1, atMs: fixtureTime + 10)
    #expect(try await target.itemEditContext(capture.itemID).fields.name.value == "fixture")
    let batch = try #require(
      try await target.syncOutbound(atMs: fixtureTime + 10, excluding: []).first)
    let request = try await target.beginSyncCommit(batch, epoch: epoch, atMs: fixtureTime + 10)
    #expect(request.operations.map(\.op) == [change.op])
    #expect(request.operations.first?.body == change.body)
    #expect(request.operations.first?.digest == change.digest)
  }

  @Test func competingReceiptAllowsPendingEditAfterReopenBeforeListArrives() async throws {
    let localDB = try openDatabase()
    let folder = try #require(localDB.recordsFolder?.deletingLastPathComponent())
    let files = SQLiteAccountFiles(folder: folder)
    let build = RecordBuild(version: "1", number: 478)
    let local = localDB.recordStorage(ticket: ticket, build: build)
    let remote = try openStorage()
    let capture = try cap()
    _ = try await take(local, capture)
    _ = try await take(remote, capture)
    let canonical = try await saveBody(remote, capture)
    let epoch = UUID().recordKey
    try await head(local, epoch, high: 0)
    var draft = RecordEditDraftPayload(start: try await local.itemEditContext(capture.itemID))
    draft.name = "kept after competition"
    _ = try await local.completeItemEdit(
      draft, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    #expect(try await local.syncOutboundEdits(atMs: fixtureTime, limit: 1, after: nil).isEmpty)
    let pending = try #require(try await local.syncOutbound(atMs: fixtureTime, excluding: []).first)
    let request = try await local.beginSyncCommit(pending, epoch: epoch, atMs: fixtureTime)
    let entry = try entry(1, canonical.op, "save", canonical)
    try await local.acceptSyncCommit(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 1,
        results: request.operations.map { operation in
          .init(
            op: operation.op, result: .alreadySaved,
            entry: .init(
              seq: entry.seq,
              op: entry.op, kind: entry.kind, body: entry.body, digest: entry.digest), photoId: nil)
        }), request: request, atMs: fixtureTime)
    try localDB.queue.close()
    guard case .ready(let reopened) = try files.openExisting(),
      let reopened = reopened as? SQLiteAccountDatabase
    else {
      Issue.record("Expected reopened account database")
      return
    }
    let storage = reopened.recordStorage(ticket: ticket, build: build)
    _ = try await storage.recoverOnLaunch()
    let repair = try #require(
      try await storage.syncOutboundBeforeEdits(atMs: fixtureTime, excluding: [], readySaves: nil)
        .first)
    #expect(repair.prepare?.photoId == capture.photoID.recordKey)
    _ = try await storage.beginSyncCommit(repair, epoch: epoch, atMs: fixtureTime)
    #expect(
      try await storage.syncOutboundBeforeEdits(atMs: fixtureTime, excluding: [], readySaves: [])
        .isEmpty)
    let outgoing = try #require(
      try await storage.syncOutboundEdits(atMs: fixtureTime, limit: 1, after: nil).first)
    let outgoingRequest = try await storage.beginSyncCommit(
      outgoing, epoch: epoch, atMs: fixtureTime)
    #expect(outgoingRequest.operations.map(\.kind) == [.edit])
    #expect(outgoing.prepare == nil)
    #expect(try await storage.itemEditContext(capture.itemID).fields.name.value == draft.name)
  }

  @Test func rescueRestoresPendingEditAndOpaqueDraft() async throws {
    let old = try openDatabase()
    let folder = try #require(old.recordsFolder?.deletingLastPathComponent())
    let files = SQLiteAccountFiles(folder: folder)
    let build = RecordBuild(version: "1", number: 478)
    let source = old.recordStorage(ticket: ticket, build: build)
    let capture = try cap()
    _ = try await take(source, capture)
    let save = try await saveBody(source, capture)
    var local = RecordEditDraftPayload(start: try await source.itemEditContext(capture.itemID))
    local.name = "restored"
    _ = try await source.completeItemEdit(
      local, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime + 1, offsetMinutes: 0)
    let currentRevision = try await source.itemEditDraftRevision(capture.itemID)
    let draftRevision = try await source.writeItemEditDraft(
      local, expectedRevision: currentRevision,
      updatedAt: fixtureTime + 2)
    let oldRaw = try #require(
      try await source.read { db, owner in
        try Data.fetchOne(
          db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'edit'",
          arguments: [owner])
      })
    try await source.write { db, owner in
      try db.execute(
        sql: "UPDATE edit_drafts SET payload = x'00' WHERE account_id = ?", arguments: [owner])
    }
    try old.queue.close()
    try files.quarantine(at: recordDate(fixtureTime))
    let active = try #require(
      try files.create(
        build: 478, at: recordDate(fixtureTime),
        restoring: .init(ticket: ticket, subject: "fixture", email: "", signedInAt: .now))
        as? SQLiteAccountDatabase)
    let target = active.recordStorage(ticket: ticket, build: build)
    let epoch = UUID().recordKey
    try await head(target, epoch, high: 1)
    try await page(target, epoch, high: 1, entries: [entry(1, save.op, "save", save)])
    try await target.finishSyncRead(through: 1, atMs: fixtureTime + 5)
    let batch = try #require(try await target.recoveryBatches().first)
    _ = try await target.reconcile(batch)
    #expect(try await target.recoveryBatches().isEmpty)
    #expect(try await target.itemEditContext(capture.itemID).fields.name.value == "restored")
    #expect(
      try await target.itemEditDrafts() == [
        .unreadable(itemID: capture.itemID.recordKey, revision: draftRevision + 1)
      ])
    let outgoing = try #require(
      try await target.syncOutbound(atMs: fixtureTime + 5, excluding: []).first)
    #expect(outgoing.operations.first.map { Data($0.body.utf8) } == oldRaw)
  }

  @Test func draftOnlyArchiveIsDiscoveredAndKeepsNewerActiveDraft() async throws {
    let active = try openDatabase()
    let folder = try #require(active.recordsFolder?.deletingLastPathComponent())
    let target = active.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let capture = try cap()
    _ = try await take(target, capture)
    let draft = RecordEditDraftPayload(start: try await target.itemEditContext(capture.itemID))
    _ = try await target.writeItemEditDraft(draft, expectedRevision: 0, updatedAt: fixtureTime + 10)
    let epoch = UUID().recordKey
    try await head(target, epoch, high: 0)
    try await target.finishSyncRead(through: 0, atMs: fixtureTime + 10)
    let tree = folder.appending(path: "honome.unreadable-fixture.sqlite.records")
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let archive = try SQLiteAccountDatabase.connect(path: tree.deletingPathExtension().path)
    try SQLiteAccountDatabase.migrate(archive)
    try await archive.write { db in
      try db.execute(
        sql: """
          INSERT INTO edit_drafts (account_id, item_id, meal_id, updated_at, payload, revision)
          VALUES (?, ?, ?, ?, x'00', 99)
          """,
        arguments: [
          ticket.accountId, capture.itemID.recordKey, draft.start.mealID.recordKey, fixtureTime,
        ])
    }
    try archive.close()
    let batch = try #require(try await target.recoveryBatches().first)
    _ = try await target.reconcile(batch)
    #expect(try await target.recoveryBatches().isEmpty)
    #expect(try await target.itemEditDraft(capture.itemID)?.payload == draft)
    #expect(try await target.itemEditDraftRevision(capture.itemID) == 1)
  }

  @Test func localBodyAndAPIExamplesUseTheSameWireForm() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let start = try await storage.itemEditContext(capture.itemID)
    var initial = RecordEditDraftPayload(start: start)
    initial.name = "initial"
    _ = try await storage.completeItemEdit(
      initial, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.name = ""
    draft.memo = "one\ntwo"
    draft.setFeelingAnswer(.like, answeredAt: fixtureTime + 1)
    _ = try await storage.completeItemEdit(
      draft, expectedRevision: 1, unnamedLabel: label, atMs: fixtureTime + 2, offsetMinutes: 0)
    let local = try #require(
      try await storage.read { db, owner in
        try Data.fetchOne(
          db,
          sql: """
            SELECT body FROM outbox WHERE account_id = ? AND kind = 'edit' ORDER BY enqueued_at DESC LIMIT 1
            """, arguments: [owner])
      })
    let value = try APICodec.decoder().decode(EditRecordBody.self, from: local)
    #expect(value.name != nil && value.name?.value == nil)
    #expect(value.memo?.value == draft.memo)
    #expect(value.feeling?.value == .like)
    #expect(try APICodec.encoder().encode(value) == local)
    var root = URL(filePath: #filePath)
    while root.path != "/"
      && !FileManager.default.fileExists(atPath: root.appending(path: "pnpm-workspace.yaml").path)
    { root = root.deletingLastPathComponent() }
    struct Example: Decodable {
      let request: Request
      let response: Response
      struct Request: Decodable { let operations: [RecordsCommitRequestOperationsItem]? }
      struct Response: Decodable { let entries: [RecordsChangesResponseEntriesItem]? }
    }
    for route in ["records-commit", "records-changes"] {
      let examples = try JSONDecoder().decode(
        [Example].self,
        from: Data(
          contentsOf:
            root.appending(path: "packages/api/examples/\(route).json")))
      let bodies = examples.flatMap { example in
        (example.request.operations ?? []).filter { $0.kind == .edit }.map(\.body)
          + (example.response.entries ?? []).filter { $0.kind == "edit" }.compactMap(\.body)
      }
      #expect(!bodies.isEmpty)
      for text in bodies {
        let raw = Data(text.utf8)
        let example = try APICodec.decoder().decode(EditRecordBody.self, from: raw)
        guard
          case .edit(let validated) = try SyncRecordBody(
            kind: "edit", op: example.op, body: raw, owner: example.owner)
        else {
          Issue.record("Expected an edit")
          continue
        }
        #expect(validated == example)
      }
    }
  }

  @Test func threeOfflineEditsAndEarlyListReceiptConverge() async throws {
    let devices = try (0..<3).map { _ in try openStorage() }
    let capture = try cap()
    _ = try await take(devices[0], capture)
    let save = try await saveBody(devices[0], capture)
    let epoch = UUID().recordKey
    for storage in devices {
      try await head(storage, epoch, high: 1)
      try await page(storage, epoch, high: 1, entries: [entry(1, save.op, "save", save)])
    }
    var entries: [RecordsChangesResponseEntriesItem] = []
    var requests: [RecordsCommitRequest] = []
    for (index, storage) in devices.enumerated() {
      let start = try await storage.itemEditContext(capture.itemID)
      var draft = RecordEditDraftPayload(start: start)
      let time = fixtureTime + Int64(index + 1)
      switch index {
      case 0: draft.name = "first name"
      case 1: draft.name = "later name"
      default:
        draft.memo = "independent memo"
        draft.setFeelingAnswer(.okay, answeredAt: time)
      }
      _ = try await storage.completeItemEdit(
        draft, expectedRevision: 0, unnamedLabel: label, atMs: time, offsetMinutes: 0)
      let batch = try #require(
        try await storage.syncOutboundEdits(atMs: time, limit: 1, after: nil).first)
      let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: time)
      let op = try #require(request.operations.first)
      requests.append(request)
      entries.append(
        .init(seq: index + 2, op: op.op, kind: "edit", body: op.body, digest: op.digest))
    }
    for (index, storage) in devices.enumerated() {
      try await page(storage, epoch, high: 4, entries: entries)
      let received = entries[index]
      try await storage.acceptSyncCommit(
        .init(
          owner: ticket.accountId, epoch: epoch, high: 4,
          results: [
            .init(
              op: received.op, result: .committed,
              entry: .init(
                seq: received.seq,
                op: received.op, kind: received.kind, body: received.body, digest: received.digest),
              photoId: nil)
          ]),
        request: requests[index], atMs: fixtureTime + 10)
      let fields = try await storage.itemEditContext(capture.itemID).fields
      #expect(fields.name.value == "later name")
      #expect(fields.memo.value == "independent memo")
      #expect(fields.feeling.value == .okay)
      #expect(try await storage.syncStatus().unsentCount == (index == 0 ? 1 : 0))
      #expect(
        try await storage.read { db, owner in
          try Int.fetchOne(
            db, sql: "SELECT count(*) FROM item_edits WHERE account_id = ?", arguments: [owner])
        } == 4)
    }
  }

  @Test(arguments: [true, false])
  func removedResultDiscardsUnsyncedTextAndSuppressesLateEdits(keepsDraft: Bool) async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let save = try await saveBody(storage, capture)
    let epoch = UUID().recordKey
    try await head(storage, epoch, high: 1)
    try await page(storage, epoch, high: 1, entries: [entry(1, save.op, "save", save)])
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.memo = "copy this"
    _ = try await storage.completeItemEdit(
      draft, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime + 1, offsetMinutes: 0)
    let batch = try #require(
      try await storage.syncOutboundEdits(atMs: fixtureTime + 1, limit: 1, after: nil).first)
    let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: fixtureTime + 1)
    let editOp = try #require(request.operations.first)
    if keepsDraft {
      draft.memo = "existing draft"
      let revision = try await storage.itemEditDraftRevision(capture.itemID)
      _ = try await storage.writeItemEditDraft(
        draft, expectedRevision: revision, updatedAt: fixtureTime + 2)
    }
    try await storage.write { db, owner in
      for reason in ["digest", "invalid_body", "operation_mismatch", "invalid_relation"] {
        try db.execute(
          sql: "INSERT INTO retained_changes VALUES (?, ?, 'edit', ?, ?, ?)",
          arguments: [owner, try rid().recordKey, Data(editOp.body.utf8), editOp.digest, reason])
      }
    }
    let now = recordDate(fixtureTime + 2)
    let remove = try RemoveRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: now,
      itemId: capture.itemID.recordKey, removedAt: now, photoId: capture.photoID.recordKey)
    let deleted = try entry(2, remove.op, "remove", remove)
    try await storage.acceptSyncCommit(
      .init(
        owner: ticket.accountId, epoch: epoch, high: 2,
        results: [
          .init(
            op: editOp.op, result: .removed,
            entry: .init(
              seq: deleted.seq,
              op: deleted.op, kind: deleted.kind, body: deleted.body, digest: deleted.digest),
            photoId: nil)
        ]),
      request: request, atMs: fixtureTime + 2)
    let savedDraft = try await storage.itemEditDraft(capture.itemID)
    #expect(savedDraft?.payload.memo == (keepsDraft ? "existing draft" : nil))
    let late = try EditRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: now,
      itemId: capture.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 0,
      memo: .init(value: "late"))
    let lateEntry = try entry(3, late.op, "edit", late)
    try await page(
      storage, epoch, high: 4,
      entries: [
        deleted, lateEntry,
        .init(
          seq: 4, op: try rid().recordKey, kind: "edit", body: lateEntry.body,
          digest: lateEntry.digest),
      ])
    let leftover = try await storage.read { db, owner in
      try Int.fetchOne(
        db,
        sql: """
          SELECT (SELECT count(*) FROM outbox WHERE account_id = ? AND kind = 'edit')
            + (SELECT count(*) FROM item_edits WHERE account_id = ?)
            + (SELECT count(*) FROM retained_changes WHERE account_id = ? AND kind = 'edit')
            + (SELECT count(*) FROM inbox WHERE account_id = ? AND kind = 'edit' AND raw IS NOT NULL)
          """, arguments: [owner, owner, owner, owner])
    }
    #expect(leftover == 0)
    #expect(
      try await storage.read { db, owner in
        try Bool.fetchOne(
          db,
          sql: """
            SELECT EXISTS (SELECT 1 FROM inbox WHERE account_id = ? AND op = ? AND raw IS NULL
              AND applied = 1 AND suppressed_item_id = ?)
            """, arguments: [owner, late.op, capture.itemID.recordKey])
      } == true)
  }

  @Test(arguments: ["record_not_found", "request_mismatch"])
  func editRejectionKeepsThirdRetryDeadline(code: String) async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let save = try await saveBody(storage, capture)
    let epoch = UUID().recordKey
    try await head(storage, epoch, high: 1)
    try await page(storage, epoch, high: 1, entries: [entry(1, save.op, "save", save)])
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
    draft.memo = "retry fixture"
    _ = try await storage.completeItemEdit(
      draft, expectedRevision: 0, unnamedLabel: label, atMs: fixtureTime, offsetMinutes: 0)
    let times: [Int64] = [0, 60_000, 360_000, 1_260_000]
    for (attempt, time) in times.dropLast().enumerated() {
      let at = fixtureTime + time
      let batch = try #require(
        try await storage.syncOutboundEdits(atMs: at, limit: 1, after: nil).first)
      #expect(batch.rejectionFailures == attempt)
      let request = try await storage.beginSyncCommit(batch, epoch: epoch, atMs: at)
      try await storage.deferSyncCommit(
        request, until: fixtureTime + times[attempt + 1], code: code, rejected: true,
        retryWindowMs: nil)
    }
    let nextWake = fixtureTime + times[2] + 60_000
    try await storage.adjustSyncRetry(atMs: nextWake, release: false)
    #expect(try await storage.syncOutboundEdits(atMs: nextWake, limit: 1, after: nil).isEmpty)
    #expect(try await storage.nextSyncRetry(after: nextWake) == fixtureTime + times[3])
  }

  @Test func newSavePrecedesReplayedEdits() async throws {
    let storage = try openStorage()
    let first = try cap()
    _ = try await take(storage, first)
    let save = try await saveBody(storage, first)
    let epoch = UUID().recordKey
    try await head(storage, epoch, high: 1)
    try await page(storage, epoch, high: 1, entries: [entry(1, save.op, "save", save)])
    for index in 1...20 {
      var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(first.itemID))
      draft.memo = "fixture \(index)"
      let revision = try await storage.itemEditDraftRevision(first.itemID)
      _ = try await storage.completeItemEdit(
        draft, expectedRevision: revision, unnamedLabel: label, atMs: fixtureTime + Int64(index),
        offsetMinutes: 0)
    }
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE outbox SET replay_order = 1 WHERE account_id = ? AND kind = 'edit'",
        arguments: [owner])
    }
    let second = try cap(fixtureTime + 30)
    _ = try await take(storage, second)
    let firstBatch = try #require(
      try await storage.syncOutbound(atMs: fixtureTime + 30, excluding: []).first)
    #expect(firstBatch.prepare == nil)
    let operation = try #require(firstBatch.operations.first)
    let saved = try APICodec.decoder().decode(SaveRecordBody.self, from: Data(operation.body.utf8))
    #expect(saved.item.itemId == second.itemID.recordKey)
    let edits = try await storage.syncOutboundEdits(atMs: fixtureTime + 30, limit: 16, after: nil)
    let cursor = try #require(edits.last?.editCursor)
    let rest = try await storage.syncOutboundEdits(atMs: fixtureTime + 30, limit: 16, after: cursor)
    #expect(edits.count == 16)
    #expect(rest.count == 4)
    #expect(Set((edits + rest).flatMap { $0.operations.map(\.op) }).count == 20)
  }

  @Test func correctedEditInNewGenerationReleasesRetention() async throws {
    let storage = try openStorage()
    let capture = try cap()
    _ = try await take(storage, capture)
    let save = try await saveBody(storage, capture)
    let oldEpoch = UUID().recordKey
    try await head(storage, oldEpoch, high: 2)
    let op = try rid().recordKey
    let edit = EditRecordBody(
      owner: ticket.accountId, op: op, changedAt: recordDate(fixtureTime + 1),
      itemId: capture.itemID.recordKey, installId: install.recordKey, build: 478, offsetMin: 0,
      memo: .init(value: "valid"))
    let valid = try entry(2, op, "edit", edit)
    let invalid = RecordsChangesResponseEntriesItem(
      seq: 2, op: op, kind: "edit",
      body: valid.body?.replacingOccurrences(of: "valid", with: "altered"), digest: valid.digest)
    let saved = try entry(1, save.op, "save", save)
    try await page(storage, oldEpoch, high: 2, entries: [saved, invalid])
    let newEpoch = UUID().recordKey
    try await storage.resetSync(epoch: newEpoch)
    #expect(try await storage.syncStatus().heldCount == 1)
    try await head(storage, newEpoch, high: 2)
    try await page(storage, newEpoch, high: 2, entries: [saved, valid])
    try await storage.finishSyncRead(through: 2, atMs: fixtureTime + 10)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE sync_state SET missing_checked_epoch = epoch WHERE account_id = ?",
        arguments: [owner])
    }
    #expect(try await storage.itemEditContext(capture.itemID).fields.memo.value == "valid")
    #expect(try await retentionIsSafe(storage))
  }

  @Test func unreadableDraftTableDoesNotPreventRecoveryCompletion() async throws {
    let active = try openDatabase()
    let folder = try #require(active.recordsFolder?.deletingLastPathComponent())
    let target = active.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let epoch = UUID().recordKey
    try await head(target, epoch, high: 0)
    try await target.finishSyncRead(through: 0, atMs: fixtureTime)
    let tree = folder.appending(path: "honome.unreadable-drafts.sqlite.records")
    let file = tree.deletingPathExtension()
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let archive = try SQLiteAccountDatabase.connect(path: file.path)
    try SQLiteAccountDatabase.migrate(archive)
    let offset = try await archive.write { db in
      try db.execute(
        sql: "INSERT INTO edit_drafts (account_id, item_id, revision) VALUES (?, ?, 1)",
        arguments: [ticket.accountId, try rid().recordKey])
      let page = try #require(
        try Int.fetchOne(
          db, sql: "SELECT rootpage FROM sqlite_schema WHERE name = 'edit_drafts'"))
      let size = try #require(try Int.fetchOne(db, sql: "PRAGMA page_size"))
      return (page - 1) * size
    }
    try archive.close()
    let batch = try #require(try await target.recoveryBatches().first)
    let handle = try FileHandle(forWritingTo: file)
    try handle.seek(toOffset: UInt64(offset))
    try handle.write(contentsOf: Data([0]))
    try handle.close()
    _ = try await target.reconcile(batch)
    #expect(
      FileManager.default.fileExists(
        atPath: tree.appending(path: ticket.accountId + ".reconciled").path))
    #expect(try await target.recoveryBatches().isEmpty)
  }

  @Test(arguments: [true, false])
  func archivedDraftsSurviveIndexOrPayloadDamage(damageIndex: Bool) async throws {
    let active = try openDatabase()
    let folder = try #require(active.recordsFolder?.deletingLastPathComponent())
    let target = active.recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
    let epoch = UUID().recordKey
    try await head(target, epoch, high: 0)
    try await target.finishSyncRead(through: 0, atMs: fixtureTime)
    let tree = folder.appending(path: "honome.unreadable-partial.sqlite.records")
    let file = tree.deletingPathExtension()
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    let archive = try SQLiteAccountDatabase.connect(path: file.path)
    try SQLiteAccountDatabase.migrate(archive)
    let items = try (0..<3).map { try rid(fixtureTime + Int64($0)) }
    let (indexPage, pageSize) = try await archive.write { db in
      let size = try #require(try Int.fetchOne(db, sql: "PRAGMA page_size"))
      for (offset, item) in items.enumerated() {
        let payload = offset == 1 ? Data(repeating: 0xD7, count: 4 * size) : Data([0])
        try db.execute(
          sql: """
            INSERT INTO edit_drafts (account_id, item_id, meal_id, updated_at, payload, revision)
            VALUES (?, ?, ?, ?, ?, 1)
            """,
          arguments: [ticket.accountId, item.recordKey, items[0].recordKey, fixtureTime, payload])
      }
      let page = try #require(
        try Int.fetchOne(
          db,
          sql: "SELECT rootpage FROM sqlite_schema WHERE name = 'sqlite_autoindex_edit_drafts_1'"))
      return (page, size)
    }
    try archive.close()
    let batch = try #require(try await target.recoveryBatches().first)
    if damageIndex {
      try damageArchive(file, offset: (indexPage - 1) * pageSize, bytes: Data([0]))
    } else {
      let contents = try Data(contentsOf: file)
      let overflow = try #require(
        stride(from: pageSize, to: contents.count, by: pageSize).first {
          contents[$0..<($0 + 4)].contains { $0 != 0 }
            && contents[($0 + 4)..<($0 + 24)].allSatisfy { $0 == 0xD7 }
        })
      // Sever a multi-page payload before the end of its recorded byte count.
      try damageArchive(file, offset: overflow, bytes: Data(repeating: 0, count: 4))
    }
    _ = try await target.reconcile(batch)
    let recovered = try await target.itemEditDrafts()
    let expected = damageIndex ? items : [items[0], items[2]]
    #expect(recovered == expected.map { .unreadable(itemID: $0.recordKey, revision: 2) })
    #expect(try await target.recoveryBatches().isEmpty)
    #expect(
      FileManager.default.fileExists(
        atPath: tree.appending(path: ticket.accountId + ".reconciled").path))
  }

  private func damageArchive(_ file: URL, offset: Int, bytes: Data) throws {
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seek(toOffset: UInt64(offset))
    try handle.write(contentsOf: bytes)
  }

  private func retentionIsSafe(_ storage: RecordStorage) async throws -> Bool {
    try await storage.access { store in
      try store.read { db, _ in try store.retentionIsSafe(db) }
    }
  }

  func head(_ storage: RecordStorage, _ epoch: String, high: Int) async throws {
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: high, needPhotoIds: [], more: false))
  }

  func page(
    _ storage: RecordStorage, _ epoch: String, high: Int,
    entries: [RecordsChangesResponseEntriesItem]
  ) async throws {
    try await storage.receiveSyncPage(
      .init(
        owner: ticket.accountId, epoch: epoch, high: high, entries: entries,
        more: entries.last?.seq != high), through: high)
  }

  func entry(_ seq: Int, _ op: String, _ kind: String, _ body: some Encodable) throws
    -> RecordsChangesResponseEntriesItem
  {
    RecordSyncPerformanceTests.entry(seq, op, kind, try APICodec.encoder().encode(body))
  }
}
