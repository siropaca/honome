import CoreGraphics
import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import ImageIO
import Synchronization
import Testing

@testable import HONOMEStore

let fixtureTime: Int64 = 1_800_000_000_000
let owner = UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, 1))
let ticket = SessionTicket(accountId: owner.uuidString.lowercased(), sessionId: "s", generation: 1)
let install = UUID()
func rid(_ at: Int64 = fixtureTime) throws -> UUID { try UUID.recordID(atMs: at) }
/// Owns the disposable database trees used by one review test.
final class ReviewWorkspace {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  deinit { try? FileManager.default.removeItem(at: directory) }
}

protocol RecordReviewFixture {
  var workspace: ReviewWorkspace { get }
}

extension RecordReviewFixture {
  /// Opens an isolated account with the same installation in each simulated device.
  func openStorage() throws -> RecordStorage {
    try openDatabase().recordStorage(ticket: ticket, build: .init(version: "1", number: 478))
  }

  func openDatabase() throws -> SQLiteAccountDatabase {
    let folder = workspace.directory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let files = SQLiteAccountFiles(folder: folder)
    return try #require(
      try files.create(
        build: 478, at: .now,
        restoring: .init(
          ticket: ticket, subject: "fixture", email: "fixture@example.invalid", signedInAt: .now))
        as? SQLiteAccountDatabase)
  }
}

func cap(_ at: Int64 = fixtureTime, position: CapturePosition? = nil) throws -> CaptureContext {
  try .init(
    itemID: rid(at), photoID: rid(at), atMs: at, offsetMinutes: 540, timeZone: nil,
    position: position, appVersion: "1", build: 478, installID: install)
}
func jpeg() -> Data {
  let c = CGContext(
    data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 32,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  let d = NSMutableData()
  let e = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil)!
  CGImageDestinationAddImage(e, c.makeImage()!, nil)
  CGImageDestinationFinalize(e)
  return d as Data
}
func req(_ now: Int64, sheet: UUID? = nil, preview: RecordPreviewRequest? = nil)
  -> RecordReadRequest
{
  .init(nowMs: now, offsetMinutes: 540, online: true, preview: preview, mealID: sheet)
}
/// Protects and saves through the ordinary snapshot, as a screen would.
func take(
  _ s: RecordStorage, _ c: CaptureContext, _ intent: RecordPreviewIntent = .init(), new: UUID? = nil
) async throws -> RecordSaveView {
  _ = try await s.protect(jpeg(), capture: c, intent: intent)
  let id = try new ?? rid(c.atMs)
  let v = try await s.recordSnapshot(req(c.atMs, preview: .init(capture: c, newMealID: id)))
    .preview!
  _ = try await s.save(capture: c, shown: v, atMs: c.atMs)
  return v
}

func relocateOriginal(_ storage: RecordStorage, capture: CaptureContext) async throws -> URL {
  try await storage.access { try relocateOriginal($0, capture: capture) }
}

func relocateOriginal(_ store: RecordStore, capture: CaptureContext) throws -> URL {
  let original = try store.originalURL(for: capture)
  let path = "picked/\(store.owner)/\(UUID().recordKey).original"
  let destination = store.root.appending(path: path)
  try DurableRecordFiles.directory(destination.deletingLastPathComponent())
  try FileManager.default.moveItem(at: original, to: destination)
  try store.write { db, owner in
    try db.execute(
      sql: """
        UPDATE local_photos SET path = ?, publication_version = publication_version + 1
        WHERE account_id = ? AND photo_id = ?
        """, arguments: [path, owner, capture.photoID.recordKey])
  }
  return destination
}

