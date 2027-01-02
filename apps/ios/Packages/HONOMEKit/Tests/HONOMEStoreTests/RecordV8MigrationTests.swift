import Foundation
import GRDB
import Testing

@testable import HONOMEStore

struct RecordV8MigrationTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func build1015UpgradePreservesRecordsAndPendingWork() async throws {
    let files = SQLiteAccountFiles(folder: workspace.directory)
    try FileManager.default.createDirectory(at: files.folder, withIntermediateDirectories: true)
    let queue = try SQLiteAccountDatabase.connect(path: files.file.path)
    let account = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "", signedInAt: recordDate(fixtureTime))
    _ = try SQLiteAccountDatabase.make(
      queue: queue, build: 1015, at: recordDate(fixtureTime), restoring: account)
    let legacy = SQLiteAccountDatabase(queue: queue, recordsFolder: files.recordsDirectory)
    let storage = legacy.recordStorage(ticket: ticket, build: .init(version: "1", number: 1015))
    let saved = try cap()
    let meal = try rid()
    let shop = try rid()
    let shopName = "fixture shop"  // check-literals: allow test input
    let place = RecordPlace.newShop(id: shop, name: shopName)
    let draft = try await storage.protect(
      jpeg(), capture: saved, intent: .init(selectedPlace: place))
    let shown = RecordSaveView(
      itemID: saved.itemID, revision: draft.revision, mealID: meal, action: .new, basis: .automatic,
      count: 1, place: place, shownDecisionID: nil, choice: .selected)
    _ = try await storage.access { try $0.save(capture: saved, shown: shown, atMs: fixtureTime) }

    var edit = RecordEditDraftPayload(start: try await storage.itemEditContext(saved.itemID))
    edit.name = "fixture name"  // check-literals: allow test input
    _ = try await storage.completeItemEdit(
      edit, expectedRevision: 0, unnamedLabel: "", atMs: fixtureTime + 1, offsetMinutes: 540)
    var pendingEdit = RecordEditDraftPayload(start: try await storage.itemEditContext(saved.itemID))
    pendingEdit.memo = "fixture edit draft"  // check-literals: allow test input
    let editRevision = try await storage.itemEditDraftRevision(saved.itemID)
    _ = try await storage.writeItemEditDraft(
      pendingEdit, expectedRevision: editRevision, updatedAt: fixtureTime + 2)
    let memoContext = try #require(try await storage.openMealMemo(meal).context)
    var memo = RecordMealMemoDraftPayload(start: memoContext)
    memo.text = "fixture meal memo"  // check-literals: allow test input
    _ = try await storage.completeMealMemo(
      memo, expectedRevision: 0, atMs: fixtureTime + 3, offsetMinutes: 540)
    let memoDraft = try await storage.openMealMemo(meal)
    var pendingMemo = RecordMealMemoDraftPayload(start: try #require(memoDraft.context))
    pendingMemo.text = "fixture meal draft"  // check-literals: allow test input
    _ = try await storage.writeMealMemoDraft(
      pendingMemo, expectedRevision: memoDraft.revision, updatedAt: fixtureTime + 4)
    let pendingPhoto = try cap(fixtureTime + 4)
    _ = try await storage.protect(jpeg(), capture: pendingPhoto)
    let originals = try await [
      storage.originalURL(for: saved), storage.originalURL(for: pendingPhoto),
    ]
    let bytes = try originals.map { try Data(contentsOf: $0) }
    await storage.stopPreviewWork()
    // The fixture uses current save and edit APIs. Recreate the 1015 schema before reopening it.
    try await queue.write { db in
      try removeV10Schema(db)
      try db.execute(
        sql: """
          DROP VIEW record_meal_items;
          DROP VIEW record_memberships;
          DROP TABLE write_drafts;
          DROP TABLE arranged_items;
          DROP TABLE arrangements;
          ALTER TABLE item_edits DROP COLUMN pair_op;
          UPDATE sync_state SET decoder_version = 3;
          DELETE FROM grdb_migrations WHERE identifier IN ('v8', 'v9');
          """)
    }
    let before = try retainedRows(queue)
    #expect(!before["outbox", default: []].isEmpty)
    #expect(!before["outbox_items", default: []].isEmpty)
    try queue.close()

    for _ in 0..<2 {
      guard case .ready(let database) = try files.openExisting(),
        let upgraded = database as? SQLiteAccountDatabase
      else {
        Issue.record("The 1015 fixture did not reopen")
        return
      }
      try await upgraded.queue.read { db throws in
        #expect(
          try String.fetchOne(
            db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid DESC LIMIT 1")
            == SQLiteAccountDatabase.migrations.last)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM arrangements") == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM arranged_items") == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT count(pair_op) FROM item_edits") == 0)
      }
      #expect(try retainedRows(upgraded.queue) == before)
      #expect(try originals.map { try Data(contentsOf: $0) } == bytes)

      let current = upgraded.recordStorage(ticket: ticket, build: .init(version: "1", number: 1016))
      let request = req(pendingPhoto.atMs, sheet: meal)
      let days = try await current.daysSnapshot(request)
      let day = try #require(days.days.first?.meals.first)
      #expect(day.id == meal)
      #expect(day.items.map(\.id) == [saved.itemID])
      #expect(day.items.first?.photoID == saved.photoID)
      #expect(day.place == .shop(shopName))
      #expect(day.memoExcerpt == memo.text)
      let detail = try #require(try await current.mealSnapshot(id: meal))
      #expect(detail.items.map(\.id) == [saved.itemID])
      #expect(detail.items.first?.name == edit.name)
      #expect(detail.appearances.first?.photo?.photoID == saved.photoID)
      #expect(detail.memo == memo.text)
      let band = try await current.recordSnapshot(request)
      #expect(band.band == .current)
      #expect(band.meal?.id == meal)
      #expect(band.meal?.items.first?.photoID == saved.photoID)
      #expect(band.sheet == band.meal)
      #expect(band.accountUnsentCount == 1)
      let shops = try await current.previousShopCatalog(search: .camera(nil))
      #expect(shops.projections.map(\.id) == [shop.recordKey])
      #expect(shops.projections.first?.lastAtMs == saved.atMs)
      #expect(
        try await current.resumeRecordSelection(itemID: pendingPhoto.itemID).capture.context
          == pendingPhoto)
      try upgraded.queue.close()
    }
  }

  private func retainedRows(_ reader: any DatabaseReader) throws -> [String: [[DatabaseValue
    .Storage]]]
  {
    let tables = [
      "items", "photos", "item_photos", "local_photos", "roll_jobs", "meals", "memberships",
      "item_locations", "shops", "place_decisions", "item_edits", "drafts", "edit_drafts",
      "meal_memos", "meal_memo_drafts", "outbox", "outbox_items", "sync_state",
    ]
    return try reader.read { db in
      try Dictionary(
        uniqueKeysWithValues: tables.map { table in
          let rows = try Row.fetchAll(db, sql: "SELECT rowid, * FROM \(table) ORDER BY rowid")
          let added = ["pair_op", "counts_as_latest", "save_group"]
          return (table, rows.map { $0.filter { !added.contains($0.0) }.map { $0.1.storage } })
        })
    }
  }
}
