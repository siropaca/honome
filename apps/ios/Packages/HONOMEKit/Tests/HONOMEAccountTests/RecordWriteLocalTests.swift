#if os(macOS) && DEBUG
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMELocation
  import Testing

  @testable import HONOMEAccount
  @testable import HONOMEStore

  @Suite(
    "Written record sync over local HTTP",
    .serialized, .enabled(if: ProcessInfo.processInfo.environment["HONOME_RECORD_LOCAL"] == "1"))
  struct RecordWriteLocalTests {
    private typealias FixtureDevice = RecordSyncLocalTests.FixtureDevice
    private static let lane = "written"
    private let fixture = RecordSyncLocalTests()
    private static let writtenFixtureMemo = "Fixture meal memo"

    @Test func writtenRecordsRoundTripWithEditsLateLocationAndRemoval() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: Self.lane), build: 1130
        ))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "written-fixture-" + UUID().uuidString
      let clock = SeedClock(.now)
      let left = try await fixture.device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock)
      let right = try await fixture.device(
        root: root.appending(path: "right"), subject: subject, api: client, syncClock: clock)
      let at = recordMilliseconds(clock.now())
      try await left.sync.synchronize()
      let written = try await saveWritten(
        left.storage, name: "First dish", at: at, place: .newShop(name: "Fixture shop"))
      #expect(try await left.storage.syncStatus().unsyncedItemCount == 1)
      let request = try await beginWritten(left, at: at, paired: true)
      let chosen = try APICodec.decoder().decode(
        PlaceRecordBody.self, from: Data(request.operations[1].body.utf8))

      let start = try await left.storage.itemEditContext(written.itemID)
      var edit = RecordEditDraftPayload(start: start)
      edit.name = "Edited dish"
      _ = try await left.storage.completeItemEdit(
        edit, expectedRevision: 0, unnamedLabel: "fixture", atMs: at + 1, offsetMinutes: 0)
      try #require(
        try await left.storage.finishLocation(itemID: written.itemID, status: .denied, atMs: at + 2)
          == .applied)
      try await writeMealMemo(left.storage, meal: written.mealID, at: at + 3)
      let blocked = try await left.storage.syncOutbound(
        atMs: at + 3, excluding: Set(request.operations.map(\.op)), readySaves: [])
      #expect(blocked.isEmpty)

      let first = try await commitWritten(request, client: client, from: left)
      let repeated = try await commitWritten(request, client: client, from: left)
      #expect(first.results.map(\.result) == [.committed, .committed])
      #expect(repeated == first)
      try await left.storage.acceptSyncCommit(first, request: request, atMs: at + 4)
      clock.advance(1)
      try await left.sync.synchronize()
      try await right.sync.synchronize()
      let remote = try #require(try await right.storage.mealSnapshot(id: written.mealID))
      #expect(remote.items.map(\.id) == [written.itemID])
      #expect(remote.items.map(\.name) == ["Edited dish"])
      #expect(remote.items.map(\.isWrittenWithoutPhoto) == [true])
      #expect(remote.memo == Self.writtenFixtureMemo)
      if case .decided(let decision, let shop) = remote.place {
        let encoder = APICodec.encoder()
        #expect(try encoder.encode(decision) == encoder.encode(chosen.decision))
        #expect(try encoder.encode(shop) == encoder.encode(chosen.shop))
      } else {
        Issue.record("Missing written meal place")
      }
      try await expectLocation(right.storage, item: written.itemID, state: "denied")
      for storage in [left.storage, right.storage] {
        let status = try await storage.syncStatus()
        #expect(status.totalCount == 1 && status.isUpToDate && status.heldCount == 0)
        try await storage.read { (db, owner) throws -> Void in
          #expect(
            try Int.fetchOne(
              db, sql: "SELECT count(*) FROM local_photos WHERE account_id = ?", arguments: [owner])
              == 0)
        }
      }

      // The retained request is already in flight when a local removal gets ahead of it.
      let orphan = try await saveWritten(
        left.storage, name: "Removed dish", at: at + 100, place: .home)
      let late = try await beginWritten(left, at: at + 100, paired: true)
      let removed = try await left.storage.removeItem(
        orphan.itemID, request: .init(nowMs: at + 101, offsetMinutes: 0, online: false))
      try #require(removed.committedRemoval)
      try await left.sync.synchronize()
      let reply = try await commitWritten(late, client: client, from: left)
      #expect(reply.results.map(\.result) == [.removed, .emptyMeal])
      try await left.storage.acceptSyncCommit(reply, request: late, atMs: at + 102)
      try await right.sync.synchronize()
      #expect(try await right.storage.mealSnapshot(id: orphan.mealID) == nil)
      #expect(try await left.storage.syncStatus().isUpToDate)
    }

    @Test func writtenRecordArrivesAfterItsMealWasSplitAndMerged() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: Self.lane), build: 1130
        ))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "written-arrange-" + UUID().uuidString
      let clock = SeedClock(.now)
      let left = try await fixture.device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock)
      let right = try await fixture.device(
        root: root.appending(path: "right"), subject: subject, api: client, syncClock: clock)
      let at = recordMilliseconds(clock.now())
      let source = try await saveWritten(left.storage, name: "Source dish", at: at)
      let destination = try await saveWritten(left.storage, name: "Destination dish", at: at + 1)
      clock.advance(1)
      try await left.sync.synchronize()
      try await right.sync.synchronize()
      let shown = writtenMeal(source.mealID, at: at, current: true)
      let late = try await saveWritten(
        left.storage, name: "Late dish", at: at + 2, entry: .plus(currentMeal: shown), place: .home)
      try #require(late.mealID == source.mealID)
      let request = try await beginWritten(left, at: at + 3, paired: true)
      try await left.storage.deferSyncCommit(
        request, until: at + 5_000, code: "network", rejected: false, retryWindowMs: nil)

      let split = try await fixture.arrange(
        left.storage, meal: source.mealID, action: .split(selected: [late.itemID]), at: at + 4)
      let splitMeal = try #require(try await left.storage.mealSnapshot(id: split.mealID))
      _ = try await fixture.arrange(
        left.storage, meal: destination.mealID,
        action: .merge(with: .init(splitMeal), selectedPlace: nil),
        at: at + 5)
      try #require(
        try await right.storage.removeItem(
          source.itemID, request: .init(nowMs: at + 6, offsetMinutes: 0, online: false)
        ).committedRemoval)
      try await right.sync.synchronize()
      try await left.sync.synchronize()
      try await right.sync.synchronize()
      #expect(try await right.storage.mealSnapshot(id: source.mealID) == nil)
      #expect(
        try await right.storage.mealSnapshot(id: destination.mealID)?.items.map(\.id)
          == [destination.itemID])

      clock.advance(6)
      try await left.sync.synchronize()
      try await right.sync.synchronize()
      let after = try #require(try await right.storage.mealSnapshot(id: destination.mealID))
      #expect(Set(after.items.map(\.id)) == Set([late.itemID, destination.itemID]))
      #expect(after.items.map(\.isWrittenWithoutPhoto) == [true, true])
      #expect(try await right.storage.mealSnapshot(id: source.mealID) == nil)
      #expect(try await left.storage.syncStatus().isUpToDate)

      let addition = try await saveWritten(
        right.storage, name: "Added dish", at: at + 7,
        entry: .add(to: writtenMeal(destination.mealID, at: at + 2, current: false)))
      try await right.sync.synchronize()
      try await left.sync.synchronize()
      let combined = try #require(try await left.storage.mealSnapshot(id: destination.mealID))
      #expect(combined.items.last?.id == addition.itemID)
      #expect(combined.items.last?.atMs == after.items.last?.atMs)
      #expect(
        Set(combined.items.map(\.name)) == Set(["Late dish", "Destination dish", "Added dish"]))
    }

    @Test func writtenContentMismatchKeepsTheLocalNameAndDoesNotBlockOtherWrites() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: Self.lane), build: 1130
        ))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "written-conflict-" + UUID().uuidString
      let clock = SeedClock(.now)
      let left = try await fixture.device(
        root: root, subject: subject, api: client, syncClock: clock)
      let at = recordMilliseconds(clock.now())
      try await left.sync.synchronize()
      let written = try await saveWritten(left.storage, name: "Original dish", at: at)
      let request = try await beginWritten(left, at: at, paired: false)
      let local = try #require(request.operations.first)
      let alternate = Data(
        local.body.replacingOccurrences(of: "Original dish", with: "Server dish").utf8)
      let competing = RecordsCommitRequest(
        owner: request.owner, epoch: request.epoch,
        operations: [
          .init(
            op: local.op, kind: .write, body: String(decoding: alternate, as: UTF8.self),
            digest: OriginalPhoto.digest(alternate))
        ])
      let accepted = try await commitWritten(competing, client: client, from: left)
      #expect(accepted.results.map(\.result) == [.committed])
      let unaffected = try await saveWritten(left.storage, name: "Second dish", at: at + 1)
      clock.advance(1)
      try await left.sync.synchronize()
      try await left.storage.read { (db, owner) throws -> Void in
        let deferred = try #require(
          try Row.fetchOne(
            db, sql: "SELECT body, last_code FROM outbox WHERE account_id = ? AND op = ?",
            arguments: [owner, local.op]))
        #expect(deferred["body"] as Data == Data(local.body.utf8))
        #expect(deferred["last_code"] as String == "content_mismatch")
      }
      #expect(
        try await left.storage.mealSnapshot(id: written.mealID)?.items.map(\.name) == [
          "Original dish"
        ])
      #expect(
        try await left.storage.mealSnapshot(id: unaffected.mealID)?.items.map(\.name) == [
          "Second dish"
        ])
      #expect(try await left.storage.syncStatus().unsyncedItemCount == 1)
    }

    @Test func copiedWrittenDraftsBothCommitWithIndependentShops() async throws {
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: Self.lane), build: 1130
        ))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "written-draft-" + UUID().uuidString
      let clock = SeedClock(.now)
      let left = try await fixture.device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock)
      let right = try await fixture.device(
        root: root.appending(path: "right"), subject: subject, api: client, syncClock: clock)
      let at = recordMilliseconds(clock.now())
      let item = try await left.storage.beginWriteDraftLocation(openedAt: at, expectedRevision: 0)
      let draft = RecordWriteDraftPayload(
        openedAt: at, offsetMinutes: 0, entry: .plus(currentMeal: nil),
        items: [.init(name: "Copied dish")], selectedPlace: .newShop(name: "Copied shop"),
        mealChoice: .new, measurementItemID: item)
      let revision = try await left.storage.updateWriteDraft(
        draft, expectedRevision: 0, updatedAt: at)
      try await right.storage.access { store in
        try store.write { db, _ in
          try store.setWriteDraft(db, payload: draft, revision: revision, updatedAt: at)
        }
      }
      _ = try await right.storage.recoverDraftsForPresentation()
      let rightRevision = try await right.storage.openWriteDraft().revision
      let first = try await left.storage.completeWriteDraft(
        expectedRevision: revision, atMs: at + 1)
      let second = try await right.storage.completeWriteDraft(
        expectedRevision: rightRevision, atMs: at + 1)
      #expect(first.itemID != second.itemID && first.mealID != second.mealID)
      clock.advance(1)
      try await left.sync.synchronize()
      try await right.sync.synchronize()
      try await left.sync.synchronize()
      for storage in [left.storage, right.storage] {
        let status = try await storage.syncStatus()
        #expect(status.totalCount == 2 && status.isUpToDate)
        let a = try #require(try await storage.mealSnapshot(id: first.mealID))
        let b = try #require(try await storage.mealSnapshot(id: second.mealID))
        #expect(a.items.map(\.name) == ["Copied dish"] && b.items.map(\.name) == ["Copied dish"])
        guard case .decided(_, let firstShop?) = a.place,
          case .decided(_, let secondShop?) = b.place
        else {
          Issue.record("Missing shops from both draft saves")
          continue
        }
        #expect(firstShop.shopId != secondShop.shopId)
      }
    }

    enum WrittenReplay: CaseIterable, Sendable { case unsent, committed, emptyMeal, removed }

    @Test func legacyWrittenRecordsRecoverAcrossServerGenerations() async throws {
      for scenario in WrittenReplay.allCases {
        try await exerciseLegacyWrittenRecovery(scenario)
      }
    }

    private func exerciseLegacyWrittenRecovery(_ scenario: WrittenReplay) async throws {
      let lane = Self.lane
      let client = try #require(
        HTTPClient(
          testLoopback: RecordSyncLocalTests.fixtureEndpoint.appending(path: lane), build: 1130))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "sync-fixture-" + UUID().uuidString.lowercased()
      let clock = SeedClock(.now)
      let writer = try await fixture.device(
        root: root.appending(path: "writer"), subject: subject, api: client, syncClock: clock)
      let legacy = try await fixture.device(
        root: root.appending(path: "legacy"), subject: subject, api: client, syncClock: clock)
      let at = recordMilliseconds(clock.now())
      let owner = writer.ticket.accountId
      var snapshot: RecordWriteMealSnapshot?
      if scenario == .committed {
        let meal = try fixture.id(at)
        _ = try await fixture.captureForArrangement(
          writer.storage, meal: meal, at: at, tone: 1, install: UUID(), intent: .init(mode: .new))
        try await writer.sync.settleFixtureUploads()
        snapshot = writtenMeal(meal, at: at, current: true)
      }
      let checkpoint = try await writer.storage.syncPosition().cursor
      try await pullWrittenFixture(client, with: legacy, at: at)
      try await holdLegacyWrittenRows(legacy.storage)
      let legacyEpoch = try await legacy.storage.syncPosition().epoch

      let dish = try await saveWritten(
        writer.storage, name: "Legacy held dish", at: at + 1,
        entry: .plus(currentMeal: snapshot), place: .newShop(name: "Legacy fixture shop"))
      let positionDish: RecordWriteCompletion?
      if scenario == .removed {
        positionDish = nil
      } else {
        positionDish = try await saveWritten(writer.storage, name: "Located dish", at: at + 2)
      }
      clock.advance(1)
      try await writer.sync.synchronize()
      if let positionDish {
        try await finishWrittenPosition(writer.storage, item: positionDish.itemID, at: at + 3)
        try await writer.sync.synchronize()
      }
      try await pullWrittenFixture(client, with: legacy, at: at + 4)
      try #require(try await legacy.storage.syncPosition().cursor > checkpoint)
      #expect(
        try await legacy.storage.mealSnapshot(id: dish.mealID)?.items.contains {
          $0.id == dish.itemID
        } != true)
      try await legacy.storage.read { (db, owner) throws -> Void in
        #expect(
          try Int.fetchOne(
            db, sql: "SELECT count(*) FROM inbox WHERE account_id = ? AND reason = 'unknown_kind'",
            arguments: [owner]) == (positionDish == nil ? 1 : 2))
        if positionDish != nil {
          #expect(
            try Int.fetchOne(
              db,
              sql:
                "SELECT count(*) FROM inbox WHERE account_id = ? AND kind = 'locate' AND reason = 'dependency'",
              arguments: [owner]) == 1)
        }
      }

      if scenario == .removed {
        try #require(
          try await writer.storage.removeItem(
            dish.itemID, request: .init(nowMs: at + 5, offsetMinutes: 0, online: false)
          ).committedRemoval)
        try await writer.sync.synchronize()
        try await pullWrittenFixture(client, with: legacy, at: at + 5)
      }

      _ = try await fixture.control(
        "rewind", owner: owner, subject: subject, lane: lane, through: checkpoint)
      let afterReset = try await replacementHead(client, for: legacy)
      try #require(afterReset.epoch != legacyEpoch && afterReset.high == checkpoint)
      try await legacy.storage.resetSync(epoch: afterReset.epoch)
      try await legacy.storage.read { (db, owner) throws -> Void in
        #expect(
          try Int.fetchOne(
            db,
            sql: "SELECT count(*) FROM retained_changes WHERE account_id = ? AND kind = 'write'",
            arguments: [owner]) == (positionDish == nil ? 1 : 2))
      }

      if scenario == .removed {
        let removal = try #require(
          try await legacy.storage.syncOutbound(atMs: at + 8, excluding: []).first)
        let request = try await legacy.storage.beginSyncCommit(
          removal, epoch: afterReset.epoch, atMs: at + 8)
        let received = try await commitWritten(request, client: client, from: legacy)
        try await legacy.storage.acceptSyncCommit(received, request: request, atMs: at + 8)
      }
      try await pullWrittenFixture(client, with: legacy, at: at + 9)
      if scenario == .committed || scenario == .emptyMeal {
        let oldPlace = try #require(
          try await legacy.storage.syncOutbound(atMs: at + 10, excluding: []).first)
        try #require(oldPlace.operations.map(\.kind) == [.place])
        let request = try await legacy.storage.beginSyncCommit(
          oldPlace, epoch: afterReset.epoch, atMs: at + 10)
        let received = try await commitWritten(request, client: client, from: legacy)
        #expect(
          received.results.map(\.result) == [scenario == .committed ? .committed : .emptyMeal])
        try await legacy.storage.acceptSyncCommit(received, request: request, atMs: at + 10)
        try await pullWrittenFixture(client, with: legacy, at: at + 10)
        try await legacy.storage.finishSyncEmptyMeals()
      }

      try await legacy.storage.write { db, _ in
        try db.execute(sql: "DROP TRIGGER legacy_hold_write")
        try db.execute(sql: "DROP TRIGGER legacy_keep_write_text")
        try db.execute(sql: "DROP TRIGGER legacy_keep_retained_write")
      }
      clock.advance(120)
      try await legacy.sync.synchronize()
      let reader = try await fixture.device(
        root: root.appending(path: "reader"), subject: subject, api: client, syncClock: clock)
      try await reader.sync.synchronize()
      #expect(try await legacy.storage.syncStatus().isUpToDate)
      for storage in [legacy.storage, reader.storage] {
        if scenario == .removed {
          #expect(try await storage.mealSnapshot(id: dish.mealID) == nil)
        } else {
          let meal = try #require(try await storage.mealSnapshot(id: dish.mealID))
          #expect(meal.items.filter { $0.id == dish.itemID }.map(\.name) == ["Legacy held dish"])
          if case .decided(_, let shop) = meal.place {
            #expect(shop?.name == "Legacy fixture shop")
          } else {
            Issue.record("Missing restored written meal place")
          }
        }
        if let positionDish {
          try await expectLocation(storage, item: positionDish.itemID, state: "fixed")
          let located = try #require(try await storage.mealSnapshot(id: positionDish.mealID))
          if case .decided(let place, _) = located.place {
            #expect(place.kind == .region && place.surface == .location)
          } else {
            Issue.record("Missing restored location place")
          }
        }
        try await storage.read { (db, owner) throws -> Void in
          #expect(
            try Int.fetchOne(
              db,
              sql:
                "SELECT count(*) FROM retained_changes WHERE account_id = ? AND kind IN ('write', 'locate')",
              arguments: [owner]) == 0)
          if scenario == .removed {
            #expect(
              try Int.fetchOne(
                db,
                sql:
                  "SELECT count(*) FROM inbox WHERE account_id = ? AND kind = 'write' AND raw IS NOT NULL",
                arguments: [owner]) == 0)
          }
        }
      }
      _ = try await fixture.control("finished", owner: owner, subject: subject, lane: lane)
    }

    private func saveWritten(
      _ storage: RecordStorage, name: String, at: Int64,
      entry: RecordWriteDraftPayload.Entry = .plus(currentMeal: nil),
      place: RecordWriteDraftPayload.Place? = nil
    ) async throws -> RecordWriteCompletion {
      let prior = try await storage.openWriteDraft().revision
      let item: UUID?
      switch entry {
      case .plus:
        item = try await storage.beginWriteDraftLocation(openedAt: at, expectedRevision: prior)
      case .add:
        item = nil
      }
      let payload = RecordWriteDraftPayload(
        openedAt: at, offsetMinutes: 0, entry: entry, items: [.init(name: name)],
        selectedPlace: place, mealChoice: .current, measurementItemID: item)
      let revision = try await storage.updateWriteDraft(
        payload, expectedRevision: prior, updatedAt: at)
      return try await storage.completeWriteDraft(expectedRevision: revision, atMs: at)
    }

    private func writtenMeal(_ meal: UUID, at: Int64, current: Bool) -> RecordWriteMealSnapshot {
      .init(
        mealID: meal, startedAt: at, startedOffsetMinutes: 0, lastAt: at, lastOffsetMinutes: 0,
        wasCurrent: current, decision: nil, shop: nil)
    }

    private func beginWritten(
      _ device: FixtureDevice, at: Int64, paired: Bool
    ) async throws -> RecordsCommitRequest {
      let batch = try #require(
        try await device.storage.syncOutbound(atMs: at, excluding: [], readySaves: []).first)
      #expect(batch.prepare == nil)
      try #require(batch.operations.map(\.kind) == (paired ? [.write, .place] : [.write]))
      let epoch = try #require(try await device.storage.syncPosition().epoch)
      let request = try await device.storage.beginSyncCommit(batch, epoch: epoch, atMs: at)
      #expect(request.recordFirst == nil)
      return request
    }

    private func commitWritten(
      _ request: RecordsCommitRequest, client: HTTPClient, from device: FixtureDevice
    ) async throws -> RecordsCommitResponse {
      try await device.manager.authorized(ticket: device.ticket) { token in
        try await client.commitRecords(request, accessToken: token)
      }
    }

    private func writeMealMemo(_ storage: RecordStorage, meal: UUID, at: Int64) async throws {
      let opened = try await storage.openMealMemo(meal)
      var draft = RecordMealMemoDraftPayload(start: try #require(opened.context))
      draft.text = Self.writtenFixtureMemo
      try #require(
        try await storage.completeMealMemo(
          draft, expectedRevision: opened.revision, atMs: at, offsetMinutes: 0) == .saved)
    }

    private func expectLocation(_ storage: RecordStorage, item: UUID, state: String) async throws {
      try await storage.read { (db, owner) throws -> Void in
        #expect(
          try String.fetchOne(
            db,
            sql: """
              SELECT state FROM item_locations WHERE account_id = ? AND item_id = ? AND op <> save_id
              """, arguments: [owner, item.recordKey]) == state)
      }
    }

    private func finishWrittenPosition(_ storage: RecordStorage, item: UUID, at: Int64) async throws
    {
      let fixture = "Fixture"
      let region = Region(
        datasetYear: 2025, areaCode: "00000", level: .municipality, originalName: fixture,
        label: fixture, dictionaryVersion: "fixture")
      let time = recordDate(at)
      let capturedAt = recordDate(at - 1)
      let location = try #require(
        CaptureLocation(latitude: 0, longitude: 0, accuracy: 5, measuredAt: time))
      var window = FixWindow(capturedAt: capturedAt, recent: [])
      window.resume(at: time)
      window.offer(location, receivedAt: time)
      window.beginResolving(at: time)
      try #require(try await storage.checkpointLocation(itemID: item, window: window) == .applied)
      try #require(
        try await storage.finishLocation(itemID: item, status: .located(location, region), atMs: at)
          == .applied)
    }

    /// Holds only the operations that build 1129 could not decode or associate with an item.
    private func holdLegacyWrittenRows(_ storage: RecordStorage) async throws {
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE sync_state SET decoder_version = 4 WHERE account_id = ?",
          arguments: [owner])
        try db.execute(
          sql: """
            CREATE TEMP TRIGGER legacy_hold_write AFTER INSERT ON inbox WHEN NEW.kind = 'write'
            BEGIN
              UPDATE inbox SET reason = 'unknown_kind'
              WHERE account_id = NEW.account_id AND seq = NEW.seq;
            END
            """)
        try db.execute(
          sql: """
            CREATE TEMP TRIGGER legacy_keep_retained_write BEFORE DELETE ON retained_changes
            WHEN OLD.kind = 'write'
            BEGIN
              SELECT RAISE(IGNORE);
            END
            """)
        try db.execute(
          sql: """
            CREATE TEMP TRIGGER legacy_keep_write_text BEFORE UPDATE OF raw ON inbox
            WHEN OLD.kind = 'write' AND OLD.raw IS NOT NULL AND NEW.raw IS NULL
            BEGIN
              SELECT RAISE(IGNORE);
            END
            """)
      }
    }

    private func replacementHead(_ client: HTTPClient, for device: FixtureDevice) async throws
      -> RecordsHeadResponse
    {
      try await device.manager.authorized(ticket: device.ticket) { token in
        try await client.recordsHead(
          .init(owner: device.ticket.accountId, epoch: nil, cursor: 0, anchor: nil),
          accessToken: token)
      }
    }

    private func pullWrittenFixture(
      _ client: HTTPClient, with device: FixtureDevice, at: Int64
    ) async throws {
      let head = try await replacementHead(client, for: device)
      try await device.storage.acceptSyncHead(head)
      while true {
        let position = try await device.storage.syncPosition()
        if position.cursor == head.high { break }
        let page = try await device.manager.authorized(ticket: device.ticket) { token in
          try await client.recordsChanges(
            .init(
              owner: head.owner, epoch: head.epoch, after: position.cursor,
              anchor: position.anchor, through: head.high),
            accessToken: token)
        }
        try await device.storage.receiveSyncPage(page, through: head.high, atMs: at)
      }
      try await device.storage.finishSyncRead(through: head.high, atMs: at)
    }
  }
#endif
