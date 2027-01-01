#if os(macOS) && DEBUG
  import Foundation
  import HONOMEAPI
  import HONOMEStore
  import Testing

  @testable import HONOMEAccount

  extension RecordSyncLocalTests {
    @Test func arrangementsConvergeOverLocalHTTP() async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 478))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "arrangement-fixture-" + UUID().uuidString.lowercased()
      let clock = SeedClock(.now)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client, syncClock: clock)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      let install = UUID()
      let source = try id(now)
      let first = try await captureForArrangement(
        left.storage, meal: source, at: now, tone: 1, install: install,
        intent: .init(mode: .new, selectedPlace: .home))
      let second = try await captureForArrangement(
        left.storage, meal: source, at: now + 1, tone: 2, install: install,
        intent: .init(mode: .join))
      clock.advance(1)
      try await syncArrangements(left, right)
      let third = try await captureForArrangement(
        left.storage, meal: source, at: now + 2, tone: 3, install: install,
        intent: .init(mode: .join))

      let split = try await arrange(
        left.storage, meal: source, action: .split(selected: [third.itemID]), at: now + 3)
      let memo = "split memo"  // check-literals: allow test input
      let opened = try await left.storage.openMealMemo(split.mealID)
      var draft = RecordMealMemoDraftPayload(start: try #require(opened.context))
      draft.text = memo
      #expect(
        try await left.storage.completeMealMemo(
          draft, expectedRevision: opened.revision, atMs: now + 4, offsetMinutes: 0) == .saved)
      let sendAt = now + 1_000
      let epoch = try #require(try await left.storage.syncPosition().epoch)
      let capture = try #require(
        try await left.storage.syncOutbound(atMs: sendAt, excluding: [], readySaves: []).first)
      try #require(capture.operations.first?.kind == .save)
      let pending = try await left.storage.beginSyncCommit(capture, epoch: epoch, atMs: sendAt)
      try await left.storage.deferSyncCommit(
        pending, until: sendAt + 5_000, code: "network", rejected: false, retryWindowMs: nil)
      try await left.sync.settleFixtureUploads()
      try await right.sync.settleFixtureUploads()
      #expect(try await right.storage.mealSnapshot(id: split.mealID) == nil)
      #expect(
        try await right.storage.mealSnapshot(id: source)?.items.map(\.id) == [
          first.itemID, second.itemID,
        ])

      clock.advance(6)
      try await syncArrangements(left, right)
      let received = try #require(try await right.storage.mealSnapshot(id: split.mealID))
      #expect(received.items.map(\.id) == [third.itemID])
      #expect(received.memo == memo)
      guard case .decided(let copied, _) = received.place else {
        Issue.record("Missing inherited place")
        return
      }
      #expect(copied.kind == .home)

      _ = try await arrange(
        right.storage, meal: source, action: .move(selected: [second.itemID], to: .init(received)),
        at: now + 5)
      try await syncArrangements(right, left)
      let moved = try #require(try await left.storage.mealSnapshot(id: split.mealID))
      #expect(moved.items.map(\.id) == [second.itemID, third.itemID])

      _ = try await arrange(
        left.storage, meal: source, action: .merge(with: .init(moved), selectedPlace: nil),
        at: now + 6)
      try await syncArrangements(left, right)
      let merged = try #require(try await right.storage.mealSnapshot(id: source))
      #expect(merged.items.map(\.id) == [first.itemID, second.itemID, third.itemID])
      #expect(merged.memo == memo)
      #expect(try await right.storage.mealSnapshot(id: split.mealID) == nil)

      _ = try await arrange(
        right.storage, meal: source,
        action: .pair(selected: [first.itemID, second.itemID], selectedName: nil), at: now + 7)
      try await syncArrangements(right, left)
      let paired = try #require(try await left.storage.mealSnapshot(id: source))
      #expect(paired.items.map(\.id) == [first.itemID, third.itemID])
      #expect(paired.items.first?.photos.map(\.photoID) == [first.photoID, second.photoID])

      _ = try await arrange(
        left.storage, meal: source, action: .apart(itemID: first.itemID), at: now + 8)
      try await syncArrangements(left, right)
      for storage in [left.storage, right.storage] {
        let restored = try #require(try await storage.mealSnapshot(id: source))
        #expect(restored.items.map(\.id) == [first.itemID, second.itemID, third.itemID])
        #expect(
          restored.items.flatMap(\.photos).map(\.photoID) == [
            first.photoID, second.photoID, third.photoID,
          ])
        #expect(restored.items.map(\.atMs) == [now, now + 1, now + 2])
        #expect(restored.memo == memo)
      }
    }

    /// The request of a save can fail once while the operations after it go through. By then its
    /// item has left the meal, which has no other item.
    @Test func lateSaveAppearsAfterItsItemMovedOutOfAnEmptiedMeal() async throws {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 478))
      let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let subject = "late-save-fixture-" + UUID().uuidString.lowercased()
      let clock = SeedClock(.now)
      let left = try await device(
        root: root.appending(path: "left"), subject: subject, api: client, syncClock: clock)
      let right = try await device(
        root: root.appending(path: "right"), subject: subject, api: client, syncClock: clock)
      try await syncArrangements(left, right)
      let now = Int64(clock.now().timeIntervalSince1970 * 1000)
      let install = UUID()
      let source = try id(now)
      let removed = try await captureForArrangement(
        left.storage, meal: source, at: now, tone: 1, install: install,
        intent: .init(mode: .new))
      clock.advance(1)
      try await syncArrangements(left, right)
      let moved = try await captureForArrangement(
        left.storage, meal: source, at: now + 1, tone: 2, install: install,
        intent: .init(mode: .join, selectedPlace: .home))
      let split = try await arrange(
        left.storage, meal: source, action: .split(selected: [moved.itemID]), at: now + 2)
      let removal = try await right.storage.removeItem(
        removed.itemID, request: .init(nowMs: now + 3, offsetMinutes: 0, online: false))
      try #require(removal.committedRemoval)
      try await right.sync.settleFixtureUploads()

      let sendAt = now + 1_000
      let epoch = try #require(try await left.storage.syncPosition().epoch)
      let save = try #require(
        try await left.storage.syncOutbound(atMs: sendAt, excluding: [], readySaves: []).first)
      try #require(save.operations.map(\.kind) == [.save, .place])
      let pending = try await left.storage.beginSyncCommit(save, epoch: epoch, atMs: sendAt)
      try await left.storage.deferSyncCommit(
        pending, until: sendAt + 5_000, code: "network", rejected: false, retryWindowMs: nil)
      try await left.sync.settleFixtureUploads()
      clock.advance(6)
      try await syncArrangements(left, right)

      let received = try #require(try await right.storage.mealSnapshot(id: split.mealID))
      #expect(received.items.map(\.id) == [moved.itemID])
      #expect(received.items.first?.photos.map(\.photoID) == [moved.photoID])
      guard case .decided(let place, _) = received.place else {
        Issue.record("Missing inherited place")
        return
      }
      #expect(place.kind == .home)
      #expect(try await right.storage.mealSnapshot(id: source) == nil)
    }

    private func captureForArrangement(
      _ storage: RecordStorage, meal: UUID, at: Int64, tone: Int, install: UUID,
      intent: RecordPreviewIntent
    ) async throws -> CaptureContext {
      let capture = try CaptureContext(
        itemID: id(at), photoID: id(at), atMs: at, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: install)
      _ = try await storage.protect(jpeg(tone: tone), capture: capture, intent: intent)
      let request = RecordReadRequest(
        nowMs: at, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: meal))
      let shown = try #require(try await storage.recordSnapshot(request).preview)
      try #require(shown.mealID == meal)
      _ = try await storage.save(capture: capture, shown: shown, atMs: at)
      return capture
    }

    private func arrange(
      _ storage: RecordStorage, meal: UUID, action: RecordArrangementAction, at: Int64
    ) async throws -> RecordArrangementSaved {
      let shown = try #require(try await storage.mealSnapshot(id: meal))
      let result = try await storage.commitArrangement(from: .init(shown), action: action, atMs: at)
      guard case .saved(let saved) = result else {
        Issue.record("Arrangement was rejected: \(result)")
        throw RecordStoreError.invalidSave
      }
      return saved
    }

    private func syncArrangements(_ sender: FixtureDevice, _ receiver: FixtureDevice) async throws {
      try await sender.sync.settleFixtureUploads()
      try await receiver.sync.settleFixtureUploads()
      #expect(try await sender.storage.syncStatus().unsentCount == 0)
      #expect(try await receiver.storage.syncStatus().unsentCount == 0)
    }
  }
#endif
