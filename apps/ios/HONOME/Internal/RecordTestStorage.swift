#if INTERNAL && targetEnvironment(simulator)
  import CryptoKit
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEDomain
  @_spi(RecordTests) import HONOMEStore
  import SwiftUI

  /// Opens only the simulator's named fixture database, retaining it across process restarts.
  enum RecordTestStorage {
    static var id: UUID? {
      let arguments = ProcessInfo.processInfo.arguments
      guard let flag = arguments.firstIndex(of: "-record-test"), flag + 1 < arguments.count
      else { return nil }
      return UUID(uuidString: arguments[flag + 1])
    }

    /// Delivers one received operation to the disposable account while the test leaves the app.
    static func receiveFixtureMerge(in storage: RecordStorage) async {
      guard id != nil, ProcessInfo.processInfo.arguments.contains("-record-test-receive-merge")
      else { return }
      do {
        let position = try await storage.syncPosition()
        guard position.cursor == 0, let epoch = position.epoch else { return }
        let now = Date.now
        let at = RecordClock.milliseconds()
        let days = try await storage.daysSnapshot(
          .init(nowMs: at, offsetMinutes: TimeZone.current.secondsFromGMT() / 60, online: false))
        guard let meals = days.days.first?.meals, meals.count == 2,
          let later = meals.first, let earlier = meals.last, let first = earlier.items.first
        else { return }
        let op = RecordClock.id(at: at).uuidString.lowercased()
        let target = earlier.id.uuidString.lowercased()
        let body = ArrangeRecordBody.merge(
          .init(
            owner: position.owner, op: op, changedAt: now, from: target,
            itemId: first.id.uuidString.lowercased(),
            other: later.id.uuidString.lowercased(), earlier: target))
        let bytes = try APICodec.encoder().encode(body)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try await storage.receiveSyncPage(
          .init(
            owner: position.owner, epoch: epoch, high: 1,
            entries: [
              .init(
                seq: 1, op: op, kind: "arrange", body: String(decoding: bytes, as: UTF8.self),
                digest: digest)
            ], more: false),
          through: 1, atMs: at)
      } catch {
        assertionFailure("Could not receive the arrangement fixture: \(error)")
      }
    }

    /// Prepares the real record tables without connecting the account fixture to a server.
    static func open(_ id: UUID) async -> RecordStorage? {
      let upgradePhoto =
        ProcessInfo.processInfo.arguments.contains("-record-test-dish-v2")
        ? DeveloperCamera.fixture().bytes : nil
      let storage: RecordStorage? = await Task.detached {
        let folder = URL.applicationSupportDirectory.appending(path: "RecordUITests")
          .appending(path: id.uuidString)
        let files = SQLiteAccountFiles(folder: folder)
        let ticket = SessionTicket(
          accountId: id.uuidString.lowercased(), sessionId: id.uuidString.lowercased(),
          generation: 1)
        let fixture = RememberedAccount(
          ticket: ticket, subject: "fixture", email: "fixture@example.invalid", signedInAt: .now)
        let database: any AccountDatabase
        do {
          if let upgradePhoto {
            let earlier = ProcessInfo.processInfo.arguments.contains("-record-test-earlier-meal")
            try await files.createV2RecordFixture(
              account: fixture,
              atMs: RecordClock.milliseconds() - (earlier ? 4 * 60 * 60 * 1000 : 1000),
              photo: upgradePhoto)
          }
          switch try files.openExisting() {
          case .ready(let existing): database = existing
          case .missing: database = try files.create(build: 1, at: .now, restoring: fixture)
          case .unreadable: return nil
          }
          return (database as? SQLiteAccountDatabase)?.recordStorage(
            ticket: ticket, build: RecordBuild(version: "1", number: 1))
        } catch {
          return nil
        }
      }.value
      let args = ProcessInfo.processInfo.arguments
      if let storage, args.contains("-record-test-view-identity") {
        let twoDrafts = args.contains("-record-test-two-drafts")
        let mixedDrafts = args.contains("-record-test-mixed-drafts")
        let multiple = twoDrafts || args.contains("-record-test-removal-meal")
        let neighboringMeals = args.contains("-record-test-arrangement-neighbor")
        let namedDishes = args.contains("-record-test-arrangement-names")
        let count: Int
        if args.contains("-record-test-long-meal") {
          count = 12
        } else if neighboringMeals {
          count = 3
        } else {
          count = multiple ? 2 : 1
        }
        do {
          let now = RecordClock.milliseconds()
          let earlier = args.contains("-record-test-earlier-meal")
          try await seedMeal(
            in: storage, count: count, endingAt: now - (earlier ? 86_400_000 : 0),
            namedDishes: namedDishes, neighboringMeals: neighboringMeals,
            yesterdayCount: args.contains("-record-test-write-yesterday") ? count - 1 : 0)
          if twoDrafts || mixedDrafts {
            let snapshot = try await storage.recordSnapshot(
              .init(nowMs: RecordClock.milliseconds(), offsetMinutes: nil, online: false))
            for (index, item) in (snapshot.meal?.items ?? []).reversed().enumerated()
            where try await storage.itemEditDraftRevision(item.id) == 0 {
              var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(item.id))
              draft.name = "draft \(index)"
              _ = try await storage.writeItemEditDraft(draft, expectedRevision: 0, updatedAt: 1)
              if index == 1, args.contains("-record-test-busy-newest-draft") {
                _ = try await storage.beginUnderPhotoFeeling(itemID: item.id, question: nil)
              }
            }
            if mixedDrafts, let meal = snapshot.meal {
              let read = try await storage.openMealMemo(meal.id)
              if read.revision == 0, let context = read.context {
                var draft = RecordMealMemoDraftPayload(start: context)
                let words = "newer memo fixture"
                draft.text = words
                _ = try await storage.writeMealMemoDraft(draft, expectedRevision: 0, updatedAt: 2)
              }
            }
          }
          if args.contains("-record-test-unreadable-draft") {
            let snapshot = try await storage.recordSnapshot(
              .init(nowMs: RecordClock.milliseconds(), offsetMinutes: nil, online: false))
            if let item = snapshot.meal?.items.first,
              try await storage.itemEditDraftRevision(item.id) == 0
            {
              try await storage.corruptEditDraftForTest(item.id)
            }
          }
        } catch { return nil }
      }
      if let storage, args.contains("-record-test-slip") {
        do {
          try await seedWrittenMeal(
            in: storage, missingLink: args.contains("-record-test-slip-missing-link"),
            grouped: args.contains("-record-test-slip-grouped"),
            earlier: args.contains("-record-test-slip-earlier"))
        } catch {
          assertionFailure("Could not seed the written meal fixture: \(error)")
          return nil
        }
      }
      if let storage, args.contains("-record-test-damaged-photo") {
        do {
          let now = RecordClock.milliseconds()
          let capture = CaptureContext(
            itemID: RecordClock.id(at: now), photoID: RecordClock.id(at: now), atMs: now,
            offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
            timeZone: TimeZone.current.identifier, position: nil, appVersion: "1", build: 1,
            installID: UUID())
          _ = try await storage.protect(DeveloperCamera.fixture().bytes, capture: capture)
          let original = try await storage.originalURL(for: capture)
          try FileManager.default.removeItem(at: original)
        } catch { return nil }
      }
      if let storage {
        do {
          let position = try await storage.syncPosition()
          if position.epoch == nil {
            try await storage.acceptSyncHead(
              .init(
                owner: id.uuidString.lowercased(), epoch: UUID().uuidString.lowercased(),
                high: position.cursor, needPhotoIds: [], more: false))
          }
          try await storage.finishSyncRead(
            through: position.cursor, atMs: RecordClock.milliseconds())
          try await installFullStorageFixture(in: storage, arguments: args)
          if args.contains("-record-test-unreadable-write-draft") {
            try await storage.write { db, owner in
              try db.execute(
                sql: """
                  INSERT OR IGNORE INTO write_drafts (account_id, revision, updated_at, payload)
                  VALUES (?, 1, ?, ?)
                  """, arguments: [owner, RecordClock.milliseconds(), Data("{}".utf8)])
            }
          }
        } catch { return nil }
      }
      return storage
    }

    private static func installFullStorageFixture(in storage: RecordStorage, arguments: [String])
      async throws
    {
      let arrangement = arguments.contains("-record-test-arrangement-full")
      let writing = arguments.contains("-record-test-write-full")
      guard arrangement || writing else { return }
      try await storage.write { db, _ in
        db.add(
          function: DatabaseFunction("fixture_storage_full", argumentCount: 0) {
            _ -> Int in
            throw DatabaseError(resultCode: .SQLITE_FULL)
          })
        if arrangement {
          try db.execute(
            sql: """
              CREATE TEMP TRIGGER fail_arrangement_space BEFORE INSERT ON outbox
              WHEN NEW.kind = 'arrange'
              BEGIN SELECT fixture_storage_full(); END
              """)
        }
        if writing {
          try db.execute(
            sql: """
              CREATE TEMP TRIGGER fail_write_save_space BEFORE INSERT ON outbox
              WHEN NEW.kind = 'write'
              BEGIN SELECT fixture_storage_full(); END;
              CREATE TEMP TRIGGER fail_write_discard_space BEFORE INSERT ON write_drafts
              WHEN NEW.payload IS NULL
              BEGIN SELECT fixture_storage_full(); END;
              """)
        }
      }
    }

    /// Seeds the projected rows for written dishes without opening the separate entry flow.
    @MainActor
    private static func seedWrittenMeal(
      in storage: RecordStorage, missingLink: Bool, grouped: Bool, earlier: Bool
    ) async throws {
      let launched = RecordClock.milliseconds()
      let now = launched - (earlier ? 5 * 60 * 60 * 1000 : 0)
      try await seedMeal(
        in: storage, count: 2, endingAt: now, namedDishes: false, neighboringMeals: false)
      let snapshot = try await storage.recordSnapshot(
        .init(nowMs: now, offsetMinutes: nil, online: false))
      guard let meal = snapshot.meal else { throw RecordStoreError.staleRevision }
      let items = meal.items
      if grouped, items.count == 1, items[0].isGrouped { return }
      if earlier, items.count == 1 { return }
      guard items.count == 2 else {
        throw RecordStoreError.staleRevision
      }
      for (index, item) in items.reversed().enumerated() where item.photoID != nil {
        let remainsCamera = missingLink && index == 1
        let method = remainsCamera ? "camera" : "written"
        let name = index == 0 ? "Soup" : remainsCamera ? "Tea photo" : "Tea"
        try await storage.write { db, owner in
          let key = item.id.uuidString.lowercased()
          try db.execute(
            sql: """
              UPDATE items SET method = :method WHERE account_id = :owner AND item_id = :item;
              DELETE FROM item_photos WHERE account_id = :owner AND item_id = :item;
              INSERT INTO item_edits (account_id, item_id, op, field, value, changed_at)
                SELECT account_id, item_id, save_id, 'name', :name, at FROM items
                WHERE account_id = :owner AND item_id = :item
              """, arguments: ["owner": owner, "item": key, "name": name, "method": method])
        }
      }
      if grouped, let updated = try await storage.mealSnapshot(id: meal.id) {
        guard
          case .saved = try await storage.commitArrangement(
            from: RecordArrangementMeal(updated),
            action: .pair(selected: Set(items.map(\.id)), selectedName: items.last?.id), atMs: now)
        else { throw RecordStoreError.staleRevision }
      }
      // A newer meal, so that the written one is no longer the latest.
      if earlier { try await seedDishes(in: storage, count: 1, endingAt: launched) }
    }

    /// Provides real records for the lifecycle and scroll regressions.
    @MainActor
    private static func seedMeal(
      in storage: RecordStorage, count: Int, endingAt now: Int64,
      namedDishes: Bool, neighboringMeals: Bool, yesterdayCount: Int = 0
    ) async throws {
      guard
        try await storage.recordSnapshot(.init(nowMs: now, offsetMinutes: nil, online: false)).meal
          == nil
      else { return }
      try await seedDishes(
        in: storage, count: count, endingAt: now, namedDishes: namedDishes,
        neighboringMeals: neighboringMeals, yesterdayCount: yesterdayCount)
    }

    /// Saves camera dishes a minute apart, whatever is already recorded.
    @MainActor
    private static func seedDishes(
      in storage: RecordStorage, count: Int, endingAt now: Int64,
      namedDishes: Bool = false, neighboringMeals: Bool = false, yesterdayCount: Int = 0
    ) async throws {
      let bytes = DeveloperCamera.fixture().bytes
      let install = UUID()
      let offset = TimeZone.current.secondsFromGMT() / 60
      for index in 0..<count {
        let at = now - Int64(count - index) * 60_000 - (index < yesterdayCount ? 86_400_000 : 0)
        let capture = CaptureContext(
          itemID: RecordClock.id(at: at), photoID: RecordClock.id(at: at), atMs: at,
          offsetMinutes: offset,
          timeZone: TimeZone.current.identifier,
          position: nil, appVersion: "1", build: 1, installID: install)
        if neighboringMeals, index < 2 {
          let shopName =
            index == 0
            ? "Earlier fixture shop"  // check-literals: allow test input
            : "Later fixture shop"  // check-literals: allow test input
          let place = RecordPlace.newShop(id: RecordClock.id(at: at), name: shopName)
          _ = try await storage.protect(
            bytes, capture: capture,
            intent: .init(mode: .new, selectedPlace: place))
        } else {
          _ = try await storage.protect(bytes, capture: capture)
        }
        guard
          let shown = try await storage.recordSnapshot(
            .init(
              nowMs: at, offsetMinutes: offset, online: false,
              preview: .init(capture: capture, newMealID: RecordClock.id(at: at)))
          ).preview
        else { throw RecordStoreError.staleRevision }
        _ = try await storage.save(capture: capture, shown: shown, atMs: at)
        if namedDishes {
          var edit = RecordEditDraftPayload(
            start: try await storage.itemEditContext(capture.itemID))
          edit.name = "Dish fixture \(index + 1)"  // check-literals: allow test input
          let revision = try await storage.itemEditDraftRevision(capture.itemID)
          _ = try await storage.completeItemEdit(
            edit, expectedRevision: revision, unnamedLabel: "", atMs: at + 1, offsetMinutes: offset)
        }
      }
    }
  }

  /// Holds launch recovery long enough for the UI test to interrupt its actual scene.
  @MainActor @Observable
  final class RecordRecoveryTestHook {
    private var waiting = false

    /// Suspends the shared load after it claims the stored draft.
    func waitDuringRecovery() async throws {
      guard ProcessInfo.processInfo.arguments.contains("-record-test-delay-recovery") else {
        return
      }
      waiting = true
      defer { waiting = false }
      try await Task.sleep(for: .seconds(7))
    }

    /// Shows when the regression test can open Notification Center.
    @ViewBuilder var indicator: some View {
      if waiting {
        UITestSignal("tests.recordRecoveryWaiting")
          .allowsHitTesting(false)
      }
    }
  }

  /// Reports SwiftUI state identity and appearances only for the lifecycle regression.
  struct RecordViewIdentityProbe: View {
    let name: String
    @State private var identity = UUID()
    @State private var appearances = 0

    var body: some View {
      if ProcessInfo.processInfo.arguments.contains("-record-test-view-identity") {
        let value = "\(identity.uuidString)/\(appearances)"
        UITestSignal(name, value)
          .allowsHitTesting(false)
          .onAppear { appearances += 1 }
      }
    }
  }
#endif
