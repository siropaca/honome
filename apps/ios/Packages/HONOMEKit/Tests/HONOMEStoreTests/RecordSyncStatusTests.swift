import Darwin
import Foundation
import GRDB
import HONOMEAPI
import Testing

@testable import HONOMEStore

struct RecordSyncStatusTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func clearingTheLastWaitLeavesExpiryIntact() async throws {
    let db = try openDatabase()
    let storage = db.recordStorage(ticket: ticket, build: .init(version: "1", number: 963))
    _ = try await take(storage, cap())
    let expiredAt = fixtureTime + 10
    try db.expire(expected: ticket, at: recordDate(expiredAt))
    #expect(try await storage.refreshSyncTiming(atMs: expiredAt).waitSince != nil)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1 WHERE account_id = ?;
          UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?
          """, arguments: [owner, owner])
    }
    let done = try await storage.refreshSyncTiming(atMs: expiredAt + 1)
    #expect(done.waitSince == nil)
    #expect(done.expiredAt == expiredAt)
  }

  @Test func receiptOrOriginalProgressMovesTheWaitOnlyWhileWorkRemains() async throws {
    let storage = try openStorage()
    _ = try await take(storage, cap())
    #expect(try await storage.refreshSyncTiming(atMs: fixtureTime + 1).waitSince == fixtureTime)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE outbox SET accepted_seq = 1 WHERE account_id = ?", arguments: [owner])
      try RecordStore.recordSyncProgress(db, owner: owner, atMs: fixtureTime + 20)
    }
    #expect(
      try await storage.refreshSyncTiming(atMs: fixtureTime + 30).waitSince == fixtureTime + 20)
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?", arguments: [owner])
      try RecordStore.recordSyncProgress(db, owner: owner, atMs: fixtureTime + 40)
    }
    #expect(try await storage.syncStatus().timing.waitSince == nil)
  }

  @Test func pendingCountsSeparateLiveItemsRemovedItemsAndDrafts() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1)
    let kept = try await take(storage, first).mealID
    let deleted = try await take(storage, second, .init(mode: .new)).mealID
    _ = try await storage.removeItem(second.itemID, request: req(fixtureTime + 2))
    _ = try await storage.protect(jpeg(), capture: cap(fixtureTime + 3))
    let before = try await storage.syncStatus()
    #expect(before.totalCount == 1 && before.unsyncedItemCount == 1)
    #expect(before.removedPendingCount == 1 && before.hasDraft)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1 WHERE account_id = ? AND meal_id = ?;
          UPDATE outbox SET accepted_seq = 2 WHERE account_id = ? AND meal_id = ? AND kind = 'remove'
          """, arguments: [owner, kept.recordKey, owner, deleted.recordKey])
    }
    let after = try await storage.syncStatus()
    #expect(after.unsyncedItemCount == 1 && after.removedPendingCount == 1)
    #expect(try await storage.recordSignOutSummary().unsentCount == 2)
  }

  @Test func deviceChangeNeedsBothCurrentChecksAndTheHighestKnownSequence() async throws {
    let storage = try openStorage()
    let epoch = UUID().recordKey
    _ = try await take(storage, cap())
    try await storage.acceptSyncHead(
      .init(owner: ticket.accountId, epoch: epoch, high: 0, needPhotoIds: [], more: false))
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1, receipt_epoch = ? WHERE account_id = ?;
          UPDATE local_photos SET needs_upload = 0 WHERE account_id = ?
          """, arguments: [epoch, owner, owner])
    }
    try await storage.finishSyncRead(through: 0, atMs: fixtureTime)
    let check = try await storage.beginSyncMissingPhotoCheck()
    try await storage.finishSyncMissingPhotoCheck(check, epoch: epoch)
    let stale = RecordSyncReadProgress(
      epoch: epoch, highestKnownSequence: 0, completedThrough: 0, missingCheckedThrough: 0)
    let ahead = RecordSyncReadProgress(
      epoch: epoch, highestKnownSequence: 2, completedThrough: 1, missingCheckedThrough: 1)
    let olderCheck = RecordSyncReadProgress(
      epoch: epoch, highestKnownSequence: 1, completedThrough: 1, missingCheckedThrough: 0)
    let finished = RecordSyncReadProgress(
      epoch: epoch, highestKnownSequence: 1, completedThrough: 1, missingCheckedThrough: 1)
    let before = try await storage.syncStatus()
    #expect(before.isUpToDate)
    #expect(!before.canRecommendDeviceChange(read: stale))
    try await storage.write { db, owner in
      try db.execute(
        sql: "UPDATE sync_state SET cursor = 1, anchor = ? WHERE account_id = ?",
        arguments: [try rid().recordKey, owner])
    }
    let after = try await storage.syncStatus()
    #expect(!after.canRecommendDeviceChange(read: ahead))
    #expect(!after.canRecommendDeviceChange(read: olderCheck))
    let nextCheck = try await storage.beginSyncMissingPhotoCheck()
    #expect(try await !storage.syncStatus().canRecommendDeviceChange(read: finished))
    try await storage.finishSyncMissingPhotoCheck(nextCheck, epoch: epoch)
    #expect(try await storage.syncStatus().canRecommendDeviceChange(read: finished))

    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE items SET install_id = (SELECT install_id FROM install WHERE id = 1)
          WHERE account_id = ?;
          UPDATE local_photos SET path = NULL, state = 'awaiting', first_upload = 'pending'
          WHERE account_id = ?
          """, arguments: [owner, owner])
    }
    let waiting = try await storage.syncStatus()
    #expect(waiting.otherPhonePhotoCount == 0)
    #expect(!waiting.canRecommendDeviceChange(read: finished))
  }

  @Test func unreadableAndQuietPhotoCountsUseOnlyConfirmedIdentities() async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1)
    _ = try await take(storage, first)
    _ = try await take(storage, second)
    let unknown = try rid()
    let extra = try rid()
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          UPDATE outbox SET accepted_seq = 1 WHERE account_id = ?;
          UPDATE local_photos SET path = NULL, needs_upload = 0, state = 'awaiting', first_upload = 'pending'
          WHERE account_id = ?;
          UPDATE local_photos SET first_upload = 'quiet' WHERE account_id = ? AND photo_id = ?
          """, arguments: [owner, owner, owner, first.photoID.recordKey])
      for (index, reason) in ["unknown_kind", "unknown_kind", "digest", "unknown_kind"].enumerated()
      {
        let op = try rid().recordKey
        let id = index < 2 ? unknown : extra
        let body = try JSONSerialization.data(withJSONObject: [
          "owner": index == 3 ? UUID().recordKey : owner, "op": op, "kind": "futureItem",
          "item": ["itemId": id.recordKey],
        ])
        try db.execute(
          sql: """
            INSERT INTO inbox(account_id, seq, op, kind, raw, digest, applied, reason)
            VALUES (?, ?, ?, 'futureItem', ?, ?, 0, ?)
            """, arguments: [owner, index + 1, op, body, OriginalPhoto.digest(body), reason])
      }
      let heldOp = try rid().recordKey
      let held = try JSONSerialization.data(withJSONObject: [
        "owner": owner, "op": heldOp, "kind": "futureItem", "itemId": unknown.recordKey,
      ])
      try db.execute(
        sql: """
          INSERT INTO retained_changes (account_id, op, kind, raw, digest, reason)
          VALUES (?, ?, 'futureItem', ?, ?, 'unknown_kind')
          """, arguments: [owner, heldOp, held, OriginalPhoto.digest(held)])
    }
    let status = try await storage.syncStatus()
    #expect(status.otherPhonePhotoCount == 2 && status.visibleOtherPhonePhotoCount == 1)
    #expect(status.unreadableItemCount == 1 && status.unsyncedItemCount == 0)
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO removed_items (account_id, item_id, op, removed_at) VALUES (?, ?, ?, ?)
          """, arguments: [owner, unknown.recordKey, try rid().recordKey, fixtureTime])
    }
    #expect(try await storage.syncStatus().unreadableItemCount == 0)
  }

  @Test func expiryUsesItsOwnElapsedTimeAndKeepsTheEarlierCaution() {
    let day: Int64 = 86_400_000
    let status = RecordSyncTiming(waitSince: fixtureTime - 10 * day, expiredAt: fixtureTime)
    #expect(status.isStalled(atMs: fixtureTime))
    let later = RecordSyncTiming(waitSince: fixtureTime - day, expiredAt: fixtureTime)
    #expect(!later.isStalled(atMs: fixtureTime + 2 * day - 1))
    #expect(later.isStalled(atMs: fixtureTime + 2 * day))
    let staggered = RecordSyncTiming(waitSince: fixtureTime - 2 * day - 1, expiredAt: fixtureTime)
    #expect(staggered.nextChange(after: fixtureTime) == fixtureTime + day - 1)
    #expect(status.elapsed(atMs: fixtureTime + 7 * day - 1) == .days(6))
    #expect(status.elapsed(atMs: fixtureTime + 7 * day) == .weeks(1))
    #expect(status.elapsed(atMs: fixtureTime + 60 * day) == .months(2))
    #expect(status.nextChange(after: fixtureTime + 59 * day) == fixtureTime + 60 * day)
  }

  @Test func syncStatusQueryPlanAndLatencyWithTenThousandItems() async throws {
    let database = try openDatabase()
    let build = RecordBuild(version: "1", number: 963)
    let storage = database.recordStorage(ticket: ticket, build: build)
    _ = try await take(storage, cap())
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          CREATE TEMP TABLE status_fixture (key TEXT PRIMARY KEY);
          INSERT INTO status_fixture
            WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i + 1 FROM n WHERE i < 9999)
            SELECT printf('01930100-0000-7000-8000-%012x', i) FROM n;
          INSERT INTO items
            SELECT i.account_id, f.key, f.key, i.at, i.offset_min, i.zone, i.clock_source,
              i.wall_time, i.saved_at, i.method, i.platform, i.app_version, i.build, i.install_id
            FROM items i CROSS JOIN status_fixture f WHERE i.account_id = :owner;
          INSERT INTO memberships
            (account_id, item_id, op, meal_id, save_id, action, basis,
              rule, day_key, shown_decision_id, choice, decided_at, counts_as_latest)
            SELECT m.account_id, f.key, f.key, m.meal_id, f.key, m.action, m.basis, m.rule,
              m.day_key, m.shown_decision_id, m.choice, m.decided_at, m.counts_as_latest
            FROM memberships m CROSS JOIN status_fixture f WHERE m.account_id = :owner;
          INSERT INTO photos
            SELECT p.account_id, f.key, p.at, p.offset_min, p.zone, p.clock_source,
              p.wall_time, p.sha256, p.byte_count, p.media_type, p.pixel_w, p.pixel_h, p.orientation
            FROM photos p CROSS JOIN status_fixture f WHERE p.account_id = :owner;
          INSERT INTO item_photos (account_id, item_id, photo_id, ordinal, save_id)
            SELECT :owner, key, key, 0, key FROM status_fixture;
          INSERT INTO local_photos (account_id, photo_id, needs_upload, last_use, state)
            SELECT :owner, key, 0, 0, 'evicted' FROM status_fixture;
          INSERT INTO outbox (account_id, op, kind, body, enqueued_at, next_at, attempts, build)
            SELECT :owner, key, 'edit', CAST('{}' AS BLOB), :time, :time, 0, 963 FROM status_fixture;
          INSERT INTO outbox_items SELECT :owner, key, key FROM status_fixture;
          """, arguments: ["owner": owner, "time": fixtureTime])
    }
    let plan = try await storage.read { db, owner in
      try [
        RecordStore.syncTotalCountSQL, RecordStore.syncWorkCountsSQL,
        RecordStore.syncOtherPhoneCountsSQL,
      ]
      .flatMap {
        try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \($0)", arguments: ["owner": owner])
          .map { $0["detail"] as String }
      }
    }
    print("Sync status SQL plan:\n\(plan.joined(separator: "\n"))")
    #expect(plan.contains { $0.contains("item_photos_by_photo") })
    #expect(plan.contains { $0.contains("outbox_by_meal") })
    let store = try database.records(ticket: ticket, build: build)
    for pending in [10_000, 20] {
      try await storage.write { db, owner in
        try db.execute(
          sql: """
            UPDATE outbox SET accepted_seq = 1 WHERE account_id = :owner
              AND op IN (SELECT key FROM status_fixture ORDER BY key LIMIT :receipts)
            """, arguments: ["owner": owner, "receipts": 10_000 - pending])
      }
      var wallTimes: [Double] = []
      var cpuTimes: [Double] = []
      for sample in 0..<25 {
        try await storage.write { db, owner in
          try db.execute(
            sql: """
              UPDATE outbox SET next_at = ? WHERE account_id = ?
                AND op = (SELECT max(key) FROM status_fixture)
              """, arguments: [fixtureTime + Int64(sample), owner])
        }
        let (value, wall, cpu) = try store.read { db, _ in
          let wallStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
          let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
          let value = try store.syncStatus(db)
          let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart
          return (value, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - wallStart, cpu)
        }
        wallTimes.append(Double(wall) / 1_000_000)
        cpuTimes.append(Double(cpu) / 1_000_000)
        #expect(value.totalCount == 10_000 && value.unsyncedItemCount == pending)
      }
      wallTimes.sort()
      cpuTimes.sort()
      print(
        """
        Sync status on 10,000 items, \(pending) pending:
        wall median \(wallTimes[12]) ms, p95 \(wallTimes[23]) ms
        CPU median \(cpuTimes[12]) ms, p95 \(cpuTimes[23]) ms
        """)
    }
  }
}
