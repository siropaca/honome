import CoreGraphics
import Foundation
import GRDB
import HONOMEAPI
import ImageIO
import Testing

@testable import HONOMEStore

@Suite(
  "Record sync performance", .serialized,
  .enabled(if: ProcessInfo.processInfo.environment["HONOME_SYNC_PERF"] == "1"))
struct RecordSyncPerformanceTests {
  typealias Fixture = RecordStorageTests
  /// Converts continuous elapsed time to milliseconds.
  static func ms(_ start: ContinuousClock.Instant) -> Int {
    let t = start.duration(to: .now).components
    return Int(Double(t.seconds) * 1000 + Double(t.attoseconds) / 1e15)
  }
  /// Builds the same numbered envelope used over HTTP.
  static func entry(_ seq: Int, _ op: String, _ kind: String, _ raw: Data)
    -> RecordsChangesResponseEntriesItem
  {
    .init(
      seq: seq, op: op, kind: kind, body: String(decoding: raw, as: UTF8.self),
      digest: OriginalPhoto.digest(raw))
  }
  /// Opens an authenticated fixture database.
  static func open(_ folder: URL) throws -> RecordStorage {
    let (_, database) = try Fixture.create(folder)
    return database.recordStorage(ticket: Fixture.ticket, build: .init(version: "1", number: 478))
  }
  /// Saves one item and returns its wire body.
  static func template() async throws -> SaveRecordBody {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let s = try open(folder)
    let capture = try Fixture.capture()
    _ = try await s.protect(Fixture.jpeg(), capture: capture)
    let shown = try #require(
      try await s.recordSnapshot(
        .init(
          nowMs: capture.atMs, offsetMinutes: 540, online: false,
          preview: .init(capture: capture, newMealID: Fixture.recordID()))
      ).preview)
    _ = try await s.save(capture: capture, shown: shown, atMs: capture.atMs)
    let raw = try await s.read { db, owner in
      try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE kind = 'save'")
    }
    return try APICodec.decoder().decode(SaveRecordBody.self, from: #require(raw))
  }
  /// Clones the save under fresh identifiers.
  static func clone(_ text: String, _ old: SaveRecordBody) throws -> (
    op: String, item: String, raw: Data
  ) {
    let op = try Fixture.recordID().recordKey
    let item = try Fixture.recordID().recordKey
    let photo = try Fixture.recordID().recordKey
    let meal = try Fixture.recordID().recordKey
    let raw = text.replacingOccurrences(of: old.op, with: op)
      .replacingOccurrences(of: old.item.itemId, with: item)
      .replacingOccurrences(of: old.photo.photoId, with: photo)
      .replacingOccurrences(of: old.membership.mealId, with: meal)
    return (op, item, Data(raw.utf8))
  }

  @Test
  /// Measures an outbound selection and deletion page with four thousand live items.
  func scale() async throws {
    let n = 4_000
    let template = try await Self.template()
    let text = String(decoding: try APICodec.encoder().encode(template), as: UTF8.self)
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let s = try Self.open(folder)
    let owner = Fixture.ticket.accountId
    let epoch = UUID().recordKey
    let made = try (0..<n).map { _ in try Self.clone(text, template) }
    try await s.acceptSyncHead(
      .init(owner: owner, epoch: epoch, high: n, needPhotoIds: [], more: false))
    let page = 250
    /// Populates the same server history before measuring its replay or removal.
    func receive(_ epoch: String, _ label: String) async throws {
      var worst = 0
      let all = ContinuousClock.now
      for start in stride(from: 0, to: n, by: page) {
        let end = min(start + page, n)
        let t = ContinuousClock.now
        try await s.receiveSyncPage(
          .init(
            owner: owner, epoch: epoch, high: n,
            entries: (start..<end).map { Self.entry($0 + 1, made[$0].op, "save", made[$0].raw) },
            more: end < n), through: n)
        worst = max(worst, Self.ms(t))
      }
      print("REVIEW scale n=\(n) \(label): total=\(Self.ms(all))ms worst page=\(worst)ms")
    }
    try await receive(epoch, "first receive")
    var t = ContinuousClock.now
    _ = try await s.syncDownloadCandidates()
    print("REVIEW scale n=\(n) download candidates: \(Self.ms(t))ms")
    t = .now
    let next = UUID().recordKey
    try await s.resetSync(epoch: next)
    print("REVIEW scale n=\(n) reset: \(Self.ms(t))ms")
    // Nothing survived on the server: every record becomes replay work.
    try await s.finishSyncRead(through: 0, atMs: 1_800_000_000_000)
    t = .now
    let batches = try await s.syncOutbound(atMs: 1_900_000_000_000, excluding: [])
    print("Record sync: outbound \(Self.ms(t)) ms, batches=\(batches.count)")
    #expect((1...2).contains(batches.count))
    let again = UUID().recordKey
    try await s.resetSync(epoch: again)
    try await receive(again, "receive after restore")
    // Removals
    let r = min(n, 250)
    let removals = try (0..<r).map { i in
      let op = try Fixture.recordID().recordKey
      let d = recordDate(1_800_000_000_000)
      return (
        op,
        try APICodec.encoder().encode(
          RemoveRecordBody(
            owner: owner, op: op, changedAt: d, itemId: made[i].item, removedAt: d, photoId: nil))
      )
    }
    t = .now
    try await s.receiveSyncPage(
      .init(
        owner: owner, epoch: again, high: n + r,
        entries: removals.enumerated().map { Self.entry(n + 1 + $0, $1.0, "remove", $1.1) },
        more: false), through: n + r)
    print("Record sync: \(r) removals \(Self.ms(t)) ms")
    #expect(try await s.syncPosition().cursor == n + r)
    #expect(try await s.syncStatus().removedItemIDs.count == r)
  }