@MainActor final class Driver: LocationDriving {
  private(set) var demand: LocationDemand = .off
  /// Leaves authorization under the test's control.
  func requestWhenInUse() {}
  /// Records the actual demand emitted by the tracker.
  func apply(_ demand: LocationDemand) { self.demand = demand }
}
struct Resolver: RegionResolving {
  func region(_ l: CaptureLocation) async -> Region? {
    let fixtureName = "A"
    return Region(
      datasetYear: 2025, areaCode: "1", level: .town, originalName: fixtureName, label: fixtureName,
      dictionaryVersion: "1")
  }
}
actor Library: RecordPhotoLibrary {
  var auth: RecordRollAuthorization
  var fail: Bool
  var n = 0
  init(_ a: RecordRollAuthorization, fail: Bool = false) {
    auth = a
    self.fail = fail
  }
  func set(_ a: RecordRollAuthorization, fail: Bool) {
    auth = a
    self.fail = fail
  }
  func authorization() async -> RecordRollAuthorization { auth }
  func requestAuthorization() async -> RecordRollAuthorization { auth }
  func add(_ p: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void) async throws
    -> String
  {
    n += 1
    if fail { throw CancellationError() }
    placeholder("p\(n)")
    return "p\(n)"
  }
}

private actor UnidentifiedLibrary: RecordPhotoLibrary {
  var additions = 0

  /// Reports that PhotoKit is already authorized.
  func authorization() async -> RecordRollAuthorization { .allowed }

  /// Supplies authorized permission without prompting.
  func requestAuthorization() async -> RecordRollAuthorization { .allowed }

  /// Simulates a successful PhotoKit change with no usable asset identifier.
  func add(_ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void) async throws
    -> String
  {
    additions += 1
    throw RecordPhotoLibraryError.missingIdentifier
  }
}

/// Waits for an observable state without assuming how fast the simulator or Mac is scheduled.
@MainActor
func waitForRecordState(_ ready: () async throws -> Bool) async throws {
  let deadline = ContinuousClock.now.advanced(by: .seconds(20))
  while try await !ready() {
    try #require(ContinuousClock.now < deadline)
    try await Task.sleep(for: .milliseconds(15))
  }
}

