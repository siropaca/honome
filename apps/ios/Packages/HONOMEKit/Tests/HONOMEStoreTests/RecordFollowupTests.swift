import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import Testing

@testable import HONOMEStore

private let reviewTime = fixtureTime
private func fixed(
  _ s: RecordStorage, _ c: CaptureContext, lat: Double = 1, region: Bool = true, at: Int64
) async throws {
  let f = CaptureLocation(latitude: lat, longitude: 2, accuracy: 5, measuredAt: recordDate(at))!
  var w = FixWindow(capturedAt: recordDate(c.atMs), recent: [])
  w.resume(at: recordDate(c.atMs))
  w.offer(f, receivedAt: f.measuredAt)
  w.beginResolving(at: f.measuredAt)
  try await s.checkpointLocation(itemID: c.itemID, window: w)
  try await s.finishLocation(
    itemID: c.itemID, status: .located(f, region ? await Resolver().region(f) : nil), atMs: at + 1)
}
private func dump(_ s: RecordStorage, _ q: String) async throws -> [String] {
  try await s.read { db, _ in try Row.fetchAll(db, sql: q).map { "\($0)" } }
}
private func short(_ p: RecordMealPlace?) -> String {
  guard case .decided(let d, let shop)? = p else { return String(describing: p) }
  return "\(d.kind)/\(d.origin)/\(shop?.name ?? d.region?.label ?? "-")"
}
private func synced(_ s: RecordStorage) async throws {
  try await s.write { db, _ in try db.execute(sql: "DELETE FROM outbox") }
}