  /// Every own original is decoded inside the storage lock when its save is received again.
  @Test func decodeWhileLocked() async throws {
    let folder = try Fixture.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let s = try Self.open(folder)
    let owner = Fixture.ticket.accountId
    var entries: [RecordsChangesResponseEntriesItem] = []
    let bytes = try Self.big()
    for i in 0..<10 {
      let at = 1_800_000_000_000 + Int64(i) * 20_000_000
      let capture = try CaptureContext(
        itemID: Fixture.recordID(), photoID: Fixture.recordID(), atMs: at, offsetMinutes: 540,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      _ = try await s.protect(bytes, capture: capture)
      let shown = try #require(
        try await s.recordSnapshot(
          .init(
            nowMs: at, offsetMinutes: 540, online: false,
            preview: .init(capture: capture, newMealID: Fixture.recordID()))
        ).preview)
      let op = try await s.save(capture: capture, shown: shown, atMs: at).recordKey
      let raw = try #require(
        try await s.read { db, _ in
          try Data.fetchOne(db, sql: "SELECT body FROM outbox WHERE op=?", arguments: [op])
        })
      entries.append(Self.entry(i + 1, op, "save", raw))
    }
    let e = UUID().recordKey
    try await s.acceptSyncHead(
      .init(owner: owner, epoch: e, high: 10, needPhotoIds: [], more: false))
    let t = ContinuousClock.now
    let request = Task {
      try await s.receiveSyncPage(
        .init(owner: owner, epoch: e, high: 10, entries: entries, more: false), through: 10)
    }
    try await Task.sleep(for: .milliseconds(5))
    let w = ContinuousClock.now
    try await s.requireCaptureSpace()
    let waited = Self.ms(w)
    print("Record sync: capture waited \(waited) ms (10 originals of \(bytes.count) bytes)")
    #expect(waited < 250)
    try await request.value
    print("Record sync: original verification page \(Self.ms(t)) ms")
  }

  /// Produces a deterministic twelve-megapixel HEIC fixture.
  static func big() throws -> Data {
    let w = 4032
    let h = 3024
    var pixels = [UInt8](repeating: 255, count: w * h * 4)
    var x: UInt32 = 7
    for i in stride(from: 0, to: pixels.count, by: 4) {
      x = x &* 1_664_525 &+ 1_013_904_223
      pixels[i] = UInt8((i / 4 % w) * 255 / w)
      pixels[i + 1] = UInt8((i / 4 / w) * 255 / h)
      pixels[i + 2] = UInt8(x >> 28)
    }
    return try pixels.withUnsafeMutableBytes { p in
      let c = CGContext(
        data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
      let out = NSMutableData()
      let d = CGImageDestinationCreateWithData(out, "public.heic" as CFString, 1, nil)!
      CGImageDestinationAddImage(d, c.makeImage()!, nil)
      try #require(CGImageDestinationFinalize(d))
      return out as Data
    }
  }
}
