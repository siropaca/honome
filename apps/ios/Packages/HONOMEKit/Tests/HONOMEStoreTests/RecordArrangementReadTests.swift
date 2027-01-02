import Foundation
import GRDB
import Testing

@testable import HONOMEStore

struct RecordArrangementReadTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8])
  func photoRatioFollowsOrientation(_ orientation: Int) {
    #expect(
      RecordPhotoAttributes.displayAspectRatio(
        pixelWidth: 400, pixelHeight: 300, orientation: orientation)
        == (orientation < 5 ? 4.0 / 3.0 : 0.75))
  }

  @Test func missingPhotoDimensionsUsePortraitRatio() {
    #expect(
      RecordPhotoAttributes.displayAspectRatio(pixelWidth: nil, pixelHeight: nil, orientation: nil)
        == 0.75)
    #expect(
      RecordPhotoAttributes.displayAspectRatio(pixelWidth: 400, pixelHeight: 0, orientation: 6)
        == 0.75)
  }

  @Test(.timeLimit(.minutes(1))) func movedGroupUsesItsLeadAndKeepsEachPhoto() async throws {
    let storage = try openStorage()
    let tied = try [cap(), cap()].sorted { $0.itemID.recordKey < $1.itemID.recordKey }
    let captures = try tied + [cap(fixtureTime + 120_000)]
    let lead = captures[0]
    let moved = try rid()
    let pair = try rid()
    let shop = try rid()
    let shopName = "fixture shop"  // check-literals: allow test input
    let original = try await take(
      storage, lead, .init(selectedPlace: .newShop(id: shop, name: shopName)))
    for capture in captures.dropFirst() {
      _ = try await take(storage, capture)
    }
    let standalone = try cap(fixtureTime + 60_000)
    let latest = try await take(storage, standalone, .init(mode: .new))
    let request = req(fixtureTime + 130_000, sheet: moved)
    let observation = try await storage.observeDays(
      now: { recordDate(fixtureTime + 130_000) }, timeZone: { .gmt })
    var days = observation.makeAsyncIterator()
    let initial = try #require(try await days.next())
    #expect(initial.days.flatMap(\.meals).count == 2)

    try await storage.write { db, owner in
      try db.execute(sql: "INSERT INTO meals VALUES (?, ?)", arguments: [owner, moved.recordKey])
      for capture in captures {
        // A non-leading member can have a different effective membership.
        try db.execute(
          sql: "INSERT INTO arranged_items VALUES (?, ?, ?, ?, ?)",
          arguments: [
            owner, capture.itemID.recordKey,
            capture.itemID == lead.itemID ? moved.recordKey : original.mealID.recordKey,
            lead.itemID.recordKey, pair.recordKey,
          ])
      }
    }

    let next = try #require(try await days.next())
    let listed = next.days.flatMap(\.meals)
    #expect(listed.map(\.id) == [latest.mealID, moved])
    #expect(listed.last?.items.map(\.id) == [lead.itemID])
    #expect(listed.last?.items.first?.photoID == lead.photoID)
    #expect(try await storage.mealSnapshot(id: original.mealID) == nil)
    let detail = try #require(try await storage.mealSnapshot(id: moved))
    #expect(detail.items.map(\.id) == [lead.itemID])
    #expect(detail.items.first?.atMs == lead.atMs)
    #expect(detail.items.first?.photos.map(\.itemID) == captures.map(\.itemID))
    #expect(detail.items.first?.photos.map(\.photoID) == captures.map(\.photoID))
    #expect(detail.items.first?.photos.map(\.atMs) == captures.map(\.atMs))
    #expect(detail.items.first?.photos.map(\.pixelWidth) == [8, 8, 8])
    #expect(detail.items.first?.photos.map(\.pixelHeight) == [6, 6, 6])
    #expect(detail.items.first?.photos.map(\.orientation) == [1, 1, 1])
    #expect(detail.appearances.first?.photo?.photoID == lead.photoID)
    for capture in captures {
      let editing = try await storage.editedItemSnapshot(
        capture.itemID, online: true, nowMs: request.nowMs)
      #expect(editing?.sheet?.id == moved)
      #expect(editing?.sheet?.items.first?.atMs == lead.atMs)
      #expect(editing?.sheet?.items.first?.photos == detail.items.first?.photos)
    }
    try await storage.access { store in
      try store.read { db, _ in
        let movedItems = try store.arrangementLiveItemKeys(db, meal: moved.recordKey)
        let originalItems = try store.arrangementLiveItemKeys(db, meal: original.mealID.recordKey)
        #expect(movedItems == captures.map(\.itemID.recordKey).sorted())
        #expect(originalItems.isEmpty)
      }
    }
    let band = try await storage.recordSnapshot(request)
    #expect(band.meal?.id == latest.mealID)
    #expect(band.sheet?.items.first?.photos == detail.items.first?.photos)
    #expect(try await storage.previousShopCatalog(search: .camera(nil)).projections.isEmpty)
    for capture in captures {
      let url = try await storage.recordPhotoURL(itemID: lead.itemID, photoID: capture.photoID)
      #expect(url != nil)
    }
    let later = captures[2]
    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO removed_items (account_id, item_id, op, removed_at) VALUES (?, ?, ?, ?)",
        arguments: [owner, later.itemID.recordKey, try rid().recordKey, request.nowMs])
    }
    #expect(try await storage.recordPhotoURL(itemID: lead.itemID, photoID: later.photoID) == nil)
    #expect(
      try await storage.editedItemSnapshot(later.itemID, online: true, nowMs: request.nowMs) == nil)
    let surviving = try await storage.mealSnapshot(id: moved)?.items.first?.photos
    #expect(surviving?.map(\.photoID) == tied.map(\.photoID))

    try await storage.write { db, owner in
      try db.execute(
        sql: "INSERT INTO arranged_items VALUES (?, ?, ?, ?, NULL)",
        arguments: [
          owner, standalone.itemID.recordKey, moved.recordKey, standalone.itemID.recordKey,
        ])
    }
    let movedBand = try await storage.recordSnapshot(request)
    #expect(movedBand.meal?.id == moved)
    #expect(movedBand.meal?.items.map(\.id) == [standalone.itemID, lead.itemID])
    #expect(movedBand.meal?.items.first?.photos.map(\.photoID) == [standalone.photoID])
  }

  @Test func writtenLeadKeepsItsIdentityAndUsesTheFirstLinkedPhoto() async throws {
    let storage = try openStorage()
    let written = try cap()
    let meal = try await take(storage, written).mealID
    let name = "Test dish"  // check-literals: allow test input
    try await storage.write { db, owner in
      let key = written.itemID.recordKey
      // Seed the projected rows without requiring the write command.
      try db.execute(
        sql: """
          UPDATE items SET method = 'written' WHERE account_id = :owner AND item_id = :item;
          DELETE FROM item_photos WHERE account_id = :owner AND item_id = :item;
          INSERT INTO item_edits (account_id, item_id, op, field, value, changed_at)
            SELECT account_id, item_id, save_id, 'name', :name, at FROM items
            WHERE account_id = :owner AND item_id = :item
          """, arguments: ["owner": owner, "item": key, "name": name])
    }
    let request = req(fixtureTime + 4, sheet: meal)

    let writtenBand = try await storage.recordSnapshot(request)
    #expect(writtenBand.band == .current)
    #expect(writtenBand.meal?.items.first?.isWrittenWithoutPhoto == true)
    #expect(writtenBand.sheet?.items.map(\.name) == [name])
    #expect(writtenBand.accountUnsentCount == 1)
    let writtenDays = try await storage.daysSnapshot(request)
    let listedWritten = writtenDays.days.flatMap(\.meals).flatMap(\.items).first
    #expect(listedWritten?.id == written.itemID)
    #expect(listedWritten?.method == .written)
    #expect(listedWritten?.photoID == nil)
    let confirmWritten = try await storage.removalConfirmation(for: .meal(meal))
    #expect(confirmWritten?.items.flatMap(\.memberIDs) == [written.itemID])
    #expect(confirmWritten?.photoCount == 0)

    let camera = try cap(fixtureTime + 1)
    _ = try await take(storage, camera, .init(mode: .join))
    let before = RecordArrangementMeal(try #require(try await storage.mealSnapshot(id: meal)))
    guard
      case .saved = try await storage.commitArrangement(
        from: before, action: .pair(selected: [written.itemID, camera.itemID], selectedName: nil),
        atMs: fixtureTime + 2)
    else {
      Issue.record("Expected a saved pair")
      return
    }

    let detail = try #require(try await storage.mealSnapshot(id: meal))
    let grouped = try #require(detail.items.first)
    #expect(detail.items.count == 1)
    #expect(grouped.id == written.itemID)
    #expect(grouped.atMs == written.atMs)
    #expect(grouped.members.map(\.id) == [written.itemID, camera.itemID])
    #expect(grouped.photos.map(\.photoID) == [camera.photoID])
    #expect(grouped.editItemID == camera.itemID)
    #expect(detail.appearances.first?.photo?.photoID == camera.photoID)
    #expect(detail.appearances.first?.sourceItemID == camera.itemID)
    let groupedDays = try await storage.daysSnapshot(request)
    let listedGroup = groupedDays.days.flatMap(\.meals).flatMap(\.items).first
    #expect(listedGroup?.id == written.itemID)
    #expect(listedGroup?.photoID == camera.photoID)
    #expect(listedGroup?.sourceItemID == camera.itemID)
    let groupedBand = try await storage.recordSnapshot(request)
    #expect(groupedBand.meal?.items.first?.photoID == camera.photoID)
    var sync = try await storage.observeSyncDisplayRows().makeAsyncIterator()
    let pending = try await sync.next()?.pending.first { $0.id == written.itemID }
    #expect(pending?.photoID == camera.photoID)
    #expect(pending?.sourceItemID == camera.itemID)
    let confirmGrouped = try await storage.removalConfirmation(for: .item(written.itemID))
    #expect(confirmGrouped?.items.first?.memberIDs == [written.itemID, camera.itemID])
    #expect(confirmGrouped?.items.first?.hasWrittenWithoutPhoto == true)
    #expect(confirmGrouped?.photos.map(\.id) == [camera.photoID])

    guard
      case .saved = try await storage.commitArrangement(
        from: RecordArrangementMeal(detail), action: .apart(itemID: written.itemID),
        atMs: fixtureTime + 3)
    else {
      Issue.record("Expected a saved apart operation")
      return
    }
    let separated = try #require(try await storage.mealSnapshot(id: meal))
    #expect(separated.items.map(\.id) == [written.itemID, camera.itemID])
    #expect(separated.items.first?.name == name)
    #expect(separated.items.first?.photos.isEmpty == true)
  }
}
