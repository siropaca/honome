#if INTERNAL && targetEnvironment(simulator)
  import Foundation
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
        let count = args.contains("-record-test-long-meal") ? 12 : (multiple ? 2 : 1)
        do {
          let now = RecordClock.milliseconds()
          let earlier = args.contains("-record-test-earlier-meal")
          try await seedMeal(in: storage, count: count, endingAt: now - (earlier ? 86_400_000 : 0))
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
        } catch { return nil }
      }
      return storage
    }

    /// Provides real records for the lifecycle and scroll regressions.
    @MainActor
    private static func seedMeal(in storage: RecordStorage, count: Int, endingAt now: Int64)
      async throws
    {
      guard
        try await storage.recordSnapshot(.init(nowMs: now, offsetMinutes: nil, online: false)).meal
          == nil
      else { return }
      let bytes = DeveloperCamera.fixture().bytes
      let install = UUID()
      let offset = TimeZone.current.secondsFromGMT() / 60
      for index in 0..<count {
        let at = now - Int64(count - index) * 60_000
        let capture = CaptureContext(
          itemID: RecordClock.id(at: at), photoID: RecordClock.id(at: at), atMs: at,
          offsetMinutes: offset,
          timeZone: TimeZone.current.identifier,
          position: nil, appVersion: "1", build: 1, installID: install)
        _ = try await storage.protect(bytes, capture: capture)
        guard
          let shown = try await storage.recordSnapshot(
            .init(
              nowMs: at, offsetMinutes: offset, online: false,
              preview: .init(capture: capture, newMealID: RecordClock.id(at: at)))
          ).preview
        else { throw RecordStoreError.staleRevision }
        _ = try await storage.save(capture: capture, shown: shown, atMs: at)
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
