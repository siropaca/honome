#if INTERNAL
  import CoreFoundation
  import CryptoKit
  import HONOMEDesign
  import HONOMEDomain
  import HONOMEStore
  import ImageIO
  import SQLite3
  import SwiftUI

  struct DaysBenchmark: View {
    @State private var state = Driver()

    var body: some View {
      Group {
        if let live = state.live {
          DaysNavigation(
            content: live.content, image: DaysExample.image, load: live.loader,
            appearanceSource: live, liveReview: live.review,
            viewportChanged: { viewport in
              live.setViewport(viewport)
              state.firstVisible = state.firstVisible || !viewport.visible.isEmpty
            },
            selected: { id, explicit in
              live.setReview(id.flatMap(UUID.init(uuidString:)), explicit: explicit)
            },
            command: state.command, reselected: state.reselected,
            benchmarkList: { [weak state] in state?.list = $0 }
          )
          .ignoresSafeArea()
        } else {
          PaperBackground().ignoresSafeArea()
        }
      }
      .overlay(alignment: .topTrailing) {
        Text(verbatim: state.report)
          .font(.system(.caption2, design: .monospaced))
          .padding(Tokens.Space.space2)
          .background(.paper)
          .accessibilityIdentifier("days.benchmark.report")
      }
      .task { await state.run() }
    }

    @MainActor @Observable
    fileprivate final class Driver {
      var live: DaysLive?
      @ObservationIgnored weak var list: DaysListController?
      var firstVisible = false
      var command: DaysNavigationCommand?
      var reselected = 0
      var report = "preparing"
      private var probe = MainLoopProbe()

      func run() async {
        do {
          let database = try await Task.detached(priority: .userInitiated) {
            try DaysBenchDatabase()
          }.value
          defer { database.cleanUp() }
          let live = DaysLive(
            band: RecordBandModel(
              storage: database.storage, thumbnails: RecordThumbnailCache(account: database.id)))
          probe.start()
          self.live = live
          let reader = Task { await live.run(worker: nil, active: true) }
          defer {
            reader.cancel()
            probe.stop()
          }
          try await waitUntil { firstVisible }
          var samples = [probe.sample("initial")]
          samples.append(
            try await measure("meal") {
              try await database.changeMeal()
              try await waitUntil { live.content.currentMeal?.placeKind == .home }
            })
          guard let meal = live.content.currentMeal, let mealID = UUID(uuidString: meal.id) else {
            throw BenchFailure.setup
          }
          command = DaysNavigationCommand(mealID: mealID.uuidString)
          try await waitUntil { live.review?.id == meal.id }
          samples.append(
            try await measure("feeling") {
              try await database.changeFeeling()
              try await waitUntil {
                live.review?.dishes.first(where: { $0.id == database.lastItem.uppercased() })?
                  .feeling == .like
              }
            })
          reselected += 1
          try await waitUntil { live.reviewID == nil }
          samples.append(
            try await measure("photo") {
              try await database.arrivePhoto()
              try await waitUntil {
                list?.sourceView(
                  mealID: meal.id, dishID: database.lastItem.uppercased(),
                  photoID: database.lastPhoto.uppercased()) != nil
              }
            })
          samples.append(
            try await measure("scroll") {
              for direction in [1.0, 1, 1, -1, -1, -1] {
                try await DaysBenchmark.move(duration: 0.28) { progress in
                  self.list?.benchmarkScroll(by: direction * 570 * progress)
                }
                try await DaysBenchmark.move(duration: 0.86, coasting: true) { progress in
                  self.list?.benchmarkScroll(by: direction * 690 * progress)
                }
                self.list?.benchmarkScrollStopped()
                try await Task.sleep(for: .milliseconds(180))
              }
            })
          samples.append(
            try await measure("month") {
              for step in 0..<60 {
                list?.benchmarkMonth(step)
                try await Task.sleep(for: .milliseconds(16))
              }
            })
          let data = try JSONEncoder().encode(samples)
          report = String(decoding: data, as: UTF8.self)
          FileHandle.standardOutput.write(Data("DAYS_BENCHMARK \(report)\n".utf8))
          reader.cancel()
          await reader.value
        } catch is CancellationError {
        } catch {
          let phase = report
          report = "benchmark failed (\(phase))"
          FileHandle.standardOutput.write(Data("DAYS_BENCHMARK_FAILED \(phase)\n".utf8))
        }
      }

      private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
          if condition() { return }
          try await Task.sleep(for: .milliseconds(20))
        }
        throw BenchFailure.setup
      }

      private func measure(
        _ name: String, _ work: () async throws -> Void
      ) async throws -> MainLoopProbe.Sample {
        report = name
        probe.start()
        try await work()
        try await Task.sleep(for: .milliseconds(250))
        return probe.sample(name)
      }
    }

    private static func move(duration: Double, coasting: Bool = false, step: (CGFloat) -> Void)
      async throws
    {
      let start = CACurrentMediaTime()
      var previous = 0.0
      while previous < 1 {
        try await Task.sleep(for: .milliseconds(8))
        let t = min(1, (CACurrentMediaTime() - start) / duration)
        let distance = coasting ? 1 - pow(1 - t, 3) : t
        let previousDistance = coasting ? 1 - pow(1 - previous, 3) : previous
        step(distance - previousDistance)
        previous = t
      }
    }
  }

  private enum BenchFailure: Error { case setup, sqlite }

  /// SQLite is isolated to a newly created temporary account and never opens the live database.
  nonisolated private struct DaysBenchDatabase: Sendable {
    let folder: URL
    let storage: RecordStorage
    let id: UUID
    private let owner: String
    private let now: Int64
    let lastItem = "10000000-0000-7000-8000-000000004e20"
    let lastPhoto = "20000000-0000-7000-8000-000000004e20"

    init() throws {
      folder = FileManager.default.temporaryDirectory.appending(
        path: "days-bench-" + UUID().uuidString)
      id = UUID()
      owner = id.uuidString.lowercased()
      now = Int64(Date.now.timeIntervalSince1970 * 1000)
      let ticket = SessionTicket(
        accountId: owner, sessionId: UUID().uuidString.lowercased(), generation: 1)
      let account = RememberedAccount(
        ticket: ticket, subject: "fixture", email: "", signedInAt: .now)
      let files = SQLiteAccountFiles(folder: folder)
      guard
        let database = try files.create(build: 1, at: .now, restoring: account)
          as? SQLiteAccountDatabase
      else { throw BenchFailure.setup }
      storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 1))
      try execute(
        """
        BEGIN IMMEDIATE;
        CREATE TEMP TABLE benchmark_rows AS
        WITH RECURSIVE n(value) AS (VALUES(0) UNION ALL SELECT value+1 FROM n WHERE value<19999)
        SELECT printf('00000000-0000-7000-8000-%012x', value/4+1) AS meal,
          printf('10000000-0000-7000-8000-%012x', value+1) AS item,
          printf('20000000-0000-7000-8000-%012x', value+1) AS photo,
          \(now) - (1666-value/12)*86400000 - (12-value%12)*60000 AS at FROM n;
        INSERT INTO meals SELECT DISTINCT '\(owner)', meal FROM benchmark_rows;
        INSERT INTO items SELECT '\(owner)', item, item, at, 540, NULL, 'device', NULL,
          at, 'camera', 'ios', '1', 1, 'fixture' FROM benchmark_rows;
        INSERT INTO photos SELECT '\(owner)', photo, at, 540, NULL, 'device', NULL,
          printf('%064d',0), 1, 'image/jpeg', 512, 512, 1 FROM benchmark_rows;
        INSERT INTO memberships
          (account_id, item_id, op, meal_id, save_id, action, basis,
            rule, day_key, shown_decision_id, choice, decided_at)
        SELECT '\(owner)', item, item, meal, item, 'new', 'automatic', 1,
          NULL, NULL, 'automatic', at FROM benchmark_rows;
        INSERT INTO item_photos SELECT '\(owner)', item, photo, 0, item FROM benchmark_rows;
        INSERT INTO sync_state (account_id, decoder_version, initial_done) VALUES ('\(owner)', 1, 1);
        DROP TABLE benchmark_rows;
        COMMIT;
        """)
      do {
        try seedPreviews()
      } catch {
        cleanUp()
        throw error
      }
    }

    private func seedPreviews() throws {
      let names = ["latte", "ramen", "tea", "toast", "fruit", "yogurt"]
      let files = FileManager.default
      let sources = try names.compactMap { name -> URL? in
        guard
          let bundled = Bundle.main.url(
            forResource: "days-" + name, withExtension: "jpg", subdirectory: "Film")
        else { return nil }
        let copy = folder.appending(path: name)
        try files.copyItem(at: bundled, to: copy)
        return copy
      }
      guard !sources.isEmpty else { throw BenchFailure.setup }
      let previews = folder.appending(path: "RecordPreviews").appending(path: owner)
      try files.createDirectory(at: previews, withIntermediateDirectories: true)
      for index in 1..<20_000 {
        let filename = String(format: "20000000-0000-7000-8000-%012x.jpg", index)
        try files.linkItem(
          at: sources[index % sources.count], to: previews.appending(path: filename))
      }
    }

    func cleanUp() {
      let files = FileManager.default
      try? files.removeItem(at: folder)
      try? files.removeItem(
        at: URL.cachesDirectory.appending(path: "RecordThumbnails").appending(path: owner))
    }

    func changeMeal() async throws {
      let snapshot = try await storage.recordSnapshot(
        .init(nowMs: now, offsetMinutes: 540, online: false))
      guard let meal = snapshot.meal else { throw BenchFailure.setup }
      _ = try await storage.changeMealPlace(shown: meal, place: .home, atMs: now)
    }

    func changeFeeling() async throws {
      guard let item = UUID(uuidString: lastItem) else { throw BenchFailure.setup }
      let round = try await storage.beginUnderPhotoFeeling(itemID: item, question: nil)
      try await storage.saveUnderPhotoFeelingAnswer(.like, in: round, atMs: now, offsetMinutes: 540)
      await storage.finishUnderPhotoFeeling(round, usage: nil)
    }

    func arrivePhoto() async throws {
      guard let id = UUID(uuidString: lastPhoto),
        let source = Bundle.main.url(
          forResource: "days-latte", withExtension: "jpg", subdirectory: "Film")
      else { throw BenchFailure.setup }
      let destination = try await storage.receivedOriginalURL(photoID: id)
      try await Task.detached {
        let bytes = try Data(contentsOf: source)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
          let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = fields[kCGImagePropertyPixelWidth] as? Int,
          let height = fields[kCGImagePropertyPixelHeight] as? Int
        else { throw BenchFailure.setup }
        let orientation = fields[kCGImagePropertyOrientation] as? Int ?? 1
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(
          at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: destination)
        let escaped = destination.path.replacingOccurrences(of: "'", with: "''")
        try execute(
          """
          BEGIN IMMEDIATE;
          UPDATE photos SET sha256='\(digest)', byte_count=\(bytes.count),
            pixel_w=\(width), pixel_h=\(height), orientation=\(orientation)
            WHERE photo_id='\(lastPhoto)';
          INSERT INTO local_photos(account_id,photo_id,path,hash_checked_at,needs_upload,last_use,state,publication_version)
            VALUES ('\(owner)','\(lastPhoto)','\(escaped)',\(now),0,\(now),'available',1);
          COMMIT;
          """)
      }.value
      guard try await storage.recordPreviewURL(photoID: id) != nil else { throw BenchFailure.setup }
    }

    private func execute(_ sql: String) throws {
      var handle: OpaquePointer?
      let result = sqlite3_open_v2(
        folder.appending(path: "honome.sqlite").path, &handle, SQLITE_OPEN_READWRITE, nil)
      defer { if let handle { sqlite3_close(handle) } }
      guard result == SQLITE_OK, let handle else { throw BenchFailure.sqlite }
      sqlite3_busy_timeout(handle, 3000)
      guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw BenchFailure.sqlite }
    }
  }

  @MainActor private final class MainLoopProbe {
    struct Sample: Codable {
      let phase: String
      let elapsedMs: Double
      let over16ms: Int
      let longestMs: Double
      let footprintMiB: Double
    }

    private var startObserver: CFRunLoopObserver?
    private var commitObserver: CFRunLoopObserver?
    private var turn: Double?
    private var started = 0.0
    private var count = 0
    private var longest = 0.0

    func start() {
      turn = nil
      count = 0
      longest = 0
      started = CACurrentMediaTime()
      if startObserver == nil {
        startObserver = CFRunLoopObserverCreateWithHandler(
          nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min
        ) { [weak self] _, _ in
          MainActor.assumeIsolated { self?.turn = CACurrentMediaTime() }
        }
        // Core Animation commits in beforeWaiting. Measure after its observer ran.
        commitObserver = CFRunLoopObserverCreateWithHandler(
          nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue,
          true, CFIndex.max
        ) { [weak self] _, _ in
          MainActor.assumeIsolated { self?.finishTurn() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), startObserver, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), commitObserver, .commonModes)
      }
    }

    func stop() {
      if let startObserver {
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), startObserver, .commonModes)
      }
      if let commitObserver {
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), commitObserver, .commonModes)
      }
      startObserver = nil
      commitObserver = nil
    }

    private func finishTurn() {
      guard let turn else { return }
      let duration = (CACurrentMediaTime() - turn) * 1000
      longest = max(longest, duration)
      if duration > 16 { count += Int(duration / 16) }
      self.turn = nil
    }

    func sample(_ phase: String) -> Sample {
      var info = task_vm_info_data_t()
      var size = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
      let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
        }
      }
      return .init(
        phase: phase, elapsedMs: (CACurrentMediaTime() - started) * 1000,
        over16ms: count, longestMs: longest,
        footprintMiB: result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0)
    }
  }

#endif