@Suite(.serialized) struct RecordStorageFollowupTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  @Test func n1RegionArrivesAtTap() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    let r = try await s.recordSnapshot(
      req(reviewTime, preview: .init(capture: c, newMealID: rid())))
    try await fixed(s, c, at: reviewTime + 1000)
    #expect(r.previewLocating)
    _ = try await s.save(capture: c, shown: #require(r.preview), atMs: reviewTime + 2000)
    guard
      case .decided(let decision, _)? = try await s.recordSnapshot(req(reviewTime + 2000)).meal?
        .place
    else {
      Issue.record("Expected the arrived region")
      return
    }
    #expect(decision.kind == .region && decision.origin == .auto)
  }
  @Test func n1bMealChangesAtTap() async throws {
    let s = try openStorage()
    let a = try cap(reviewTime)
    let c = try cap(reviewTime + 60_000)
    _ = try await take(s, a, .init(selectedPlace: .home))
    try await fixed(s, a, at: reviewTime + 1)
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    let r = try await s.recordSnapshot(
      req(reviewTime + 60_000, preview: .init(capture: c, newMealID: rid()))
    ).preview!
    try await fixed(s, c, lat: 3, at: reviewTime + 61_000)
    #expect(r.action == .add)
    _ = try await s.save(capture: c, shown: r, atMs: reviewTime + 62_000)
    #expect(try await saveBody(s, c).membership.mealId == r.mealID.recordKey)
  }
  @Test func n2ToggleBackToJoin() async throws {
    let s = try openStorage()
    let v = try await take(s, cap(reviewTime), .init(selectedPlace: .home))
    let c = try cap(reviewTime + 1000)
    let other = RecordPlace.newShop(id: try rid(), name: "B")
    let d = try await s.protect(jpeg(), capture: c, intent: .init(selectedPlace: other))
    let new = try rid()
    let a = try await s.recordSnapshot(
      req(reviewTime + 1000, preview: .init(capture: c, newMealID: new)))
    let i = try d.previewIntent()
    #expect(i.selectedPlace == other)
    let joined = try await s.switchPreviewMeal(itemID: c.itemID, revision: d.revision, mode: .join)
    #expect(try joined.previewIntent().selectedPlace == nil)
    let b = try await s.recordSnapshot(
      req(reviewTime + 1000, preview: .init(capture: c, newMealID: new)))
    #expect(a.preview?.basis == .otherPlace && a.joinOption != nil)
    #expect(b.preview?.action == .add && b.preview?.basis == .switchJoin)
    #expect(b.preview?.mealID == v.mealID && b.preview?.place == .home)
    let selected = try await s.selectPreviewPlace(
      itemID: c.itemID, revision: joined.revision, place: other)
    #expect(try selected.previewIntent().mode == .automatic)
    let splitAgain = try await s.recordSnapshot(
      req(reviewTime + 1000, preview: .init(capture: c, newMealID: new)))
    #expect(splitAgain.preview?.basis == .otherPlace && splitAgain.preview?.place == other)

  }
  /// Both active and recovered drafts keep the registration they use, including its coordinates.
  @Test(arguments: [false, true]) func n3DraftChoosesPrunedShop(recovered: Bool) async throws {
    let s = try openStorage()
    let pos = CapturePosition(
      point: .init(lat: 1, lon: 2, accuracyM: nil),
      measuredAtMs: nil, source: .photo, reduced: false)
    let a = try cap(reviewTime, position: pos)
    let shop = try rid()
    _ = try await take(s, a, .init(selectedPlace: .newShop(id: shop, name: "Shop")))
    try await synced(s)
    let c = try cap(reviewTime + 1000)
    _ = try await s.protect(jpeg(), capture: c, intent: .init(selectedPlace: .shop(shop)))
    if recovered {
      try await s.write { db, owner in
        try db.execute(
          sql: "UPDATE drafts SET status = 'recovered' WHERE account_id = ? AND item_id = ?",
          arguments: [owner, c.itemID.recordKey])
      }
    }
    _ = try await s.removeItem(a.itemID, request: req(reviewTime + 2000))
    #expect(
      try await s.read { db, owner in
        try Double.fetchOne(
          db, sql: "SELECT lat FROM shops WHERE account_id = ? AND shop_id = ?",
          arguments: [owner, shop.recordKey])
      } == 1)
    if recovered { _ = try await s.openRecoveredDraft(itemID: c.itemID) }
    let v = try #require(
      try await s.recordSnapshot(
        req(reviewTime + 3000, preview: .init(capture: c, newMealID: rid()))
      ).preview)
    _ = try await s.save(capture: c, shown: v, atMs: reviewTime + 3000)
    #expect(try await saveBody(s, c).pairedPlaceId != nil)
  }

  @Test func n4CompetingLeavesUnsentPlace() async throws {
    let one = try openStorage()
    let two = try openStorage()
    let x = try cap(reviewTime)
    let c = try cap(reviewTime + 1000)
    _ = try await take(one, c)
    let v = try await take(two, x)
    try await synced(two)
    let before = short(try await two.recordSnapshot(req(reviewTime + 1)).meal?.place)
    let k = try await take(two, c, .init(selectedPlace: .home))
    let bytes = try await saveBody(one, c)
    try await two.adoptCompetingSave(bytes, atMs: reviewTime + 3000)
    let after = try await two.recordSnapshot(req(reviewTime + 4000, sheet: v.mealID))
    #expect(k.mealID == v.mealID)
    #expect(short(after.sheet?.place) == before)
    #expect(try await dump(two, "SELECT kind FROM outbox").isEmpty)
  }
  @Test func n5UncertainDownloadAgain() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    _ = try await s.prepareRoll(
      photo: c.photoID.recordKey, install: install.recordKey, intent: .download, restarting: false)
    _ = try await s.submitRoll(photo: c.photoID.recordKey, install: install.recordKey)
    let lib = Library(.allowed)
    let roll = RecordCameraRoll(
      storage: s, installID: install, library: lib, nowMs: { reviewTime + 5 })
    _ = try await roll.resume()
    let a = try await roll.add(photoID: c.photoID, intent: .download)
    let b = try await roll.add(photoID: c.photoID, intent: .download)
    let v = try await s.recordSnapshot(
      req(reviewTime, preview: .init(capture: c, newMealID: rid()))
    ).preview!
    _ = try await s.save(capture: c, shown: v, atMs: reviewTime + 10)
    #expect(a == .written(localID: "p1") && b == a)
    #expect(try await roll.add(photoID: c.photoID, intent: .automatic) == a)
    #expect(await lib.n == 1)
  }
  @Test func n6AncestorRekeyed() async throws {
    let s = try openStorage()
    let a = try cap(reviewTime)
    let b = try cap(reviewTime + 1000)
    let v = try await take(s, a, .init(selectedPlace: .home))
    _ = try await take(s, b)
    let m = try await s.recordSnapshot(req(reviewTime + 1001)).meal!
    let two = try await s.changeMealPlace(shown: m, place: .noPlace, atMs: reviewTime + 1500)
    _ = try await s.removeItem(a.itemID, request: req(reviewTime + 2000))
    let ops = try await s.read { db, _ in
      try Row.fetchAll(db, sql: "SELECT kind, op, body FROM outbox ORDER BY rowid").map {
        ($0["kind"] as String, $0["op"] as String, $0["body"] as Data)
      }
    }
    let sent = Set(ops.map(\.1))
    let child = try #require(ops.first { $0.1 == two.recordKey })
    let decision = try APICodec.decoder().decode(PlaceRecordBody.self, from: child.2).decision
    #expect(decision.depth == 2 && decision.previousId != nil)
    #expect(
      try await s.recordSnapshot(req(reviewTime + 2001, sheet: v.mealID)).sheet?.place.selection
        == .noPlace)
    let sb = try await saveBody(s, b)
    #expect(sb.membership.shownDecisionId == decision.previousId)
    #expect(!sent.contains(decision.previousId ?? ""))
  }
  @Test func n7AttemptedPlace() async throws {
    let s = try openStorage()
    let a = try cap(reviewTime)
    _ = try await take(s, a, .init(selectedPlace: .home))
    try await s.write { db, _ in try db.execute(sql: "UPDATE outbox SET attempts = 1") }
    _ = try await s.removeItem(a.itemID, request: req(reviewTime + 5))
    #expect(
      try await s.read { db, owner in
        try Bool.fetchOne(
          db, sql: "SELECT save_id IS NOT NULL FROM outbox WHERE account_id = ? AND kind = 'place'",
          arguments: [owner])
      } == true)
  }
  @MainActor @Test func n8TwoPendingResults() async throws {
    let s = try openStorage()
    var now = reviewTime - 500
    var located: Set<UUID> = []
    let session = RecordLocationSession(
      storage: s, driver: Driver(), resolver: Resolver(),
      time: { .init(wall: recordDate(now), uptime: Double(now) / 1000) },
      onState: { id, state in if case .located = state { located.insert(id) } },
      onError: { Issue.record("Location session: \($0)") })
    let t = session.tracker
    t.authorizationChanged(.allowed, reduced: false)
    t.setForeground(true)
    t.setCameraOpen(true)
    t.receive(
      [
        CaptureLocation(
          latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(reviewTime - 600))!
      ], moving: false)
    now = reviewTime
    let a = try cap(reviewTime)
    let b = try cap(reviewTime + 20_000)
    let gone = try cap(reviewTime + 1)
    t.shutter(id: a.itemID, at: recordDate(reviewTime))
    t.shutter(id: gone.itemID, at: recordDate(reviewTime + 1))
    session.cancel(itemID: gone.itemID)
    try await waitForRecordState { located.contains(a.itemID) }
    now = reviewTime + 19_000
    t.receive(
      [
        CaptureLocation(
          latitude: 5, longitude: 2, accuracy: 5, measuredAt: recordDate(reviewTime + 18_900))!
      ], moving: false)
    now = reviewTime + 20_000
    t.shutter(id: b.itemID, at: recordDate(now))
    try await waitForRecordState { located.contains(b.itemID) }
    for c in [b, a, gone] {
      _ = try await s.protect(jpeg(), capture: c, intent: .init())
      if c.itemID != gone.itemID {
        try await waitForRecordState {
          try await s.locationJobs(atMs: now).allSatisfy { $0.itemID != c.itemID }
        }
      }
      let v = try #require(
        try await s.recordSnapshot(
          req(now, preview: .init(capture: c, newMealID: rid()))
        ).preview)
      _ = try await s.save(capture: c, shown: v, atMs: now)
      let saved = try await saveBody(s, c)
      if c.itemID == gone.itemID {
        #expect(saved.location.state == .pending && saved.location.position == nil)
      } else {
        #expect(saved.location.state == .fixed)
        #expect(saved.location.position?.lat == (c.itemID == a.itemID ? 1 : 5))
      }
    }
  }
  /// Retains the finder hint until a terminal result and never saves it as a hand choice.
  @Test(arguments: [false, true]) func n9FinderRegionFlicker(resolveBeforeSave: Bool) async throws {
    let s = try openStorage()
    let c = try cap()
    let id = try rid()
    let location = try #require(
      CaptureLocation(
        latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(reviewTime)))
    let region = await Resolver().region(location)
    let camera = try await s.recordSnapshot(
      req(
        reviewTime,
        preview: .init(
          capture: c, newMealID: id, cameraIntent: .init(), finderRegion: region)))
    _ = try await s.protect(jpeg(), capture: c, intent: .init(), finderRegion: region)
    let p = try await s.recordSnapshot(req(reviewTime, preview: .init(capture: c, newMealID: id)))
    #expect(camera.preview?.place != nil && p.preview?.place == camera.preview?.place)
    #expect(p.preview?.choice == .automatic)
    if resolveBeforeSave {
      try await fixed(s, c, region: false, at: reviewTime + 1)
      let resolved = try await s.recordSnapshot(
        req(reviewTime + 2, preview: .init(capture: c, newMealID: id)))
      #expect(resolved.preview?.place == nil && !resolved.previewLocating)
    }
    _ = try await s.save(capture: c, shown: #require(p.preview), atMs: reviewTime + 3)
    #expect(try await saveBody(s, c).pairedPlaceId == nil)
  }

  /// Replays a buffered result if its first durable write was interrupted.
  @MainActor @Test func retryProtectionReplaysTheBufferedResultAfterAnInterruptedWrite()
    async throws
  {
    let s = try openStorage()
    let c = try cap(reviewTime + 1)
    var now = reviewTime
    var earlyResult = false
    var errors = 0
    let session = RecordLocationSession(
      storage: s, driver: Driver(), resolver: Resolver(),
      time: { .init(wall: recordDate(now), uptime: Double(now - reviewTime) / 1000) },
      onState: { _, state in if case .located = state { earlyResult = true } },
      onError: { _ in errors += 1 })
    let tracker = session.tracker
    tracker.authorizationChanged(.allowed, reduced: false)
    tracker.setForeground(true)
    tracker.setCameraOpen(true)
    tracker.receive(
      [
        try #require(
          CaptureLocation(
            latitude: 1, longitude: 2, accuracy: 5,
            measuredAt: recordDate(now)))
      ], moving: false)
    now += 1
    tracker.shutter(id: c.itemID, at: recordDate(now))
    try await waitForRecordState { earlyResult }
    try await s.write { db, _ in
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER fail_location_write BEFORE UPDATE OF metadata ON drafts
          BEGIN SELECT RAISE(ABORT, 'interrupted measurement'); END
          """)
    }
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    try await waitForRecordState { errors > 0 }
    try await s.write { db, _ in try db.execute(sql: "DROP TRIGGER fail_location_write") }
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    let request = req(now, preview: .init(capture: c, newMealID: try rid()))
    try await waitForRecordState { try await !s.recordSnapshot(request).previewLocating }
    let snapshot = try await s.recordSnapshot(request)
    guard case .region? = snapshot.preview?.place else {
      Issue.record("Expected the completed region after retrying protection")
      return
    }
    #expect(!snapshot.previewLocating)
  }

  /// A late item that saw home still gets the accepted shop decision after coordinate cleanup.
  @Test func n10PruneThenLateItem() async throws {
    let s = try openStorage()
    let pos = CapturePosition(
      point: .init(lat: 1, lon: 2, accuracyM: nil),
      measuredAtMs: nil, source: .photo, reduced: false)
    let a = try cap(reviewTime, position: pos)
    let v = try await take(s, a, .init(selectedPlace: .home))
    let home = try #require(try await saveBody(s, a).pairedPlaceId)
    let m = try #require(try await s.recordSnapshot(req(reviewTime + 1)).meal)
    let shop = try rid()
    let winner = try await s.changeMealPlace(
      shown: m, place: .newShop(id: shop, name: "Fixture Shop"),
      atMs: reviewTime + 2)
    try await s.write { db, owner in
      try db.execute(
        sql: "UPDATE place_decisions SET seq = depth WHERE account_id = ?", arguments: [owner])
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id, seq, op, kind, raw, applied)
            SELECT account_id, 2, op, kind, body, 1 FROM outbox WHERE account_id = ? AND op = ?
          """, arguments: [owner, winner.recordKey])
    }
    try await synced(s)
    _ = try await s.removeItem(a.itemID, request: req(reviewTime + 5))
    try await s.read { db, owner in
      let row = try #require(
        try Row.fetchOne(
          db,
          sql: """
            SELECT d.previous_id, d.seq, s.name, s.lat FROM place_decisions d
            JOIN shops s USING (account_id, shop_id) WHERE d.account_id = ? AND d.decision_id = ?
            """, arguments: [owner, winner.recordKey]))
      #expect(row["previous_id"] as String == home && row["seq"] as Int == 2)
      #expect(row["name"] as String == "Fixture Shop" && (row["lat"] as Double?) == nil)
      let saved = try #require(
        try Row.fetchOne(
          db, sql: "SELECT raw, seq FROM inbox WHERE account_id = ?", arguments: [owner]))
      #expect((saved["raw"] as Data?) == nil && saved["seq"] as Int == 2)
    }
    let late = try rid()
    let save = try rid()
    try await s.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO items VALUES (?,?,?,?,540,NULL,'capture',NULL,?,'camera','ios','1',478,?)
          """,
        arguments: [
          owner, late.recordKey, save.recordKey, reviewTime + 3, reviewTime + 3, install.recordKey,
        ])
      try db.execute(
        sql: """
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis,
              rule, day_key, shown_decision_id, choice, decided_at)
          VALUES (?,?,?,?,?,'add','automatic',2,NULL,?,'kept',?)
          """,
        arguments: [
          owner, late.recordKey, save.recordKey, v.mealID.recordKey, save.recordKey, home,
          reviewTime + 3,
        ])
    }
    let restored = try await s.recordSnapshot(req(reviewTime + 6, sheet: v.mealID))
    #expect(restored.sheet?.place.selection == .shop(shop))
  }

  /// Keeps the previously attempted operation ID and its exact wire body.
  @Test func n11AdoptKeepsOperationIDAndBody() async throws {
    let one = try openStorage()
    let two = try openStorage()
    let c = try cap()
    let meal = try rid()
    _ = try await take(one, c, new: meal)
    _ = try await take(two, c, .init(selectedPlace: .home), new: meal)
    try await two.write { db, _ in try db.execute(sql: "UPDATE outbox SET attempts = 1") }
    let q: @Sendable (Database) throws -> (String, Data) = { db in
      let r = try Row.fetchOne(db, sql: "SELECT op, body FROM outbox WHERE kind='place'")!
      return (r["op"], r["body"])
    }
    let x = try await two.read { db, _ in try q(db) }
    try await two.adoptCompetingSave(saveBody(one, c), atMs: reviewTime + 5)
    let y = try await two.read { db, _ in try q(db) }
    #expect(x.0 == y.0 && x.1 == y.1)
  }
}
