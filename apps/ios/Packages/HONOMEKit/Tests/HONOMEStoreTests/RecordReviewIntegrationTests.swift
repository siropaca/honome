import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import Testing

@testable import HONOMEStore

func saveBody(_ s: RecordStorage, _ c: CaptureContext) async throws -> SaveRecordBody {
  let k = c.itemID.recordKey
  return try APICodec.decoder().decode(
    SaveRecordBody.self,
    from: try await s.read { db, _ in
      try Data.fetchOne(
        db,
        sql:
          "SELECT body FROM outbox JOIN outbox_items USING (account_id, op) WHERE kind='save' AND item_id = ?",
        arguments: [k])!
    })
}
actor Slow: RecordPhotoLibrary {
  var n = 0
  func authorization() async -> RecordRollAuthorization { .allowed }
  func requestAuthorization() async -> RecordRollAuthorization { .allowed }
  func add(_ p: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void) async throws
    -> String
  {
    n += 1
    placeholder("p")
    try await Task.sleep(for: .milliseconds(200))
    return "p"
  }
}
private enum ReceivingRollback: Error { case injected }

private struct QueuedWork: Equatable, Sendable {
  let kind: String
  let save: String?
  let count: Int
}
@Suite(.serialized) struct RecordStorageReviewIntegrationTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  /// Rebinds choice, location and camera roll inside the receiving transaction.
  @Test func s1SameMeal() async throws {
    let one = try openStorage()
    let two = try openStorage()
    let meal = try rid()
    let x = try cap(fixtureTime)
    let c = try cap(fixtureTime + 1000)
    _ = try await take(one, x, new: meal)
    _ = try await take(one, c)
    _ = try await take(two, x, new: meal)
    let v = try await take(two, c, .init(selectedPlace: .newShop(id: rid(), name: "Shop")))
    let f = CaptureLocation(
      latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(fixtureTime + 2000))!
    var w = FixWindow(capturedAt: recordDate(fixtureTime + 1000), recent: [])
    w.resume(at: recordDate(fixtureTime + 1000))
    w.offer(f, receivedAt: f.measuredAt)
    w.beginResolving(at: f.measuredAt)
    try await two.checkpointLocation(itemID: c.itemID, window: w)
    try await two.finishLocation(
      itemID: c.itemID, status: .located(f, await Resolver().region(f)), atMs: fixtureTime + 2500)
    let roll = RecordCameraRoll(
      storage: two, installID: install, library: Slow(), nowMs: { fixtureTime + 3000 })
    _ = try await roll.add(photoID: c.photoID, intent: .automatic)
    let a = try await saveBody(one, c)
    await #expect(throws: ReceivingRollback.injected) {
      try await two.writeReceiving {
        try $0.adoptCompetingSave(a, atMs: fixtureTime + 4000)
        throw ReceivingRollback.injected
      }
    }
    let local = try await saveBody(two, c)
    #expect(local.saveId != a.saveId)
    try await two.writeReceiving { try $0.adoptCompetingSave(a, atMs: fixtureTime + 4000) }
    let snap = try await two.recordSnapshot(req(fixtureTime + 5000))
    #expect(v.mealID == meal && snap.meal?.items.count == 2)
    #expect(snap.meal?.items.first?.position?.point.lat == 1)
    let queued = try await two.read { db, owner in
      try Row.fetchAll(
        db,
        sql:
          "SELECT kind, save_id, (SELECT count(*) FROM outbox_items i WHERE i.op = b.op AND i.account_id = b.account_id) AS n FROM outbox b WHERE b.account_id = ?",
        arguments: [owner]
      ).map {
        QueuedWork(kind: $0["kind"], save: $0["save_id"], count: $0["n"])
      }
    }
    #expect(queued.contains(.init(kind: "place", save: local.saveId, count: 2)))
    #expect(queued.contains(.init(kind: "locate", save: a.saveId, count: 1)))
    #expect(queued.contains(.init(kind: "roll", save: a.saveId, count: 1)))

  }
  /// Coalesces requests from explicit addition and recovery.
  @Test func s2Concurrent() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c)
    let lib = Slow()
    let roll = RecordCameraRoll(
      storage: s, installID: install, library: lib, nowMs: { fixtureTime + 5 })
    async let a = roll.add(photoID: c.photoID, intent: .automatic)
    async let b = roll.add(photoID: c.photoID, intent: .automatic)
    async let r = roll.resume()
    #expect(try await a == .written(localID: "p"))
    #expect(try await b == .written(localID: "p"))
    _ = try await r
    #expect(await lib.n == 1)
  }
  /// Updates the strip at 5:00 and keeps the old meal when another member is removed.
  @Test func s3MiddleAndFive() async throws {
    let s = try openStorage()
    let d = fixtureTime - (fixtureTime + 4 * 3_600_000) % 86_400_000 + 86_400_000
    let a = try cap(d - 60_000)
    let b = try cap(d - 30_000)
    let v = try await take(s, a, .init(selectedPlace: .home))
    _ = try await take(s, b)
    let x = try await s.recordSnapshot(req(d - 1))
    let y = try await s.recordSnapshot(req(d))
    #expect(x.band == .current && x.refreshAtMs == d && y.band == .previous)
    let z = try await take(s, cap(d + 1))
    #expect(z.action == .new && z.mealID != v.mealID)
    let r = try await s.removeItem(a.itemID, request: req(d + 2, sheet: v.mealID))
    #expect(r.committedRemoval && r.retiredPhotos == [a.photoID])
    let repeated = try await s.removeItem(a.itemID, request: req(d + 3, sheet: v.mealID))
    #expect(!repeated.committedRemoval && repeated.retiredPhotos.isEmpty)
    #expect(!r.closedMeal && r.snapshot.sheet?.items.map(\.id) == [b.itemID])
    #expect(r.snapshot.sheet?.place.selection == .home)
  }
}