@Suite(.serialized) struct RecordStorageReviewTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  /// Replays a fast tracker result on either side of durable draft protection.
  @MainActor @Test(arguments: [true, false]) func r1EarlyFix(protectLate: Bool) async throws {
    let s = try openStorage()
    let fix = CaptureLocation(
      latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(fixtureTime - 1000))!
    let c = try cap(fixtureTime, position: fix.recordPosition)
    var now = fixtureTime - 500
    var states: [LocationStatus] = []
    let session = RecordLocationSession(
      storage: s, driver: Driver(), resolver: Resolver(),
      time: { .init(wall: recordDate(now), uptime: Double(now) / 1000) },
      onState: { _, st in states.append(st) }, onError: { print("R1 error", $0) })
    let t = session.tracker
    t.authorizationChanged(.allowed, reduced: false)
    t.setForeground(true)
    t.setCameraOpen(true)
    t.receive([fix], moving: false)
    now = fixtureTime
    if !protectLate { _ = try await s.protect(jpeg(), capture: c, intent: .init()) }
    t.shutter(id: c.itemID, at: recordDate(fixtureTime - 1))
    try await waitForRecordState {
      states.contains {
        if case .located = $0 { return true }
        return false
      }
    }
    if protectLate { _ = try await s.protect(jpeg(), capture: c, intent: .init()) }
    now = fixtureTime + 30_000
    t.refresh()
    let request = req(now, preview: .init(capture: c, newMealID: try rid()))
    try await waitForRecordState { try await !s.recordSnapshot(request).previewLocating }
    let snap = try await s.recordSnapshot(request)
    _ = try await s.save(capture: c, shown: #require(snap.preview), atMs: now)
    now = fixtureTime + 200_000
    t.refresh()
    let after = try await s.recordSnapshot(req(now))
    #expect(!snap.previewLocating)
    guard case .region = snap.preview?.place else {
      Issue.record("Expected the buffered region")
      return
    }
    #expect(after.meal?.items.first?.position?.point.lat == 1)
    #expect(try await s.locationJobs(atMs: now).isEmpty)
  }
  /// A removed saved item releases the tracker's demand without a screen cancellation call.
  @MainActor @Test func removingItemCancelsTheLocationSession() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c)
    let driver = Driver()
    let session = RecordLocationSession(
      storage: s, driver: driver, resolver: Resolver(),
      time: { .init(wall: recordDate(fixtureTime), uptime: 1) },
      onError: { Issue.record("Location session: \($0)") })
    session.tracker.authorizationChanged(.allowed, reduced: false)
    session.tracker.setForeground(true)
    session.tracker.shutter(id: c.itemID, at: recordDate(fixtureTime))
    #expect(driver.demand != .off)
    for _ in 0..<8 { await Task.yield() }
    _ = try await s.removeItem(c.itemID, request: req(fixtureTime + 1))
    for _ in 0..<50 where driver.demand != .off { try await Task.sleep(for: .milliseconds(10)) }
    #expect(driver.demand == .off)
    #expect(try await s.locationJobs(atMs: fixtureTime + 1).isEmpty)
  }

  /// Exercises independent edit and measurement revisions against the drawn preview.
  @Test func r2Revision() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    let shown = try await s.recordSnapshot(
      req(fixtureTime, preview: .init(capture: c, newMealID: rid()))
    )
    .preview!
    var w = FixWindow(capturedAt: recordDate(fixtureTime), recent: [])
    w.resume(at: recordDate(fixtureTime))
    w.offer(
      CaptureLocation(
        latitude: 1, longitude: 2, accuracy: 80, measuredAt: recordDate(fixtureTime + 1000))!,
      receivedAt: recordDate(fixtureTime + 1000))
    try await s.checkpointLocation(itemID: c.itemID, window: w)
    let again = try #require(
      try await s.recordSnapshot(
        req(fixtureTime, preview: .init(capture: c, newMealID: shown.mealID))
      )
      .preview)
    #expect(again.revision == shown.revision)
    #expect(again.locationRevision != shown.locationRevision)
    let edited = try await s.updatePreview(
      itemID: c.itemID, revision: shown.revision, intent: .init())
    #expect(edited.revision == shown.revision + 1)
    await #expect(throws: RecordStoreError.staleRevision) {
      try await s.save(capture: c, shown: shown, atMs: fixtureTime + 1100)
    }
    let updated = try #require(
      try await s.recordSnapshot(
        req(fixtureTime, preview: .init(capture: c, newMealID: shown.mealID))
      )
      .preview)
    let locationOnly = CaptureLocation(
      latitude: 1, longitude: 2, accuracy: 60, measuredAt: recordDate(fixtureTime + 1001))!
    w.offer(locationOnly, receivedAt: recordDate(fixtureTime + 1001))
    try await s.checkpointLocation(itemID: c.itemID, window: w)
    _ = try await s.save(capture: c, shown: updated, atMs: fixtureTime + 1100)

  }
  /// Updates the clock after observation starts and before a record arrives.
  @Test func r3StaleClock() async throws {
    let s = try openStorage()
    let clock = Mutex(fixtureTime)
    var it = try await s.observeRecords(req(fixtureTime), nowMs: { clock.withLock { $0 } })
      .makeAsyncIterator()
    _ = try await it.next()
    clock.withLock { $0 = fixtureTime + 60_001 }
    _ = try await take(s, cap(fixtureTime + 60_000))
    let v = try await it.next()!
    let fresh = try await s.recordSnapshot(req(fixtureTime + 60_001))
    #expect(v.band == fresh.band)
    #expect(v.band == .current)
  }
  /// Finishes a damaged photo and continues at the next queued photo.
  @Test func r4ResumeBlocked() async throws {
    let s = try openStorage()
    let a = try cap(fixtureTime)
    let b = try cap(fixtureTime + 1000)
    _ = try await take(s, a)
    _ = try await take(s, b)
    let url = try await s.originalURL(for: a)
    try Data("broken".utf8).write(to: url)
    let lib = Library(.allowed)
    let roll = RecordCameraRoll(
      storage: s, installID: install, library: lib, nowMs: { fixtureTime + 5000 })
    let result = try await roll.resume()
    #expect(result[a.photoID] == .failed(uncertain: false))
    #expect(result[b.photoID] == .written(localID: "p1"))
    #expect(await lib.n == 1)
    #expect(try await roll.resume().isEmpty)

  }
  /// Reopens definite preview failures when the photo is saved.
  @Test(arguments: [true, false]) func r5DeniedThenSaved(denied: Bool) async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    let lib = Library(denied ? .denied : .allowed, fail: true)
    let roll = RecordCameraRoll(
      storage: s, installID: install, library: lib, nowMs: { fixtureTime + 5 })
    let first = try await roll.add(photoID: c.photoID, intent: .download)
    await lib.set(.allowed, fail: false)
    let v = try await s.recordSnapshot(
      req(fixtureTime, preview: .init(capture: c, newMealID: rid()))
    )
    .preview!
    _ = try await s.save(capture: c, shown: v, atMs: fixtureTime + 10)
    let n = await lib.n
    let second = try await roll.add(photoID: c.photoID, intent: .automatic)
    #expect(first == (denied ? .denied : .failed(uncertain: false)))
    #expect(second == .written(localID: denied ? "p1" : "p2"))
    #expect(await lib.n - n == 1)
  }
  /// Keeps the decision other live items were shown before adoption.
  @Test func r6CompetingDropsKeptPlace() async throws {
    let one = try openStorage()
    let two = try openStorage()
    let c = try cap()
    _ = try await take(one, c)
    let shop = try rid()
    let v = try await take(two, c, .init(selectedPlace: .newShop(id: shop, name: "Shop")))
    let next = try cap(fixtureTime + 1000)
    let k = try await take(two, next)
    let before = try await two.recordSnapshot(req(fixtureTime + 2000)).meal!
    let bytes = try await one.read { db, _ in
      try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE kind='save'")!
    }
    try await two.adoptCompetingSave(
      APICodec.decoder().decode(SaveRecordBody.self, from: bytes), atMs: fixtureTime + 3000)
    let after = try await two.recordSnapshot(req(fixtureTime + 4000, sheet: v.mealID))
    let sent = try await two.read { db, _ in
      try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE kind='save'")!
    }
    let body = try APICodec.decoder().decode(SaveRecordBody.self, from: sent)
    #expect(k.choice == .kept && k.mealID == v.mealID)
    #expect(after.sheet?.place == before.place)
    #expect(after.sheet?.items.map(\.id) == [next.itemID])
    #expect(body.shownShop?.name == "Shop")
  }
  /// Translates a resolved save location into a later fix of the adopted save.
  @Test func r6bLocalFixLost() async throws {
    let one = try openStorage()
    let two = try openStorage()
    let c = try cap()
    _ = try await take(one, c)
    _ = try await two.protect(jpeg(), capture: c, intent: .init())
    let f = CaptureLocation(
      latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(fixtureTime + 1000))!
    var w = FixWindow(capturedAt: recordDate(fixtureTime), recent: [])
    w.resume(at: recordDate(fixtureTime))
    w.offer(f, receivedAt: f.measuredAt)
    w.beginResolving(at: f.measuredAt)
    try await two.checkpointLocation(itemID: c.itemID, window: w)
    try await two.finishLocation(
      itemID: c.itemID, status: .located(f, await Resolver().region(f)), atMs: fixtureTime + 1500)
    let v = try await two.recordSnapshot(
      req(fixtureTime + 2000, preview: .init(capture: c, newMealID: rid()))
    ).preview!
    _ = try await two.save(capture: c, shown: v, atMs: fixtureTime + 2000)
    let bytes = try await one.read { db, _ in
      try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE kind='save'")!
    }
    try await two.adoptCompetingSave(
      APICodec.decoder().decode(SaveRecordBody.self, from: bytes), atMs: fixtureTime + 3000)
    #expect(
      try await two.recordSnapshot(req(fixtureTime + 4000)).meal?.items.first?.position?.point.lat
        == 1)
    #expect(try await two.locationJobs(atMs: fixtureTime + 4000).isEmpty)
  }
  /// Compares attempted bytes before and after the underlying photo is removed.
  @Test func r7RemoveRewritesPlace() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c, .init(selectedPlace: .newShop(id: rid(), name: "Shop")))
    let q = "SELECT op, body FROM outbox WHERE kind='place'"
    let a = try await s.read { db, _ in
      let r = try Row.fetchOne(db, sql: q)!
      return (r["op"] as String, r["body"] as Data)
    }
    try await s.write { db, _ in try db.execute(sql: "UPDATE outbox SET attempts = 1") }
    _ = try await s.removeItem(c.itemID, request: req(fixtureTime + 5))
    let b = try await s.read { db, _ in
      let r = try Row.fetchOne(db, sql: q)!
      return (r["op"] as String, r["body"] as Data)
    }
    #expect(a.0 == b.0 && a.1 == b.1)

  }
  /// Rejects a stale sheet, joins duplicate taps, and respects explicit no-place.
  @Test func r8SheetPitfalls() async throws {
    let s = try openStorage()
    let c = try cap()
    let v = try await take(s, c, .init(selectedPlace: .home))
    let shown = try #require(try await s.recordSnapshot(req(fixtureTime + 5)).meal)
    await #expect(throws: RecordStoreError.staleRevision) {
      try await s.changeMealPlace(
        mealID: v.mealID, shownDecisionID: nil, place: .noPlace, atMs: fixtureTime + 5)
    }
    let shop = try rid()
    let selection = RecordPlace.newShop(id: shop, name: "Fixture Shop")
    let change = try await s.changeMealPlace(shown: shown, place: selection, atMs: fixtureTime + 7)
    let again = try await s.changeMealPlace(shown: shown, place: selection, atMs: fixtureTime + 8)
    #expect(change == again)
    #expect(try await s.recordSnapshot(req(fixtureTime + 8)).meal?.place.selection == .shop(shop))
    let targets = try await s.read { db, owner in
      try String.fetchAll(
        db, sql: "SELECT item_id FROM outbox_items WHERE account_id = ? AND op = ?",
        arguments: [owner, change.recordKey])
    }
    #expect(targets == [c.itemID.recordKey])
    #expect(RecordPreviewIntent(selectedPlace: .noPlace).selectedPlace == .noPlace)
    let oldNoPlace = Data(#"{"none":{}}"#.utf8)
    #expect(try JSONDecoder().decode(RecordPlace.self, from: oldNoPlace) == .noPlace)
    let n = try cap(fixtureTime + 1000)
    let snap = try await s.recordSnapshot(
      req(
        fixtureTime + 1000,
        preview: .init(
          capture: n, newMealID: rid(),
          cameraIntent: RecordPreviewIntent(mode: .join).selectingPlace(.noPlace))))
    #expect(snap.preview?.action == .new)
    #expect(snap.preview?.place == RecordPlace.noPlace)
  }
  /// Keeps a previous automatic region out of a new meal.
  @Test func r9SwitchNewInheritsAutoRegion() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c)
    let f = CaptureLocation(
      latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(fixtureTime + 1000))!
    var w = FixWindow(capturedAt: recordDate(fixtureTime), recent: [])
    w.resume(at: recordDate(fixtureTime))
    w.offer(f, receivedAt: f.measuredAt)
    w.beginResolving(at: f.measuredAt)
    try await s.checkpointLocation(itemID: c.itemID, window: w)
    try await s.finishLocation(
      itemID: c.itemID, status: .located(f, await Resolver().region(f)), atMs: fixtureTime + 1500)
    let v = try await take(s, cap(fixtureTime + 5000), .init(mode: .new))
    #expect(v.choice == .automatic && v.place == nil)
  }
  /// Schedules the younger band badge even while the sheet badge is visible.
  @Test func r10Boundary() async throws {
    let s = try openStorage()
    let a = try await take(s, cap(fixtureTime))
    _ = try await take(s, cap(fixtureTime + 10_000), .init(mode: .new))
    let x = try await s.recordSnapshot(req(fixtureTime + 11_000, sheet: a.mealID))
    #expect(x.sheet?.showsUnsent == true && x.meal?.showsUnsent == false)
    #expect(x.refreshAtMs == fixtureTime + 18_000)
    let y = try await s.recordSnapshot(req(fixtureTime + 18_000, sheet: a.mealID))
    #expect(y.meal?.showsUnsent == true)
  }
  /// An unsent replacement has its own operation ID. Acknowledging it allows unused coordinates to be purged.
  @Test func unsentRemovalRekeysPlaceAndPrunesItsShopAfterAcknowledgment() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c, .init(selectedPlace: .newShop(id: rid(), name: "Shop")))
    let old: String? = try await s.read { db, owner in
      try String.fetchOne(
        db, sql: "SELECT op FROM outbox WHERE account_id = ? AND kind = 'place'", arguments: [owner]
      )
    }
    _ = try await s.removeItem(c.itemID, request: req(fixtureTime + 1))
    let bytes: Data? = try await s.read { db, owner in
      try Data.fetchOne(
        db, sql: "SELECT body FROM outbox WHERE account_id = ? AND kind = 'place'",
        arguments: [owner])
    }
    let replacement = try APICodec.decoder().decode(PlaceRecordBody.self, from: #require(bytes))
    #expect(replacement.op != old)
    #expect(replacement.saveId == nil && replacement.decision.decisionId == replacement.op)
    #expect(replacement.shop?.saveId != nil)
    try await s.writeReceiving { receiving in
      #expect(try Int.fetchOne(receiving.database, sql: "SELECT count(*) FROM shops") == 1)
      try receiving.database.execute(
        sql: "DELETE FROM outbox WHERE account_id = ? AND op = ?",
        arguments: [receiving.owner, replacement.op])
      try receiving.pruneUnusedPlaces()
      #expect(try Int.fetchOne(receiving.database, sql: "SELECT count(*) FROM shops") == 1)
      #expect(
        try Int.fetchOne(receiving.database, sql: "SELECT count(*) FROM place_decisions") == 1)
    }
  }

  /// An item may retry a definite download failure while still in preview.
  @Test func failedDownloadRetriesWhileUncertainSuccessDoesNot() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await s.protect(jpeg(), capture: c, intent: .init())
    let lib = Library(.allowed, fail: true)
    let roll = RecordCameraRoll(
      storage: s, installID: install, library: lib, nowMs: { fixtureTime })
    #expect(try await roll.add(photoID: c.photoID, intent: .download) == .failed(uncertain: false))
    await lib.set(.allowed, fail: false)
    #expect(try await roll.add(photoID: c.photoID, intent: .download) == .written(localID: "p2"))
    let another = try openStorage()
    _ = try await another.protect(jpeg(), capture: c, intent: .init())
    let ambiguous = UnidentifiedLibrary()
    let otherRoll = RecordCameraRoll(
      storage: another, installID: install, library: ambiguous, nowMs: { fixtureTime })
    #expect(
      try await otherRoll.add(photoID: c.photoID, intent: .download) == .failed(uncertain: true))
    #expect(
      try await otherRoll.add(photoID: c.photoID, intent: .download) == .failed(uncertain: true))
    let shown = try #require(
      try await another.recordSnapshot(
        req(fixtureTime, preview: .init(capture: c, newMealID: rid()))
      ).preview
    )
    _ = try await another.save(capture: c, shown: shown, atMs: fixtureTime)
    #expect(try await otherRoll.resume().isEmpty)
    #expect(await ambiguous.additions == 2)
  }

  /// A place picker uses its fixed search position even when the same query can match distant shops.
  @Test func shopCatalogFiltersByDistanceAndWorksWithoutReadingAgain() async throws {
    let s = try openStorage()
    let position = CapturePosition(
      point: .init(lat: 1, lon: 2, accuracyM: 5),
      measuredAtMs: nil, source: .photo, reduced: false)
    let c = try cap(fixtureTime, position: position)
    _ = try await take(s, c, .init(selectedPlace: .newShop(id: rid(), name: "Fixture Shop")))
    let far = CapturePosition(
      point: .init(lat: 5, lon: 10, accuracyM: 5),
      measuredAtMs: fixtureTime, source: .device, reduced: false)
    let farCatalog = try await s.previousShopCatalog(search: .camera(far))
    let nearCatalog = try await s.previousShopCatalog(search: .camera(position))
    #expect(farCatalog.offers(query: "Shop").shops.isEmpty)
    #expect(nearCatalog.offers(query: "Fixture Shop").exactMatch != nil)
    #expect(nearCatalog.offers(query: "Missing").shops.isEmpty)
  }

  /// Removing an item clears received bytes while retaining the journal sequence.
  @Test func removingItemPurgesItsInboxBody() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c)
    let body = try await saveBody(s, c)
    try await s.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id, seq, op, kind, raw, reason, applied)
          VALUES (?, 1, ?, 'save', ?, NULL, 1)
          """, arguments: [owner, body.op, try APICodec.encoder().encode(body)])
    }
    _ = try await s.removeItem(c.itemID, request: req(fixtureTime + 1))
    try await s.read { db, owner in
      let row = try #require(
        try Row.fetchOne(
          db, sql: "SELECT seq, raw FROM inbox WHERE account_id = ?", arguments: [owner]))
      #expect(row["seq"] as Int == 1)
      #expect((row["raw"] as Data?) == nil)
    }
  }

  /// Rejects both a now-full new meal and an existing meal that was removed after the preview.
  @Test func saveRejectsAChangedMembershipCount() async throws {
    let s = try openStorage()
    let c = try cap()
    let first = try await take(s, c)
    let next = try cap(fixtureTime + 1000)
    _ = try await s.protect(jpeg(), capture: next)
    let joining = try #require(
      try await s.recordSnapshot(
        req(fixtureTime + 1000, preview: .init(capture: next, newMealID: rid()))
      )
      .preview)
    let occupied = RecordSaveView(
      itemID: next.itemID, revision: joining.revision, mealID: first.mealID,
      action: .new, basis: .switchNew, count: 2, place: nil, shownDecisionID: nil,
      choice: .automatic)
    await #expect(throws: RecordStoreError.staleRevision) {
      try await s.save(capture: next, shown: occupied, atMs: fixtureTime + 1000)
    }
    _ = try await s.removeItem(c.itemID, request: req(fixtureTime + 1001))
    let vanished = RecordSaveView(
      itemID: next.itemID, revision: joining.revision, mealID: first.mealID,
      action: .add, basis: .switchJoin, count: 1, place: nil, shownDecisionID: nil,
      choice: .automatic)
    await #expect(throws: RecordStoreError.staleRevision) {
      try await s.save(capture: next, shown: vanished, atMs: fixtureTime + 1002)
    }
  }

  /// Choosing a new meal persists through replacing the photo and reloading the preview.
  @Test func retakePreservesTheExplicitNewMealAndHandChoice() async throws {
    let s = try openStorage()
    let first = try cap()
    _ = try await take(s, first)
    let c = try cap(fixtureTime + 1000)
    let draft = try await s.protect(
      jpeg(), capture: c, intent: .init(mode: .new, selectedPlace: .home))
    try await s.discard(capture: c, expectedRevision: draft.revision)
    let next = try cap(fixtureTime + 1001)
    _ = try await s.protectRetake(jpeg(), capture: next, previous: draft)
    let shown = try #require(
      try await s.recordSnapshot(
        req(fixtureTime + 1001, preview: .init(capture: next, newMealID: rid()))
      )
      .preview)
    #expect(shown.action == .new && shown.basis == .switchNew && shown.place == .home)
  }

  /// Saving a new place for an existing meal sets pending state on every member.
  @Test func savingSharedPlaceQueuesAllMembers() async throws {
    let s = try openStorage()
    let a = try cap()
    _ = try await take(s, a)
    let b = try cap(fixtureTime + 1)
    _ = try await take(s, b, .init(selectedPlace: .home))
    let keys = try await s.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT item_id FROM outbox_items JOIN outbox USING (account_id, op)
          WHERE account_id = ? AND kind = 'place'
          """, arguments: [owner])
    }
    #expect(Set(keys) == Set([a.itemID.recordKey, b.itemID.recordKey]))
  }

  /// A delayed automatic region cannot replace or duplicate a hand-selected meal place.
  @Test func lateRegionDoesNotQueueAnotherPlaceForAChosenMeal() async throws {
    let s = try openStorage()
    let c = try cap()
    _ = try await take(s, c, .init(selectedPlace: .home))
    let f = try #require(
      CaptureLocation(
        latitude: 1, longitude: 2, accuracy: 5, measuredAt: recordDate(fixtureTime + 1)))
    var window = FixWindow(capturedAt: recordDate(fixtureTime), recent: [])
    window.resume(at: recordDate(fixtureTime))
    window.offer(f, receivedAt: f.measuredAt)
    window.beginResolving(at: f.measuredAt)
    try await s.checkpointLocation(itemID: c.itemID, window: window)
    try await s.finishLocation(
      itemID: c.itemID, status: .located(f, await Resolver().region(f)), atMs: fixtureTime + 1)
    #expect(try await s.recordSnapshot(req(fixtureTime + 2)).meal?.place.selection == .home)
    #expect(
      try await s.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM outbox WHERE account_id = ? AND kind = 'place'",
          arguments: [owner])
      } == 1)
  }

  /// Bounds the batched account read and repeated in-memory filtering.
  @Test func r11LargeShops() async throws {
    let s = try openStorage()
    @Sendable func seed(_ meals: Range<Int>) async throws {
      try await s.write { db, o in
        for m in meals {
          let meal = try rid().recordKey
          let shop = try rid().recordKey
          let d = try rid().recordKey
          try db.execute(sql: "INSERT INTO meals VALUES (?,?)", arguments: [o, meal])
          try db.execute(
            sql: "INSERT INTO shops VALUES (?,?,?,?,?,NULL,1,2,5,?,'device',0)",
            arguments: [o, shop, "Shop \(m)", fixtureTime, d, fixtureTime])
          try db.execute(
            sql:
              "INSERT INTO place_decisions (account_id, decision_id, meal_id, kind, shop_id, origin, surface, selected_at, depth, local_order) VALUES (?,?,?,'shop',?,'user','preview',?,1,1)",
            arguments: [o, d, meal, shop, fixtureTime])
          for i in 0..<3 {
            let item = try rid().recordKey
            let save = try rid().recordKey
            let t = fixtureTime - Int64(m * 20_000_000 + i)
            try db.execute(
              sql:
                "INSERT INTO items VALUES (?,?,?,?,540,NULL,'capture',NULL,?,'camera','ios','1',478,?)",
              arguments: [o, item, save, t, t, install.recordKey])
            try db.execute(
              sql:
                """
                INSERT INTO memberships
                (account_id, item_id, op, meal_id, save_id, action, basis,
                  rule, day_key, shown_decision_id, choice, decided_at)
                VALUES (?,?,?,?,?,'add','automatic',2,NULL,NULL,'automatic',?)
                """,
              arguments: [o, item, save, meal, save, t])
          }
        }
      }
    }
    @Sendable func traced(_ expected: Int) async throws -> (
      count: Int, read: Duration, filter: Duration
    ) {
      try await s.writeReceiving { transaction in
        let db = transaction.database
        var calls = 0
        db.trace { event in
          if case .statement = event { calls += 1 }
        }
        defer { db.trace(options: []) }
        let start = ContinuousClock.now
        let catalog = try transaction.store.shopCatalog(db, search: .camera(nil))
        let read = start.duration(to: .now)
        let statementCount = calls
        let filters = ContinuousClock.now
        for _ in 0..<10 { #expect(catalog.offers(query: "Shop").shops.count == expected) }
        #expect(calls == statementCount)
        return (statementCount, read, filters.duration(to: .now))
      }
    }
    try await seed(0..<1)
    let small = try await traced(1)
    try await seed(1..<400)
    let large = try await traced(400)
    #expect(small.count == 3)
    #expect(large.count == small.count)
    print(
      "Shop catalog on Mac: \(small.count) and \(large.count) SQL statements, 400 meals: \(large.read); ten filters: \(large.filter)"
    )
  }
}
