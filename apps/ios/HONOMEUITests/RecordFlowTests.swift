import HONOMEAccount
import HONOMECamera
import HONOMEDomain
import HONOMELocation
@_spi(RecordTests) import HONOMEStore
import Synchronization
import XCTest

/// Exercises the shipping record coordinator against disposable storage without a screen.
@MainActor
final class RecordFlowTests: XCTestCase {
  /// Maps usable path interfaces and leaves a path with no reported interface unclassified.
  func testRecordNetworkInterfaceMapping() {
    XCTAssertEqual(RecordReachability.interface(for: [.wifi, .wifi]), .wifi)
    XCTAssertEqual(RecordReachability.interface(for: [.cellular]), .cellular)
    XCTAssertEqual(RecordReachability.interface(for: [.wiredEthernet]), .wiredEthernet)
    XCTAssertEqual(RecordReachability.interface(for: [.other]), .other)
    XCTAssertEqual(RecordReachability.interface(for: [.loopback]), .other)
    XCTAssertNil(RecordReachability.interface(for: []))
    XCTAssertNil(RecordReachability.interface(for: [.wifi, .cellular]))
  }

  /// An offline report never forwards the interface embedded in a previously usable path.
  func testRecordNetworkStateOmitsUnusableInterface() {
    let reachability = RecordReachability()
    reachability.update(online: true, interface: .wifi)
    XCTAssertEqual(reachability.value.interface, .wifi)
    reachability.update(online: true, interface: nil)
    XCTAssertTrue(reachability.value.online)
    XCTAssertNil(reachability.value.interface)
    reachability.update(online: false, interface: .wifi)
    XCTAssertFalse(reachability.value.online)
    XCTAssertNil(reachability.value.interface)
  }

  func testFailedDamageAcknowledgementWaitsForANewForegroundEntry() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    let capture = try await take(camera, in: flow)
    let storage = flow.band.storage
    let original = try await storage.originalURL(for: capture)
    try FileManager.default.removeItem(at: original)
    try await storage.write { db, _ in
      try db.execute(
        sql: """
          CREATE TRIGGER fail_notice_write BEFORE UPDATE OF notified_at ON drafts
          BEGIN SELECT RAISE(ABORT, 'test'); END
          """)
    }

    let windows = RecordWindowFlows()
    windows.attach(flow)
    flow.setScene(.active)
    windows.update(flow, foreground: true, photos: [])
    _ = try await windows.recoverDrafts(in: storage, for: flow.band)
    windows.claimDamagedPhoto(for: flow)
    XCTAssertEqual(windows.damagedPhoto(for: flow), capture.photoID)

    await windows.acknowledgeDamagedPhoto(capture.photoID, for: flow)
    windows.claimDamagedPhoto(for: flow)
    XCTAssertNil(windows.damagedPhoto(for: flow))
    let pending = try await storage.unnotifiedDamagedDraftPhotos([capture.photoID])
    XCTAssertEqual(pending, [capture.photoID])

    try await storage.write { db, _ in try db.execute(sql: "DROP TRIGGER fail_notice_write") }
    windows.update(flow, foreground: false, photos: [])
    windows.update(flow, foreground: true, photos: [])
    windows.claimDamagedPhoto(for: flow)
    XCTAssertEqual(windows.damagedPhoto(for: flow), capture.photoID)
    await windows.acknowledgeDamagedPhoto(capture.photoID, for: flow)
    let remaining = try await storage.unnotifiedDamagedDraftPhotos([capture.photoID])
    XCTAssertTrue(remaining.isEmpty)
  }

  func testBackgroundWindowReleasesDraftRecoveryButKeepsItsCard() async throws {
    let windows = RecordWindowFlows()
    let first = try fixture()
    let second = try fixture()
    for flow in [first, second] {
      windows.attach(flow)
      windows.update(flow, foreground: true, photos: [])
    }
    XCTAssertTrue(windows.claimDraftRecovery(in: first))
    let item = UUID()
    let claimed = await windows.claimCard(item, for: first, handOff: false)
    XCTAssertTrue(claimed)
    windows.update(first, foreground: false, photos: [])
    XCTAssertTrue(windows.claimDraftRecovery(in: second))
    let duplicate = await windows.claimCard(item, for: second, handOff: false)
    XCTAssertFalse(duplicate)
  }

  func testWritingSlotStaysOwnedWhileItsWindowIsInTheBackground() throws {
    let windows = RecordWindowFlows()
    let first = try fixture()
    let second = try fixture()
    for flow in [first, second] {
      windows.attach(flow)
      windows.update(flow, foreground: true, photos: [])
    }
    XCTAssertEqual(windows.claimWrite(in: first), .acquired)
    windows.update(first, foreground: false, photos: [])
    XCTAssertEqual(windows.claimWrite(in: second), .editingElsewhere)
    XCTAssertFalse(windows.canRestoreEditing(in: second))
    windows.releaseWrite(in: first)
    XCTAssertEqual(windows.claimWrite(in: second), .acquired)
  }

  func testWritingCommitsOnlyLatestInputAndLeavesNoRecoverableDraft() async throws {
    let flow = try fixture()
    await flow.recover()
    let storage = flow.band.storage
    let opened = try await storage.openWriteDraft()
    let at = RecordClock.milliseconds()
    let session = RecordWriteSession(
      storage: storage,
      payload: .init(
        openedAt: at, offsetMinutes: 0, entry: .plus(currentMeal: nil), mealChoice: .new),
      revision: opened.revision)
    session.change { $0.items[0].name = "To" }
    session.change { $0.items[0].name = "Toast" }

    let result = try await session.complete(atMs: at + 1, usage: nil)
    let item = try await storage.itemEditContext(result.itemID)
    XCTAssertEqual(item.fields.name.value, "Toast")
    XCTAssertTrue(result.bandChanged)
    let recovery = try await storage.recordDraftRecoveryOrder()
    XCTAssertTrue(recovery.isEmpty)
  }

  func testWritingDiscardDrainsQueuedInputAndCancelsLocation() async throws {
    let flow = try fixture()
    await flow.recover()
    let storage = flow.band.storage
    let opened = try await storage.openWriteDraft()
    let at = RecordClock.milliseconds()
    let item = try await storage.beginWriteDraftLocation(
      openedAt: at, expectedRevision: opened.revision)
    let session = RecordWriteSession(
      storage: storage,
      payload: .init(
        openedAt: at, offsetMinutes: 0, entry: .plus(currentMeal: nil), mealChoice: .new,
        measurementItemID: item),
      revision: opened.revision)
    session.change { $0.items[0].name = "Soup" }
    session.change { $0.items[0].name = "Miso soup" }
    try await session.discard()
    let reopened = try await storage.openWriteDraft()
    let jobs = try await storage.locationJobs(atMs: at)
    XCTAssertNil(reopened.draft)
    XCTAssertFalse(jobs.contains { $0.itemID == item })
    let next = try await storage.beginWriteDraftLocation(
      openedAt: at + 1, expectedRevision: reopened.revision)
    XCTAssertNotEqual(next, item)
  }

  func testWritingMealSnapshotKeepsTheTargetWhenItBecomesEarlier() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    let capture = try await take(camera, in: flow)
    try await keep(flow)
    let storage = flow.band.storage
    let active = try await storage.writeMealContext(
      atMs: capture.atMs + 1, offsetMinutes: capture.offsetMinutes ?? 0, mealID: nil)
    let start = try XCTUnwrap(active)
    XCTAssertTrue(start.snapshot.wasCurrent)
    XCTAssertEqual(start.snapshot.startedAt, capture.atMs)
    XCTAssertEqual(start.join.count, 2)

    let later = capture.atMs + 4 * 60 * 60 * 1_000
    let old = try await storage.writeMealContext(
      atMs: later, offsetMinutes: capture.offsetMinutes ?? 0, mealID: start.snapshot.mealID)
    let untargeted = try await storage.writeMealContext(
      atMs: later, offsetMinutes: capture.offsetMinutes ?? 0, mealID: nil)
    XCTAssertEqual(old?.snapshot.mealID, start.snapshot.mealID)
    XCTAssertEqual(old?.join.earlier, true)
    XCTAssertNil(untargeted)
  }

  func testRenamingDeclinedItemKeepsItsAnswer() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    let item = try await take(camera, in: flow).itemID
    try await keep(flow)
    let storage = flow.band.storage
    let at = RecordClock.milliseconds()
    let context = try await storage.itemEditContext(item)
    var answer = RecordEditDraftPayload(start: context)
    answer.setFeelingAnswer(.declined, answeredAt: at)
    let offset = TimeZone.current.secondsFromGMT() / 60
    let revision = try await storage.itemEditDraftRevision(item)
    _ = try await storage.completeItemEdit(
      answer, expectedRevision: revision, unnamedLabel: "", atMs: at, offsetMinutes: offset)
    let fresh = try await storage.itemEditContext(item)
    let nextRevision = try await storage.itemEditDraftRevision(item)
    let session = RecordDishSession(
      storage: storage, payload: .init(start: fresh), revision: nextRevision)
    var renamed = session.latest
    renamed.name = "renamed fixture"
    XCTAssertEqual(session.payload(renamed).feelingAnswer, .declined)
    let persisted = await session.persist(renamed)
    XCTAssertTrue(persisted)
    let draft = try await storage.itemEditDraft(item)
    let stored = try XCTUnwrap(draft)
    XCTAssertEqual(stored.payload.feelingAnswer, .declined)
    let restored = RecordDishSession(
      storage: storage, payload: stored.payload, revision: stored.revision)
    let result = try await restored.complete(
      restored.latest, at: at + 1, offset: offset, usage: nil)
    XCTAssertEqual(result, .saved)
    let after = try await storage.itemEditContext(item)
    XCTAssertEqual(after.fields.feeling.answer, .declined)
    XCTAssertEqual(after.fields.feeling.answeredAt, at)
    XCTAssertEqual(after.fields.name.value, "renamed fixture")
  }

  func testFinishedCardCannotRecreateItsDraft() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    let item = try await take(camera, in: flow).itemID
    try await keep(flow)
    let storage = flow.band.storage
    for save in [false, true] {
      let payload = RecordEditDraftPayload(start: try await storage.itemEditContext(item))
      let revision = try await storage.itemEditDraftRevision(item)
      let session = RecordDishSession(
        storage: storage, payload: payload, revision: revision)
      let draft = DishCardDraft(name: "fixture")
      let written = await session.persist(draft)
      XCTAssertTrue(written)
      if save {
        _ = try await session.complete(draft, at: RecordClock.milliseconds(), offset: 0, usage: nil)
      } else {
        try await session.discard()
      }
      let persisted = await session.persist(draft)
      XCTAssertTrue(persisted)
      let remaining = try await storage.itemEditDraft(item)
      XCTAssertNil(remaining)
    }
  }

  func testV2UpgradeKeepsAnOriginalAndAnEligibleSave() async throws {
    let id = UUID().uuidString.lowercased()
    let folder = URL.temporaryDirectory.appending(path: id)
    defer { try? FileManager.default.removeItem(at: folder) }
    let files = SQLiteAccountFiles(folder: folder)
    let ticket = SessionTicket(accountId: id, sessionId: id, generation: 1)
    let account = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "test@example.invalid", signedInAt: .now)
    let now = RecordClock.milliseconds()
    let photo = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40))
      .jpegData(withCompressionQuality: 0.9) { _ in }
    try await files.createV2RecordFixture(account: account, atMs: now, photo: photo)
    guard case .ready(let opened) = try files.openExisting(),
      let database = opened as? SQLiteAccountDatabase
    else { return XCTFail("The migrated database must open") }
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 2))
    let snapshot = try await storage.recordSnapshot(
      .init(nowMs: now + 1, offsetMinutes: 0, online: true))
    let item = try XCTUnwrap(snapshot.meal?.items.first)
    let photoID = try XCTUnwrap(item.photoID)
    let original = try await storage.recordPhotoURL(itemID: item.id, photoID: photoID)
    XCTAssertEqual(try Data(contentsOf: XCTUnwrap(original)), photo)
    let position = try await storage.syncPosition()
    XCTAssertEqual(position.cursor, 1)
    XCTAssertTrue(position.initialDone)
    let status = try await storage.syncStatus()
    XCTAssertEqual(status.unsentCount, 1)
    let outbound = try await storage.syncOutbound(atMs: now + 1, excluding: [])
    XCTAssertFalse(outbound.isEmpty)
    let context = try await storage.itemEditContext(item.id)
    let session = RecordDishSession(
      storage: storage, payload: .init(start: context), revision: 0)
    let result = try await session.complete(
      .init(name: "migrated"), at: now + 1, offset: 0, usage: nil)
    XCTAssertEqual(result, .saved)
  }

  /// Logout must retain the failing recorder regardless of its registration order.
  func testTwoWindowsRejectLogoutFromEitherFailedRecorder() async throws {
    for index in 0...1 {
      let windows = RecordWindowFlows()
      let recorders = try (0...1).map { slot in
        try fixture { operation in
          if slot == index, operation == .protect { throw RecordStoreError.unavailable }
        }
      }
      for flow in recorders { windows.attach(flow) }
      let camera = try await open(recorders[index])
      camera.take()
      await until { camera.phase == .protectionFailed }
      windows.pauseNewCaptures()
      let failures = await windows.prepare(retryUnwritten: true)
      XCTAssertEqual(failures.map(ObjectIdentifier.init), [ObjectIdentifier(recorders[index])])
      await windows.resume(failures: failures)
      XCTAssertTrue(recorders[index].showingCamera)
      XCTAssertTrue(recorders[index].camera === camera)
      XCTAssertEqual(camera.phase, .protectionFailed)
    }
  }

  /// An expired session waits for a decision in either window and retains a closed in-flight photo.
  func testTwoWindowsWaitForCaptureAndClosingWindow() async throws {
    for index in 0...1 {
      let gate = WriteGate()
      let windows = RecordWindowFlows()
      let recorders = try (0...1).map { slot in
        try fixture { operation in
          if slot == index, operation == .protect {
            await gate.wait()
            throw RecordStoreError.unavailable
          }
        }
      }
      for flow in recorders { windows.attach(flow) }
      let camera = try await open(recorders[index])
      camera.take()
      await until { gate.continuation != nil }
      windows.update(recorders[index], foreground: true, photos: [])
      windows.pauseNewCaptures()
      XCTAssertTrue(windows.awaitsCaptureDecision)
      windows.update(recorders[index], foreground: false, photos: [])
      XCTAssertFalse(windows.awaitsCaptureDecision)
      windows.update(recorders[1 - index], foreground: true, photos: [])
      windows.detach(recorders[index])
      XCTAssertFalse(windows.awaitsCaptureDecision)
      gate.continuation?.resume()
      let failures = await windows.prepare(retryUnwritten: false)
      XCTAssertEqual(failures.map(ObjectIdentifier.init), [ObjectIdentifier(recorders[index])])
      await windows.resume(failures: failures)
      XCTAssertTrue(windows.rescue(for: recorders[1 - index]) === recorders[index])
      XCTAssertEqual(camera.phase, .protectionFailed)
    }
  }

  /// A closed window whose exposure is durable leaves the registry without losing its draft.
  func testClosedWindowReleasesRecorderAfterProtection() async throws {
    let gate = WriteGate()
    let windows = RecordWindowFlows()
    let flow = try fixture { operation in
      if operation == .protect { await gate.wait() }
    }
    windows.attach(flow)
    let camera = try await open(flow)
    camera.take()
    await until { gate.continuation != nil }
    windows.detach(flow)
    XCTAssertTrue(windows.hasFlows)
    gate.continuation?.resume()
    await until { !windows.hasFlows }
    let summary = try await flow.band.storage.recordSignOutSummary()
    XCTAssertTrue(summary.hasDraft)
    XCTAssertNil(flow.camera)
  }

  /// The surviving window can reopen a draft that became durable while the other closed.
  func testSurvivingWindowCanResumeParkedPhoto() async throws {
    let gate = WriteGate()
    let windows = RecordWindowFlows()
    let first = try fixture { operation in
      if operation == .protect { await gate.wait() }
    }
    let second = RecordFlow(
      band: .init(storage: first.band.storage), locationDriver: LocationFixture(),
      recoverDrafts: { [] })
    windows.attach(first)
    windows.attach(second)
    second.setScene(.active)
    await second.recover()
    let camera = try await open(first)
    camera.take()
    await until { gate.continuation != nil }
    windows.detach(first)
    gate.continuation?.resume()
    let failures = await windows.prepare(retryUnwritten: false)
    XCTAssertTrue(failures.isEmpty)
    await windows.resume()
    await second.openCamera()
    XCTAssertNotNil(second.draft)
  }

  /// Resuming the account while a closed recorder writes leaves its draft available to another window.
  func testResumingAccountDoesNotInterruptClosedWindowHandoff() async throws {
    let gate = WriteGate()
    let windows = RecordWindowFlows()
    let closed = try fixture { operation in
      if operation == .protect { await gate.wait() }
    }
    let survivor = RecordFlow(
      band: .init(storage: closed.band.storage), locationDriver: LocationFixture(),
      recoverDrafts: { [] })
    windows.attach(closed)
    windows.attach(survivor)
    windows.update(survivor, foreground: true, photos: [])
    survivor.setScene(.active)
    let camera = try await open(closed)
    camera.take()
    await until { gate.continuation != nil }

    windows.detach(closed)
    await until { closed.camera == nil }
    await windows.resume()
    gate.continuation?.resume()

    await until { closed.tracker == nil }
    await survivor.openCamera()
    XCTAssertNotNil(survivor.draft)
  }

  /// Recovery must not replace a draft handed off while the disk read is suspended.
  func testRecoveryKeepsHandoffWrittenDuringDiskRead() async throws {
    let recovery = WriteGate()
    let protection = WriteGate()
    let windows = RecordWindowFlows()
    let first = try fixture { operation in
      if operation == .protect { await protection.wait() }
    }
    let second = RecordFlow(
      band: .init(storage: first.band.storage), locationDriver: LocationFixture(),
      recoverDrafts: {
        await recovery.wait()
        return []
      })
    windows.attach(first)
    windows.attach(second)
    second.setScene(.active)
    let task = Task { await second.recover() }
    await until { recovery.continuation != nil }
    let camera = try await open(first)
    camera.take()
    await until { protection.continuation != nil }
    windows.detach(first)
    protection.continuation?.resume()
    await until { first.tracker == nil }
    recovery.continuation?.resume()
    await task.value
    if !second.showingCamera { await second.openCamera() }
    XCTAssertNotNil(second.draft)
  }

  /// A failed location-job read leaves the already delivered draft available on the next add.
  func testRecoveryRetriesLocationReadWithoutLosingTheDraft() async throws {
    let windows = RecordWindowFlows()
    let first = try fixture()
    let camera = try await open(first)
    let capture = try await take(camera, in: first)
    let storage = first.band.storage
    var reads = 0
    let band = RecordBandModel(storage: storage)
    let restarted = RecordFlow(
      band: band, locationDriver: LocationFixture(),
      recoverDrafts: { try await windows.recoverDrafts(in: storage, for: band) },
      before: { operation in
        if operation == .resumeLocation {
          reads += 1
          if reads == 1 { throw RecordStoreError.unavailable }
        }
      })
    windows.attach(restarted)
    windows.update(restarted, foreground: true, photos: [])
    restarted.setScene(.active)
    await restarted.recover()
    XCTAssertFalse(restarted.recoveryReady)
    XCTAssertFalse(restarted.syncRecoveryReady)
    await restarted.openCamera()
    XCTAssertEqual(reads, 2)
    XCTAssertTrue(restarted.syncRecoveryReady)
    XCTAssertEqual(restarted.draft?.capture.context, capture)
  }

  func testCameraAndWriterClaimsExcludeEachOtherDuringPreparation() async throws {
    let source = try fixture()
    let capture = try await take(open(source), in: source)
    let gate = WriteGate()
    gate.enabled = false
    let flow = RecordFlow(
      band: .init(storage: source.band.storage), locationDriver: LocationFixture(),
      before: { operation in
        if operation == .reopen, gate.enabled { await gate.wait() }
      })
    let windows = RecordWindowFlows()
    windows.attach(flow)
    flow.setScene(.active)
    windows.update(flow, foreground: true, photos: [])

    XCTAssertEqual(windows.claimWrite(in: flow), .acquired)
    await flow.openCamera()
    XCTAssertFalse(flow.showingCamera)
    windows.releaseWrite(in: flow)
    guard !flow.showingCamera else { return }

    gate.enabled = true
    let opening = Task { await flow.openCamera() }
    await until { gate.continuation != nil }
    XCTAssertEqual(windows.claimWrite(in: flow), .unavailable)
    gate.continuation?.resume()
    await opening.value
    XCTAssertEqual(flow.draft?.capture.context.itemID, capture.itemID)
    XCTAssertTrue(flow.showingCamera)
  }

  /// A returning foreground task can join a load just as the inactive window's claim is refused.
  func testForegroundRecoveryRetriesRefusedDraftClaim() async throws {
    let source = try fixture()
    let capture = try await take(open(source), in: source)
    let storage = source.band.storage
    let windows = RecordWindowFlows()
    let band = RecordBandModel(storage: storage)
    weak var recorder: RecordFlow?
    var foregroundTask: Task<Void, Never>?
    var reads = 0
    let flow = RecordFlow(
      band: band, locationDriver: LocationFixture(),
      recoverDrafts: {
        do {
          return try await windows.recoverDrafts(in: storage, for: band)
        } catch {
          if foregroundTask == nil {
            recorder?.setScene(.active)
            foregroundTask = Task { await recorder?.recover() }
            await Task.yield()
          }
          throw error
        }
      },
      before: { operation in
        if operation == .recover {
          reads += 1
          if reads == 1 { recorder?.setScene(.inactive) }
        }
      })
    recorder = flow
    windows.attach(flow)
    windows.update(flow, foreground: true, photos: [])
    flow.setScene(.active)

    await flow.recover()
    await foregroundTask?.value

    XCTAssertEqual(reads, 2)
    XCTAssertTrue(flow.syncRecoveryReady)
    XCTAssertEqual(flow.draft?.capture.context.itemID, capture.itemID)
  }

  /// Two refused reads leave the window available for a later recovery event.
  func testForegroundRecoveryStopsAfterSecondRefusal() async throws {
    var reads = 0
    let flow = try fixture { operation in
      if operation == .recover {
        reads += 1
        if reads <= 2 { throw CancellationError() }
      }
    }
    flow.setScene(.active)
    await flow.recover()
    XCTAssertEqual(reads, 2)
    XCTAssertFalse(flow.syncRecoveryReady)
    XCTAssertFalse(flow.showingCamera)
  }

  /// Foreground recovery can retry both the shared load and an interrupted original read.
  func testInactiveDuringRecoveryRetriesOnActivation() async throws {
    for suspended in [RecordFlow.Operation.resumeLocation, .reopen] {
      let source = try fixture()
      let capture = try await take(open(source), in: source)
      let gate = WriteGate()
      var loads = 0
      var interrupted = false
      let flow = RecordFlow(
        band: .init(storage: source.band.storage), locationDriver: LocationFixture(),
        before: { operation in
          if operation == .recover { loads += 1 }
          if operation == suspended, !interrupted {
            interrupted = true
            await gate.wait()
            try Task.checkCancellation()
          }
        })
      flow.setScene(.active)
      let first = Task { await flow.recover() }
      await until { gate.continuation != nil }
      flow.setScene(.inactive)
      first.cancel()
      XCTAssertFalse(flow.showingCamera)
      if suspended == .resumeLocation {
        // Loading finishes while the scene is inactive.
        gate.continuation?.resume()
        await first.value
        XCTAssertFalse(flow.showingCamera)
        XCTAssertFalse(flow.recoveryReady)
        XCTAssertFalse(flow.syncRecoveryReady)
        flow.setScene(.active)
        await flow.recover()
      } else {
        // The new task can arrive while the previous one is still leaving the editing slot.
        flow.setScene(.active)
        let resumed = Task { await flow.recover() }
        await Task.yield()
        gate.continuation?.resume()
        await first.value
        await resumed.value
      }

      XCTAssertEqual(loads, 1, "\(suspended)")
      XCTAssertTrue(flow.recoveryReady, "\(suspended)")
      XCTAssertTrue(flow.syncRecoveryReady, "\(suspended)")
      XCTAssertTrue(flow.showingCamera, "\(suspended)")
      XCTAssertEqual(flow.draft?.capture.context.itemID, capture.itemID, "\(suspended)")
      flow.closeFinder()
      flow.cameraDismissed()
      flow.setScene(.inactive)
      flow.setScene(.active)
      await flow.recover()
      XCTAssertFalse(flow.showingCamera, "\(suspended)")
    }
  }

  /// A draft that cannot return its editing slot never blocks synchronization of saved records.
  func testFailedDraftParkingAllowsSyncAndKeepsPresentationPending() async throws {
    let source = try fixture()
    let capture = try await take(open(source), in: source)
    var reopenFailures = 0
    var parkingFailures = 0
    let flow = RecordFlow(
      band: .init(storage: source.band.storage), locationDriver: LocationFixture(),
      before: { operation in
        if operation == .reopen, reopenFailures < 2 {
          reopenFailures += 1
          throw RecordStoreError.unavailable
        }
        if operation == .parkRecovery, parkingFailures < 2 {
          parkingFailures += 1
          throw RecordStoreError.unavailable
        }
      })
    flow.setScene(.active)
    for attempt in 1...2 {
      await flow.recover()
      XCTAssertEqual(reopenFailures, attempt)
      XCTAssertEqual(parkingFailures, attempt)
      XCTAssertTrue(flow.syncRecoveryReady)
      XCTAssertFalse(flow.recoveryReady)
      XCTAssertFalse(flow.showingCamera)
    }
    await flow.recover()
    XCTAssertEqual(flow.draft?.capture.context.itemID, capture.itemID)
  }

  /// A closed preview gets no second automatic presentation, including after a manual opening.
  func testManuallyOpenedDraftDoesNotReturnOnActivation() async throws {
    let source = try fixture()
    let capture = try await take(open(source), in: source)
    let flow = RecordFlow(
      band: .init(storage: source.band.storage), locationDriver: LocationFixture())
    flow.setScene(.active)
    await flow.openCamera()
    XCTAssertEqual(flow.draft?.capture.context.itemID, capture.itemID)
    flow.closeFinder()
    flow.cameraDismissed()
    let prepared = await flow.prepareForReplacement()
    XCTAssertTrue(prepared)
    flow.cancelReplacement()
    flow.setScene(.inactive)
    flow.setScene(.active)
    await flow.recover()
    XCTAssertFalse(flow.showingCamera)
  }

  /// A host becoming active during a loan retries its own launch recovery after the loan is dismissed.
  func testLoanEndingAllowsHostRecovery() async throws {
    let windows = RecordWindowFlows()
    let source = try fixture()
    let capture = try await take(open(source), in: source)
    let host = RecordFlow(
      band: .init(storage: source.band.storage), locationDriver: LocationFixture())
    var failProtection = true
    let owner = try fixture { operation in
      if failProtection, operation == .protect { throw RecordStoreError.unavailable }
    }
    windows.attach(owner)
    let camera = try await open(owner)
    camera.take()
    await until { camera.phase == .protectionFailed }
    windows.detach(owner)
    let failures = await windows.prepare(retryUnwritten: false)
    XCTAssertTrue(failures.first === owner)
    windows.attach(host)
    host.setScene(.inactive)
    windows.update(host, foreground: true, photos: [])
    await windows.resume(failures: failures)
    XCTAssertTrue(windows.cameraPresenter(for: host) === owner)
    XCTAssertFalse(host.recoveryReady)

    let borrowing = RecordWindowFlows.ForegroundRecovery(
      flow: host, presenter: windows.cameraPresenter(for: host), active: true)
    XCTAssertFalse(borrowing.canRecover)
    failProtection = false
    owner.retryProtection()
    await until { camera.phase == .finished && owner.draft != nil }
    owner.retake(discardingOnClose: true)
    await until { !owner.showingCamera }
    owner.cameraDismissed()
    await until { windows.cameraPresenter(for: host) === host }

    let returned = RecordWindowFlows.ForegroundRecovery(
      flow: host, presenter: windows.cameraPresenter(for: host), active: true)
    XCTAssertNotEqual(returned, borrowing)
    XCTAssertTrue(returned.canRecover)
    host.setScene(.active)
    await host.recover()
    XCTAssertEqual(host.draft?.capture.context.itemID, capture.itemID)
  }

  /// Durable saves signal once, while their paired place stays out of the ordinary commit stream.
  func testSaveSignalsOnceAndLeavesPlaceEditsInCommitStream() async throws {
    let flow = try fixture()
    let storage = flow.band.storage
    var saved: [UUID] = []
    let handoff = WriteGate()
    flow.band.onSaved = { id, execution in
      saved.append(id)
      await handoff.wait()
      execution.end()
    }
    var snapshots: [Set<String>] = []
    let observation = Task {
      for try await ops in try await storage.observeQueuedRecordOperations(
        excludingCameraSaves: true)
      {
        snapshots.append(ops)
      }
    }
    defer { observation.cancel() }
    await until { snapshots == [[]] }
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    flow.selectPlace(.home)
    await until { flow.shownForSave?.place == .home }
    let view = try XCTUnwrap(flow.shownForSave)
    flow.save(shown: view)
    flow.save(shown: view)
    await until { !flow.showingCamera && handoff.continuation != nil }
    handoff.continuation?.resume()
    XCTAssertEqual(saved.count, 1)
    let snapshot = try await storage.recordSnapshot(
      .init(nowMs: RecordClock.milliseconds(), offsetMinutes: nil, online: true))
    let meal = try XCTUnwrap(snapshot.meal)
    let place = try await storage.changeMealPlace(
      shown: meal, place: .noPlace, atMs: RecordClock.milliseconds())
    let key = place.uuidString.lowercased()
    await until { snapshots.last?.contains(key) == true }
    XCTAssertEqual(snapshots, [[], [key]])
  }

  /// A background requester cannot consume a durable draft while there is no foreground window.
  func testForegroundWindowClaimsDraftAfterBackgroundRecovery() async throws {
    let windows = RecordWindowFlows()
    let source = try fixture()
    let camera = try await open(source)
    let capture = try await take(camera, in: source)
    let storage = source.band.storage
    let background = RecordFlow(band: .init(storage: storage), locationDriver: LocationFixture())
    let foreground = RecordFlow(band: .init(storage: storage), locationDriver: LocationFixture())
    windows.attach(background)
    windows.attach(foreground)
    windows.update(background, foreground: true, photos: [])
    background.setScene(.inactive)
    let early = try? await windows.recoverDrafts(in: storage, for: background.band)
    XCTAssertTrue(early?.isEmpty ?? true)
    windows.update(foreground, foreground: true, photos: [])
    foreground.setScene(.active)
    let drafts = try await windows.recoverDrafts(in: storage, for: foreground.band)
    XCTAssertEqual(drafts.map(\.capture.context.itemID), [capture.itemID])
    background.setScene(.active)
    let again = try await windows.recoverDrafts(in: storage, for: background.band)
    XCTAssertTrue(again.isEmpty)
  }

  /// Closing a borrowed retake discards only the photo selected in its preview.
  func testBorrowedRetakeDiscardsOnlyItsCapture() async throws {
    let owner = try fixture()
    let storage = owner.band.storage
    let camera = try await open(owner)
    let keep = try await take(camera, in: owner)
    owner.retake()
    await ready(camera)
    let original = try await storage.originalURL(for: keep)
    let fixed = CapturedPhoto(
      bytes: try Data(contentsOf: original), uniqueID: 2, stamp: ShutterStamp(), format: .jpeg,
      dimensions: .init(width: 40, height: 40), rotationAngle: 0)
    let front = RecordFlow(
      band: .init(storage: storage), fixed: fixed, locationDriver: LocationFixture(),
      recoverDrafts: { [] })
    let second = try await open(front)
    let discard = try await take(second, in: front)
    front.retake(discardingOnClose: true)
    await until { !front.blocked && front.draft == nil }
    try await assertDiscarded(discard, in: front)
    let retained = try await storage.originalURL(for: keep)
    XCTAssertTrue(FileManager.default.fileExists(atPath: retained.path))
  }

  /// Retention uses the union, including overlapping ownership, and drops closed or background windows.
  func testVisibleOriginalsAreUnionedAcrossWindows() throws {
    let windows = RecordWindowFlows()
    let first = try fixture()
    let second = try fixture()
    let shared = UUID()
    let left = UUID()
    let right = UUID()
    windows.attach(first)
    windows.attach(second)
    windows.update(first, foreground: true, photos: [shared, left])
    windows.update(second, foreground: true, photos: [shared, right])
    XCTAssertEqual(windows.visiblePhotos, [shared, left, right])
    windows.update(first, foreground: false, photos: [left])
    XCTAssertEqual(windows.visiblePhotos, [shared, right])
    windows.update(first, foreground: true, photos: [left])
    windows.detach(second)
    XCTAssertEqual(windows.visiblePhotos, [left])
    windows.update(second, foreground: true, photos: [right])
    XCTAssertEqual(windows.visiblePhotos, [left])
    windows.detach(first)
    XCTAssertTrue(windows.visiblePhotos.isEmpty)
  }

  /// A new request during cover dismissal must wait for the old callback.
  func testReopenWaitsForCoverDismissal() async throws {
    let flow = try fixture()
    let old = try await open(flow)
    flow.closeFinder()
    await flow.openCamera()
    XCTAssertFalse(flow.showingCamera)
    XCTAssertTrue(flow.camera === old)
    flow.cameraDismissed()
    await until { flow.showingCamera }
    XCTAssertNotNil(flow.camera)
    XCTAssertFalse(flow.camera === old)
  }

  /// A latently failed exposure remains owned across repeated replacement requests.
  func testReplacementRemembersFailureAfterDismissal() async throws {
    let gate = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect {
        await gate.wait()
        throw RecordStoreError.unavailable
      }
    }
    let camera = try await open(flow)
    camera.take()
    await until { gate.continuation != nil }
    flow.showingCamera = false
    flow.cameraDismissed()
    gate.continuation?.resume()
    await until { camera.phase == .protectionFailed }
    let first = await flow.prepareForReplacement()
    let second = await flow.prepareForReplacement()
    XCTAssertFalse(first)
    XCTAssertFalse(second)
  }

  /// A still-visible failed original also blocks replacement.
  func testReplacementRejectsVisibleFailure() async throws {
    let flow = try fixture { if $0 == .protect { throw RecordStoreError.unavailable } }
    let camera = try await open(flow)
    camera.take()
    await until { camera.phase == .protectionFailed }
    let prepared = await flow.prepareForReplacement()
    XCTAssertFalse(prepared)
    XCTAssertTrue(flow.showingCamera)
  }

  /// Logging out can retry a detached original, preserving it as a recovered draft.
  func testSignOutPreparationRetriesUnwrittenPhoto() async throws {
    let gate = WriteGate()
    var attempts = 0
    let flow = try fixture { operation in
      guard operation == .protect else { return }
      attempts += 1
      if attempts == 1 {
        await gate.wait()
        throw RecordStoreError.unavailable
      }
    }
    let camera = try await open(flow)
    camera.take()
    await until { gate.continuation != nil }
    flow.showingCamera = false
    flow.cameraDismissed()
    gate.continuation?.resume()
    await until { camera.phase == .protectionFailed }
    let prepared = await flow.prepareForReplacement(retryUnwritten: true)
    XCTAssertTrue(prepared)
    XCTAssertEqual(attempts, 2)
    let summary = try await flow.band.storage.recordSignOutSummary()
    XCTAssertTrue(summary.hasDraft)
    XCTAssertFalse(flow.showingCamera)
  }

  /// A second failure presents the same camera and its original for a later retry.
  func testSignOutPreparationReopensFailedPhoto() async throws {
    var attempts = 0
    let flow = try fixture { operation in
      guard operation == .protect else { return }
      attempts += 1
      throw RecordStoreError.unavailable
    }
    let camera = try await open(flow)
    camera.take()
    await until { camera.phase == .protectionFailed }
    flow.showingCamera = false
    flow.cameraDismissed()
    let prepared = await flow.prepareForReplacement(retryUnwritten: true)
    XCTAssertFalse(prepared)
    XCTAssertEqual(attempts, 2)
    XCTAssertTrue(flow.showRetainedProtectionFailure())
    XCTAssertTrue(flow.showingCamera)
    XCTAssertTrue(flow.camera === camera)
    XCTAssertEqual(camera.phase, .protectionFailed)
  }

  /// An interrupted reopen leaves the durable draft available after cancellation.
  func testReplacementWaitsForOpening() async throws {
    let gate = WriteGate()
    var hold = true
    let flow = try fixture { if $0 == .reopen && hold { await gate.wait() } }
    let camera = try await open(flow)
    let context = try await take(camera, in: flow)
    flow.closeFinder()
    flow.cameraDismissed()
    let opening = Task { await flow.openCamera() }
    await until { gate.continuation != nil }
    var result: Bool?
    let replacement = Task { result = await flow.prepareForReplacement() }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertNil(result)
    hold = false
    gate.continuation?.resume()
    await opening.value
    await replacement.value
    XCTAssertEqual(result, true)
    XCTAssertFalse(flow.showingCamera)
    flow.cancelReplacement()
    await flow.openCamera()
    XCTAssertEqual(flow.draft?.capture.context.itemID, context.itemID)
  }

  /// Cancelling replacement restores both the enabled shutter and its capture.
  func testCancelReplacementRestoresShutter() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    let prepared = await flow.prepareForReplacement()
    XCTAssertTrue(prepared)
    XCTAssertFalse(camera.canShoot)
    flow.cancelReplacement()
    XCTAssertTrue(camera.canShoot)
    _ = try await take(camera, in: flow)
  }

  /// A retry cannot race the discard requested by the preview's close button.
  func testRetryDoesNotInterruptDiscard() async throws {
    let gate = WriteGate()
    var attempts = 0
    let flow = try fixture { operation in
      if operation == .protect {
        attempts += 1
        if attempts == 1 { throw RecordStoreError.unavailable }
      }
      if operation == .discard { await gate.wait() }
    }
    let camera = try await open(flow)
    camera.take()
    await until { camera.phase == .protectionFailed }
    flow.retake()
    await until { gate.continuation != nil }
    flow.retryProtection()
    XCTAssertEqual(camera.phase, .protectionFailed)
    gate.continuation?.resume()
    await ready(camera)
    XCTAssertEqual(attempts, 1)
    XCTAssertNil(flow.draft)
  }

  /// Authentication cannot replace storage while a queued save is committing.
  func testReplacementWaitsForQueuedSaveCommit() async throws {
    let protection = WriteGate()
    let commit = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect { await protection.wait() }
      if operation == .commit { await commit.wait() }
    }
    let camera = try await open(flow)
    camera.take()
    await until { protection.continuation != nil && flow.shownForSave != nil }
    flow.save(shown: try XCTUnwrap(flow.shownForSave))
    var finished = false
    let barrier = Task {
      let result = await flow.prepareForReplacement()
      finished = true
      return result
    }
    protection.continuation?.resume()
    await until { commit.continuation != nil }
    XCTAssertFalse(finished)
    commit.continuation?.resume()
    let prepared = await barrier.value
    XCTAssertTrue(prepared)
    XCTAssertFalse(flow.showingCamera)
    flow.cameraDismissed()
    await flow.openCamera()
    XCTAssertFalse(flow.showingCamera)
    flow.cancelReplacement()
    await flow.openCamera()
    XCTAssertTrue(flow.showingCamera)
  }

  /// A one-time storage failure must not disable the entry point for the whole window.
  func testOpenRetriesFailedRecovery() async throws {
    var recoveries = 0
    let flow = try fixture { operation in
      if operation == .recover {
        recoveries += 1
        if recoveries == 1 { throw RecordStoreError.unavailable }
      }
    }
    flow.setScene(.active)
    await flow.recover()
    await flow.openCamera()
    XCTAssertTrue(flow.showingCamera)
    XCTAssertEqual(recoveries, 2)
  }

  /// A shutter sent after the close action must not reserve or expose a new photo.
  func testShutterAfterCloseIsRejected() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    flow.closeFinder()
    camera.take()
    XCTAssertFalse(camera.frozen)
  }

  /// Changes made while the original write is waiting must survive the write.
  func testChoicesDuringProtectionArePersisted() async throws {
    let gate = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect { await gate.wait() }
    }
    let camera = try await open(flow)
    camera.take()
    await until { gate.continuation != nil }
    flow.selectMeal(new: true)
    flow.selectPlace(.home)
    gate.continuation?.resume()
    await until { camera.phase == .finished }
    let choice = try XCTUnwrap(flow.draft).previewIntent()
    XCTAssertEqual(choice.mode, .new)
    XCTAssertEqual(choice.selectedPlace, .home)
  }

  /// A transient observation error must leave the eventually readable draft saveable.
  func testProjectionRetriesAfterFailure() async throws {
    var failNextRead = false
    var failures = 0
    let flow = try fixture { operation in
      if operation == .project, failNextRead {
        failNextRead = false
        failures += 1
        throw RecordStoreError.unavailable
      }
    }
    let camera = try await open(flow)
    await until { flow.projection?.preview != nil }
    failNextRead = true
    camera.take()
    await until { camera.phase == .finished }
    let item = try XCTUnwrap(flow.draft).capture.context.itemID
    await until { flow.projection?.preview?.itemID == item }
    XCTAssertEqual(failures, 1)
  }

  /// A retained draft that cannot open is neither erased nor allowed to block the finder.
  func testUnreadableDraftDoesNotOpenFinderOnLaunch() async throws {
    let first = try fixture()
    let camera = try await open(first)
    camera.take()
    await until { camera.phase == .finished }
    let draft = try XCTUnwrap(first.draft)
    let restarted = RecordFlow(
      band: .init(storage: first.band.storage),
      before: { operation in
        if operation == .reopen { throw RecordStoreError.unavailable }
      })
    restarted.setScene(.active)
    await restarted.recover()
    XCTAssertFalse(restarted.showingCamera)
    await restarted.openCamera()
    XCTAssertTrue(restarted.showingCamera)
    XCTAssertNil(restarted.draft)
    _ = try await first.band.storage.originalURL(for: draft.capture.context)
  }

  /// Repeated recovery failure leaves the finder closed and explains the failed action.
  func testRecoveryFailureHasAnAccessibleNotice() async throws {
    let flow = try fixture { operation in
      if operation == .recover { throw RecordStoreError.unavailable }
    }
    await flow.openCamera()
    XCTAssertFalse(flow.showingCamera)
    XCTAssertEqual(flow.band.notice, .recoveryFailed)
  }

  /// An edit failure is independent of saving and disappears when a subsequent edit succeeds.
  func testEditFailureDoesNotLookLikeSaveFailure() async throws {
    var fail = true
    let flow = try fixture { operation in
      if operation == .edit, fail { throw RecordStoreError.unavailable }
    }
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    flow.selectPlace(.home)
    await until { flow.changeFailed }
    XCTAssertFalse(flow.saveFailed)
    fail = false
    flow.selectPlace(.home)
    await until { flow.shownForSave?.place == .home }
    XCTAssertFalse(flow.changeFailed)
  }

  /// The old camera can finish an outstanding write after the cover has been dismissed.
  func testLateProtectionCanBeReopened() async throws {
    let gate = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect { await gate.wait() }
    }
    let camera = try await open(flow)
    camera.take()
    await until { gate.continuation != nil && flow.shownForSave != nil }
    let id = try XCTUnwrap(flow.shownForSave).itemID
    flow.showingCamera = false
    flow.cameraDismissed()
    let barrier = Task { await flow.prepareForReplacement() }
    gate.continuation?.resume()
    let protected = await barrier.value
    XCTAssertTrue(protected)
    // This storage operation requires the recovered status and a free editing slot.
    let reopened = try await flow.band.storage.openRecoveredDraft(itemID: id)
    XCTAssertEqual(reopened.capture.context.itemID, id)
    flow.cancelReplacement()
    await flow.openCamera()
    XCTAssertTrue(flow.resumed)
    XCTAssertNotNil(flow.draft)
  }

  /// Closing after a failed write cancels its position window even without a durable draft.
  func testDismissalCancelsLocationForUnprotectedCapture() async throws {
    let gate = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect {
        await gate.wait()
        throw RecordStoreError.unavailable
      }
    }
    let camera = try await open(flow)
    let tracker = try XCTUnwrap(flow.tracker)
    tracker.authorizationChanged(.allowed, reduced: false)
    tracker.setForeground(true)
    tracker.setCameraOpen(true)
    let fix = try XCTUnwrap(
      CaptureLocation(latitude: 10, longitude: 20, accuracy: 40, measuredAt: .now))
    tracker.receive([fix], moving: false)
    camera.take()
    await until { gate.continuation != nil && flow.shownForSave != nil }
    let id = try XCTUnwrap(flow.shownForSave).itemID
    XCTAssertNotNil(tracker.bestPosition(for: id))
    gate.continuation?.resume()
    await until { camera.phase == .protectionFailed }
    flow.showingCamera = false
    flow.cameraDismissed()
    await until { tracker.bestPosition(for: id) == nil }
  }

  /// A write that fails after dismissal must cancel the shutter's position window.
  func testLateFailureAfterDismissalCancelsLocation() async throws {
    let gate = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect {
        await gate.wait()
        throw RecordStoreError.unavailable
      }
    }
    let camera = try await open(flow)
    let tracker = try XCTUnwrap(flow.tracker)
    tracker.authorizationChanged(.allowed, reduced: false)
    tracker.setForeground(true)
    tracker.setCameraOpen(true)
    let fix = try XCTUnwrap(
      CaptureLocation(latitude: 10, longitude: 20, accuracy: 40, measuredAt: .now))
    tracker.receive([fix], moving: false)
    camera.take()
    await until { gate.continuation != nil && flow.shownForSave != nil }
    let id = try XCTUnwrap(flow.shownForSave).itemID
    XCTAssertNotNil(tracker.bestPosition(for: id))
    flow.showingCamera = false
    flow.cameraDismissed()
    gate.continuation?.resume()
    await until { camera.phase == .protectionFailed }
    await until { tracker.bestPosition(for: id) == nil }
  }

  /// The part drawn at an early tap is used after storage succeeds.
  func testSaveWhileProtectingFreezesDrawnChoice() async throws {
    let gate = WriteGate()
    let flow = try fixture { operation in
      if operation == .protect { await gate.wait() }
    }
    let camera = try await open(flow)
    flow.selectPlace(.home)
    camera.take()
    await until { gate.continuation != nil && flow.shownForSave != nil }
    let shown = try XCTUnwrap(flow.shownForSave)
    XCTAssertEqual(shown.place, .home)
    flow.save(shown: shown)
    flow.selectPlace(.noPlace)
    XCTAssertTrue(flow.showingCamera)
    gate.continuation?.resume()
    await until { !flow.showingCamera }
    flow.cameraDismissed()
    XCTAssertEqual(flow.band.notice, .kept)
    let snapshot = try await flow.band.storage.recordSnapshot(
      .init(nowMs: RecordClock.milliseconds(), offsetMinutes: nil, online: true))
    XCTAssertEqual(snapshot.meal?.place.joiningSelection, .home)
  }

  /// The previous protected photo exists until an explicit close or successful replacement.
  func testRetakeReplacesAndCloseDiscardsPrevious() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    let first = try await take(camera, in: flow)
    flow.retake()
    await ready(camera)
    _ = try await flow.band.storage.originalURL(for: first)
    let second = try await take(camera, in: flow)
    try await assertDiscarded(first, in: flow)
    flow.retake()
    await ready(camera)
    flow.closeFinder()
    await until { !flow.showingCamera }
    try await assertDiscarded(second, in: flow)
  }

  /// A second photo joins, a third is offered the same meal, and the new switch splits it.
  func testConsecutiveMealCountsAndExplicitSplit() async throws {
    let flow = try fixture()
    let first = try await open(flow)
    _ = try await take(first, in: flow)
    try await keep(flow)
    await flow.openCamera()
    let second = try XCTUnwrap(flow.camera)
    second.setActive(true)
    await ready(second)
    await until { flow.projection?.joinOption?.count == 2 }
    _ = try await take(second, in: flow)
    await until { flow.shownForSave?.count == 2 }
    try await keep(flow)
    await flow.openCamera()
    let third = try XCTUnwrap(flow.camera)
    third.setActive(true)
    await ready(third)
    await until { flow.projection?.joinOption?.count == 3 }
    flow.selectMeal(new: true)
    _ = try await take(third, in: flow)
    await until { flow.shownForSave?.action == .new }
    try await keep(flow)
    await flow.openCamera()
    await until { flow.projection?.joinOption?.count == 2 }
  }

  /// The camera drops the place of the meal it leaves, and takes it back with that meal.
  func testNewMealSwitchStartsThePlaceAgain() async throws {
    let flow = try fixture()
    let first = try await open(flow)
    _ = try await take(first, in: flow)
    flow.selectPlace(.home)
    await until { flow.shownForSave?.place == .home }
    try await keep(flow)
    await flow.openCamera()
    let second = try XCTUnwrap(flow.camera)
    second.setActive(true)
    await ready(second)
    await until { flow.projection?.preview?.place == .home }
    flow.selectMeal(new: true)
    await until { flow.projection?.preview?.action == .new }
    XCTAssertNotEqual(flow.projection?.preview?.place, .home)
    XCTAssertNotEqual(flow.placeLabel, String(localized: .placeHome))
    flow.selectPlace(.noPlace)
    await until { flow.projection?.preview?.place == .noPlace }
    flow.selectMeal(new: false)
    await until { flow.placeLabel == String(localized: .placeHome) }
    XCTAssertEqual(flow.projection?.preview?.action, .add)
    flow.selectMeal(new: true)
    _ = try await take(second, in: flow)
    await until { flow.shownForSave?.action == .new }
    XCTAssertNotEqual(flow.shownForSave?.place, .home)
  }

  /// A failed discard leaves a retryable finder with the retained original on disk.
  func testDiscardFailureIsAChangeFailure() async throws {
    var fail = true
    let flow = try fixture { operation in
      if operation == .discard, fail { throw RecordStoreError.unavailable }
    }
    let camera = try await open(flow)
    let capture = try await take(camera, in: flow)
    flow.retake()
    await ready(camera)
    flow.closeFinder()
    await until { flow.changeFailed }
    XCTAssertTrue(flow.showingCamera)
    XCTAssertFalse(flow.saveFailed)
    _ = try await flow.band.storage.originalURL(for: capture)
    fail = false
    flow.closeFinder()
    await until { !flow.showingCamera }
    XCTAssertFalse(flow.changeFailed)
  }

  /// Saves, dismisses, and acknowledges the immediate band arrival.
  private func keep(_ flow: RecordFlow) async throws {
    await until { flow.shownForSave != nil }
    flow.save(shown: try XCTUnwrap(flow.shownForSave))
    await until { !flow.showingCamera }
    flow.cameraDismissed()
    XCTAssertEqual(flow.band.notice, .kept)
  }

  /// The previously looked-up name is handed to storage before any post-shutter measurement.
  func testFinderRegionIsUsedAndPendingAreaSurvivesHomeChoice() async throws {
    let name = "Fixture"
    let region = Region(
      datasetYear: 2025, areaCode: "00000000000", level: .town,
      originalName: name, label: name, dictionaryVersion: "3")
    let flow = try fixture(resolver: FixedRegionResolver(response: region))
    let camera = try await open(flow)
    flow.updateFinderLocation(
      .init(latitude: 10, longitude: 20, accuracy: 8, measuredAt: .now))
    await until { flow.placeLabel == name }
    let drawn = try XCTUnwrap(flow.areaOption)
    XCTAssertEqual(drawn, flow.projection?.preview?.place)
    let capture = try await take(camera, in: flow)
    let stored = try await flow.band.storage.recordAreaOption(
      itemID: capture.itemID, finderRegion: nil)
    XCTAssertEqual(stored, drawn)
    await until { flow.shownForSave?.itemID == capture.itemID }
    XCTAssertEqual(flow.placeLabel, name)

    let unlocated = try fixture()
    let next = try await open(unlocated)
    _ = try await take(next, in: unlocated)
    unlocated.selectPlace(.home)
    await until { unlocated.shownForSave?.place == .home }
    XCTAssertTrue(unlocated.areaIsLocating)
  }

  /// A slow finder name must not delay publication of the original.
  func testProtectionDoesNotWaitForDictionary() async throws {
    let resolver = HeldResolver()
    let flow = try fixture(resolver: resolver)
    let camera = try await open(flow)
    flow.updateFinderLocation(
      .init(latitude: 10, longitude: 20, accuracy: 8, measuredAt: .now))
    await resolver.waitForLookup()
    camera.take()
    await until { camera.phase == .finished && flow.draft != nil }
    await resolver.release()
    XCTAssertNotNil(flow.draft)
  }

  /// A camera-roll failure that arrives behind another finder waits until it is visible.
  func testRollFailureWaitsForFinderDismissal() async throws {
    let library = FailingLibrary()
    let flow = try fixture(library: library)
    flow.setScene(.active)
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    await until { flow.shownForSave != nil }
    flow.save(shown: try XCTUnwrap(flow.shownForSave))
    await until { !flow.showingCamera }
    flow.cameraDismissed()
    XCTAssertEqual(flow.band.notice, .kept)
    await flow.openCamera()
    await library.complete()
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while !(await library.failed), .now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    await until { flow.band.notice != .kept }
    // The failure is published from a separate task after the kept notice has been cleared.
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(flow.showingCamera)
    XCTAssertNil(flow.band.notice)
    flow.closeFinder()
    flow.cameraDismissed()
    await until { flow.band.notice == .rollFailed }
  }

  /// The old photo's downloaded notice cannot block the new photo's download.
  func testReplacementCanDownloadWhilePreviousNoticeIsAlive() async throws {
    let library = DownloadLibrary()
    let flow = try fixture(library: library)
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    flow.download()
    await until { flow.libraryNotice == .downloaded }
    flow.retake()
    await ready(camera)
    _ = try await take(camera, in: flow)
    flow.download()
    await until { flow.libraryNotice == .downloaded }
    let count = await library.additions
    XCTAssertEqual(count, 2)
  }

  /// A deferred system permission request starts only after the next finder disappears.
  func testAutomaticPhotosPermissionWaitsForCameraToClose() async throws {
    let library = PermissionLibrary()
    let flow = try fixture(library: library)
    flow.setScene(.active)
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    await flow.openCamera()
    XCTAssertTrue(flow.showingCamera)
    await library.releaseAuthorization()
    try await Task.sleep(for: .milliseconds(100))
    let during = await library.requests
    XCTAssertEqual(during, 0)
    flow.closeFinder()
    flow.cameraDismissed()
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while await library.requests == 0, .now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    let after = await library.requests
    XCTAssertEqual(after, 1)
  }

  /// Records the elapsed tap guard and the drag thresholds independently of the screen.
  func testPreviewPressDelayAndPullThresholds() async {
    var elapsed: Duration?
    let ready = await RecordPreviewPressDelay.wait { elapsed = $0 }
    XCTAssertTrue(ready)
    XCTAssertEqual(elapsed, .milliseconds(300))
    let cancelled = await RecordPreviewPressDelay.wait { _ in throw CancellationError() }
    XCTAssertFalse(cancelled)
    XCTAssertFalse(CameraPull.isDownward(.init(width: 0, height: 8)))
    XCTAssertFalse(CameraPull.completes(.init(width: 0, height: 100)))
    XCTAssertFalse(CameraPull.completes(.init(width: 80, height: 120)))
    XCTAssertTrue(CameraPull.completes(.init(width: 80, height: 121)))
  }

  /// Keeps the last drawn switch available while each new selection is being resolved.
  func testSelectionKeepsDrawnMealUntilProjectionArrives() async throws {
    let gate = WriteGate()
    gate.enabled = false
    let flow = try fixture { if $0 == .protect, gate.enabled { await gate.wait() } }
    let first = try await open(flow)
    _ = try await take(first, in: flow)
    try await keep(flow)
    let camera = try await open(flow)
    await until { flow.projection?.joinOption?.count == 2 }
    gate.enabled = true
    camera.take()
    XCTAssertEqual(flow.displayedProjection?.joinOption?.count, 2)
    XCTAssertFalse(flow.canChangeMeal)
    await until { gate.continuation != nil && flow.shownForSave != nil }
    flow.selectMeal(new: true)
    XCTAssertEqual(flow.displayedProjection?.joinOption?.count, 2)
    XCTAssertFalse(flow.canChangeMeal)
    await until { flow.shownForSave?.action == .new }
    gate.continuation?.resume()
    await until { camera.phase == .finished && flow.shownForSave != nil }
    flow.selectMeal(new: false)
    XCTAssertEqual(flow.displayedProjection?.joinOption?.count, 2)
    XCTAssertFalse(flow.canChangeMeal)
    await until { flow.shownForSave?.action == .add }
    flow.selectPlace(.home)
    XCTAssertEqual(flow.displayedProjection?.joinOption?.count, 2)
    XCTAssertFalse(flow.canChangeMeal)
    await until { flow.shownForSave?.place == .home }
  }

  /// A retained failure still allows a new exposure after discarding or retrying.
  func testRetainedFailureAllowsShutterAfterRetake() async throws {
    for retry in [false, true] {
      let gate = WriteGate()
      let flow = try fixture {
        if $0 == .protect, gate.enabled {
          await gate.wait()
          throw RecordStoreError.unavailable
        }
      }
      let camera = try await open(flow)
      camera.take()
      await until { gate.continuation != nil }
      flow.closeFinder()
      flow.cameraDismissed()
      camera.setActive(false)
      gate.continuation?.resume()
      await until { camera.phase == .protectionFailed }
      await flow.openCamera()
      if !flow.showingCamera { await until { flow.showingCamera } }
      XCTAssertTrue(flow.camera === camera)
      camera.setActive(true)
      gate.enabled = false
      if retry {
        flow.retryProtection()
        await until { camera.phase == .finished && flow.shownForSave != nil }
      }
      flow.retake()
      await ready(camera)
      _ = try await take(camera, in: flow)
      XCTAssertNotNil(flow.draft)
    }
  }

  /// A removal received behind a place write still removes the confirmed item.
  func testMealSerializesPlaceAndRemoval() async throws {
    let flow = try fixture()
    for _ in 0..<2 {
      let camera = try await open(flow)
      _ = try await take(camera, in: flow)
      try await keep(flow)
    }
    let gate = WriteGate()
    var starts = 0
    let sheet = try await mealSheet(
      flow,
      beforeWrite: {
        starts += 1
        if starts == 1 { await gate.wait() }
      })
    let target = try XCTUnwrap(sheet.meal.items.first?.id)
    sheet.openPlace()
    sheet.changePlace(.home)
    await until { gate.continuation != nil }
    await sheet.prepareRemoval(target)
    let confirmation = try XCTUnwrap(sheet.removal.confirmation)
    sheet.removeConfirmed(confirmation, online: true)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(starts, 1)
    XCTAssertEqual(sheet.meal.items.count, 2)
    gate.continuation?.resume()
    await until { sheet.meal.items.count == 1 && !sheet.working }
    XCTAssertEqual(starts, 2)
    XCTAssertEqual(sheet.meal.place.joiningSelection, .home)
    XCTAssertNil(sheet.problem)
    XCTAssertFalse(sheet.meal.items.contains { $0.id == target })
  }

  func testLastItemRemovalReconfirmsAfterMealMemoChanges() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let sheet = try await mealSheet(flow)
    let item = try XCTUnwrap(sheet.meal.items.first)
    await sheet.prepareRemoval(item.id)
    let original = try XCTUnwrap(sheet.removal.confirmation)
    XCTAssertFalse(original.value.hasMealMemo)

    let storage = flow.band.storage
    let opened = try await storage.openMealMemo(sheet.id)
    let context = try XCTUnwrap(opened.context)
    var draft = RecordMealMemoDraftPayload(start: context)
    draft.text = "memo fixture"  // check-literals: allow test input
    let now = RecordClock.milliseconds()
    let revision = try await storage.writeMealMemoDraft(
      draft, expectedRevision: opened.revision, updatedAt: now)
    _ = try await storage.completeMealMemo(
      draft, expectedRevision: revision, atMs: now,
      offsetMinutes: TimeZone.current.secondsFromGMT() / 60)

    sheet.removeConfirmed(original, online: true)
    await until { sheet.removal.confirmation != nil && !sheet.working }
    let revised = try XCTUnwrap(sheet.removal.confirmation)
    XCTAssertTrue(revised.value.clearsMealMemo)
    XCTAssertTrue(revised.value.hasMealMemo)
    XCTAssertFalse(sheet.closed)
    sheet.removal.cancel(original.id)
    XCTAssertFalse(sheet.removal.beginCommit(original))
    XCTAssertEqual(sheet.removal.confirmation?.value, revised.value)
  }

  func testWholeMealRemovalInterleavesGroupedPhotosByCaptureTime() async throws {
    let flow = try fixture()
    for _ in 0..<3 {
      let camera = try await open(flow)
      _ = try await take(camera, in: flow)
      try await keep(flow)
    }
    let sheet = try await mealSheet(flow)
    let meal = RecordArrangementMeal(id: sheet.id, items: sheet.meal.items, place: sheet.meal.place)
    let order = try meal.items.map { try XCTUnwrap($0.photoID) }
    let storage = flow.band.storage
    let outcome = try await storage.commitArrangement(
      from: meal,
      action: .pair(selected: [meal.items[0].id, meal.items[2].id], selectedName: nil),
      atMs: RecordClock.milliseconds())
    guard case .saved = outcome else { return XCTFail("Expected a paired dish") }
    await sheet.removal.prepare(.meal(sheet.id))
    let shown = try XCTUnwrap(sheet.removal.confirmation)
    XCTAssertEqual(shown.value.items.count, 2)
    XCTAssertEqual(shown.value.photoCount, 3)
    XCTAssertEqual(shown.value.photos.map(\.id), order)

    let groupedRead = try await storage.mealSnapshot(id: sheet.id)
    let grouped = try XCTUnwrap(groupedRead)
    let pair = try XCTUnwrap(grouped.items.first { $0.photos.count == 2 })
    let apart = try await storage.commitArrangement(
      from: .init(id: grouped.id, items: grouped.items, place: grouped.place),
      action: .apart(itemID: pair.id), atMs: RecordClock.milliseconds())
    guard case .saved = apart else { return XCTFail("Expected separate dishes") }

    var closing = false
    sheet.removal.commit(shown, online: true) { closing = true }
    await until { !sheet.removal.committing }
    let revised = try XCTUnwrap(sheet.removal.confirmation)
    XCTAssertEqual(revised.id, shown.id)
    XCTAssertEqual(revised.value.items.count, 3)
    XCTAssertFalse(closing)
    sheet.removal.commit(revised, online: true) { closing = true }
    await until { !sheet.removal.committing }
    XCTAssertTrue(closing)
    XCTAssertNil(sheet.removal.confirmation)
  }

  func testRemovalConfirmationClosesWhenItsItemDisappears() async throws {
    let flow = try fixture()
    for _ in 0..<2 {
      let camera = try await open(flow)
      _ = try await take(camera, in: flow)
      try await keep(flow)
    }
    let sheet = try await mealSheet(flow)
    let item = try XCTUnwrap(sheet.meal.items.first)
    await sheet.prepareRemoval(item.id)
    let shown = try XCTUnwrap(sheet.removal.confirmation)
    _ = try await flow.band.storage.remove(
      shown.value,
      request: .init(nowMs: RecordClock.milliseconds(), offsetMinutes: nil, online: false))

    await sheet.removal.watchConfirmation(shown, online: false)

    XCTAssertNil(sheet.removal.confirmation)
    XCTAssertFalse(sheet.closed)
  }

  func testRemovalConfirmationStaysOpenWhenItsDishMoves() async throws {
    let flow = try fixture()
    for _ in 0..<2 {
      let camera = try await open(flow)
      _ = try await take(camera, in: flow)
      try await keep(flow)
    }
    let sheet = try await mealSheet(flow)
    let item = try XCTUnwrap(sheet.meal.items.first)
    await sheet.prepareRemoval(item.id)
    let shown = try XCTUnwrap(sheet.removal.confirmation)
    let outcome = try await flow.band.storage.commitArrangement(
      from: .init(id: sheet.id, items: sheet.meal.items, place: sheet.meal.place),
      action: .split(selected: [item.id]), atMs: RecordClock.milliseconds())
    guard case .saved(let split) = outcome else { return XCTFail("Expected a split meal") }

    await sheet.removal.watchConfirmation(shown, online: false)
    XCTAssertEqual(sheet.removal.confirmation?.id, shown.id)
    sheet.removal.commit(shown, online: false)
    await until { !sheet.removal.committing }
    XCTAssertEqual(sheet.removal.confirmation?.value.mealID, split.mealID)

    let later = try await mealSheet(flow)
    XCTAssertEqual(later.id, split.mealID)
    await later.prepareRemoval(item.id)
    let laterShown = try XCTUnwrap(later.removal.confirmation)
    let earlierRead = try await flow.band.storage.mealSnapshot(id: sheet.id)
    let earlier = try XCTUnwrap(earlierRead)
    let merge = try await flow.band.storage.commitArrangement(
      from: .init(id: earlier.id, items: earlier.items, place: earlier.place),
      action: .merge(
        with: .init(id: later.id, items: later.meal.items, place: later.meal.place),
        selectedPlace: nil),
      atMs: RecordClock.milliseconds())
    guard case .saved = merge else { return XCTFail("Expected a merged meal") }

    let observation = Task { await later.observe(online: false) }
    defer { observation.cancel() }
    await until { later.closed }
    guard later.closed else { return }
    await later.removal.watchConfirmation(laterShown, online: false)
    XCTAssertEqual(later.removal.confirmation?.id, laterShown.id)
    later.removeConfirmed(laterShown, online: false)
    await until { !later.working }
    XCTAssertEqual(later.removal.confirmation?.value.mealID, earlier.id)
  }

  func testMealBecomingPreviousKeepsRemovalConfirmation() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let sheet = try await mealSheet(flow)
    let item = try XCTUnwrap(sheet.meal.items.first)
    await sheet.prepareRemoval(item.id)
    let original = try XCTUnwrap(sheet.removal.confirmation)
    flow.band.snapshot = try await flow.band.storage.recordSnapshot(
      .init(
        nowMs: item.atMs + 10_800_001, offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: false))
    XCTAssertFalse(sheet.isCurrent)
    XCTAssertEqual(sheet.removal.confirmation?.id, original.id)
    sheet.removeConfirmed(original, online: false)
    await until { sheet.closed && !sheet.working }
    XCTAssertNil(sheet.removal.problem)
  }

  func testRemovalCanCommitAfterAClockBoundaryBeforeTheBandUpdates() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let time = Mutex(RecordClock.milliseconds())
    let sheet = try await mealSheet(flow, now: { time.withLock { $0 } })
    let item = try XCTUnwrap(sheet.meal.items.first)
    await sheet.prepareRemoval(item.id)
    let initial = try XCTUnwrap(sheet.removal.confirmation)
    time.withLock { $0 = max($0, item.atMs + 10_800_001) }
    sheet.removeConfirmed(initial, online: false)
    await until { sheet.closed && !sheet.working }
    XCTAssertNil(sheet.removal.problem)
    XCTAssertNil(sheet.removal.confirmation)
    let existing = try await flow.band.storage.mealSnapshot(id: sheet.id)
    XCTAssertNil(existing)
  }

  /// A meal that becomes earlier still accepts the place shown in its open picker.
  func testEarlierMealPlaceSelectionReleasesPicker() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let sheet = try await mealSheet(flow)
    let item = try XCTUnwrap(sheet.meal.items.first)
    sheet.openPlace()
    flow.band.snapshot = try await flow.band.storage.recordSnapshot(
      .init(nowMs: item.atMs + 10_800_001, offsetMinutes: 0, online: false))

    sheet.changePlace(.home)

    XCTAssertFalse(sheet.editingPlace)
    await until { !sheet.working }
    XCTAssertNil(sheet.problem)
    let saved = try await flow.band.storage.mealSnapshot(id: sheet.id)
    XCTAssertEqual(saved?.place.joiningSelection, .home)
  }

  func testMealPlaceSelectionRejectsADecisionThatChangedWhileOpen() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let sheet = try await mealSheet(flow)
    let observation = Task { await sheet.observe(online: false) }
    defer { observation.cancel() }
    sheet.openPlace()
    _ = try await flow.band.storage.changeMealPlace(
      shown: sheet.meal, place: .home, atMs: RecordClock.milliseconds())
    await until { sheet.meal.place.joiningSelection == .home }

    sheet.changePlace(.noPlace)
    await until { !sheet.working }

    XCTAssertFalse(sheet.editingPlace)
    XCTAssertEqual(sheet.problem, .place(.mealChanged))
    let saved = try await flow.band.storage.mealSnapshot(id: sheet.id)
    XCTAssertEqual(saved?.place.joiningSelection, .home)
  }

  /// Shows a storage note only for a confirmed capacity error, in either write flow.
  func testMealWriteFailuresDistinguishTheirReasons() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let cases: [(any Error, RecordMealFlow.Problem.Reason)] = [
      (RecordStoreError.insufficientSpace, .outOfSpace),
      (CocoaError(.fileWriteOutOfSpace), .outOfSpace),
      (POSIXError(.ENOSPC), .outOfSpace),
      (RecordStoreError.staleRevision, .mealChanged),
      (RecordStoreError.notFound, .mealChanged),
      (CocoaError(.fileWriteNoPermission), .other),
    ]
    for (error, reason) in cases {
      let sheet = try await mealSheet(flow, beforeWrite: { throw error })
      let item = try XCTUnwrap(sheet.meal.items.first?.id)
      sheet.openPlace()
      sheet.changePlace(.home)
      await until { !sheet.working }
      XCTAssertEqual(sheet.problem, .place(reason))
      sheet.problem = nil
      await sheet.prepareRemoval(item)
      let confirmation = try XCTUnwrap(sheet.removal.confirmation)
      sheet.removeConfirmed(confirmation, online: true)
      await until { !sheet.working }
      XCTAssertNil(sheet.removal.confirmation)
      XCTAssertEqual(sheet.removal.problem, .removal(reason))
      sheet.removal.cancel()
    }
  }

  /// A late selection releases the camera picker during either kind of write barrier.
  func testRejectedCameraPlaceSelectionReleasesPicker() async throws {
    let flow = try fixture()
    _ = try await open(flow)
    let before = flow.intent
    flow.showingPlace = true
    flow.blocked = true
    flow.selectPlace(.home)
    XCTAssertFalse(flow.showingPlace)
    XCTAssertTrue(flow.changeFailed)
    XCTAssertEqual(flow.intent, before)

    flow.blocked = false
    _ = await flow.prepareForReplacement()
    flow.showingPlace = true
    flow.changeFailed = false
    flow.selectPlace(.home)
    XCTAssertFalse(flow.showingPlace)
    XCTAssertTrue(flow.changeFailed)
    XCTAssertEqual(flow.intent, before)
  }

  /// Opening the sheet removes the save confirmation while a failure keeps its identity.
  func testOpeningMealClearsOnlySaveConfirmation() async throws {
    let band = try fixture().band
    band.say(.kept)
    band.clearSaveConfirmation()
    XCTAssertNil(band.notice)
    band.say(.rollFailed)
    let failure = band.toast
    band.clearSaveConfirmation()
    XCTAssertNotNil(failure)
    XCTAssertEqual(band.toast, failure)
    XCTAssertEqual(band.notice, .rollFailed)
  }

  /// A second contact takes over an in-progress dismissal pull.
  func testPhotoPullHandsOffToPinch() {
    var gesture = RecordPhotoGesture()
    gesture.move([photoContact(100, 0)])
    gesture.move([photoContact(230, 0.2)])
    XCTAssertEqual(gesture.pull, 130)
    gesture.move([photoContact(230, 0.21), photoContact(330, 0.21)])
    XCTAssertEqual(gesture.pull, 0)
    XCTAssertEqual(gesture.zoom, 1)
    gesture.move([photoContact(210, 0.3), photoContact(350, 0.3)])
    XCTAssertEqual(gesture.zoom, 1.4, accuracy: 0.001)
    XCTAssertFalse(gesture.finish(at: 0.31, cancelled: false))
  }

  /// Either finger can lift first. The remaining contact cannot resume the old pull.
  func testPinchWaitsForBothFingersToLift() {
    for remaining in [CGFloat(210), 350] {
      var gesture = RecordPhotoGesture()
      gesture.move([photoContact(200, 0), photoContact(300, 0)])
      gesture.move([photoContact(180, 0.1), photoContact(320, 0.1)])
      gesture.move([photoContact(remaining, 0.2)])
      gesture.move([photoContact(remaining + 150, 0.25)])
      XCTAssertEqual(gesture.zoom, 1.4, accuracy: 0.001)
      XCTAssertEqual(gesture.offset, .zero)
      XCTAssertEqual(gesture.pull, 0)
      XCTAssertFalse(gesture.finish(at: 0.26, cancelled: false))
    }

    var gesture = RecordPhotoGesture()
    gesture.move([photoContact(200, 0), photoContact(300, 0)])
    gesture.move([photoContact(300, 0.2)])
    gesture.move([photoContact(450, 0.25)])
    XCTAssertEqual(gesture.zoom, 1)
    XCTAssertEqual(gesture.pull, 0)
    XCTAssertFalse(gesture.finish(at: 0.26, cancelled: false))
    gesture.move([photoContact(100, 0.3)])
    gesture.move([photoContact(250, 0.4)])
    XCTAssertTrue(gesture.finish(at: 0.41, cancelled: false))
  }

  private func photoContact(_ y: CGFloat, _ time: TimeInterval) -> RecordPhotoGesture.Sample {
    .init(point: CGPoint(x: 100, y: y), time: time)
  }

  /// A closed sheet stays closed even when the band has yet to receive the removal.
  func testClosedMealCannotEnqueueRemoval() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let sheet = try await mealSheet(flow)
    sheet.openPlace()
    let target = try XCTUnwrap(sheet.meal.items.first?.id)
    let observation = Task { await sheet.observe(online: true) }
    defer { observation.cancel() }
    _ = try await flow.band.storage.removeItem(
      target,
      request: .init(
        nowMs: RecordClock.milliseconds(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: true, mealID: sheet.id))
    await until { sheet.closed }
    XCTAssertTrue(sheet.editingPlace)
    XCTAssertEqual(sheet.meal.items.map(\.id), [target])
    XCTAssertEqual(sheet.snapshot.meal?.id, sheet.id)
    XCTAssertTrue(sheet.isCurrent)
    await sheet.prepareRemoval(target)
    XCTAssertNil(sheet.removal.confirmation)
    XCTAssertFalse(sheet.working)
    XCTAssertNil(sheet.removal.problem)
  }

  /// Starting another action clears the previous persistent error as well as the strip notice.
  func testRetryClearsOldToast() async throws {
    let flow = try fixture()
    flow.band.say(.recoveryFailed)
    XCTAssertNotNil(flow.band.toast)
    _ = try await open(flow)
    XCTAssertNil(flow.band.toast)
    flow.band.say(.rollFailed)
    flow.band.say(.kept)
    XCTAssertNil(flow.band.toast)
    XCTAssertEqual(flow.band.notice, .kept)
  }

  /// With no storage writes, a pinned sheet reissues its read at the band's day boundary.
  func testMealDayRefreshesAtStoreDeadline() async throws {
    let flow = try fixture()
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    let offset = TimeZone.current.secondsFromGMT() / 60
    let late = try await flow.band.storage.recordSnapshot(
      .init(nowMs: RecordClock.milliseconds() + 14_400_000, offsetMinutes: offset, online: false))
    let boundary = try XCTUnwrap(late.refreshAtMs)
    let initial = try await flow.band.storage.recordSnapshot(
      .init(nowMs: boundary - 1_000, offsetMinutes: offset, online: false))
    XCTAssertEqual(initial.refreshAtMs, boundary)
    let realStart = RecordClock.milliseconds()
    let sheet = try await mealSheet(
      flow, now: { boundary - 1_000 + RecordClock.milliseconds() - realStart })
    let observation = Task { await sheet.observe(online: false) }
    defer { observation.cancel() }
    await until { sheet.snapshot.refreshAtMs == boundary }
    XCTAssertEqual(sheet.snapshot.today, initial.today)
    await until { sheet.snapshot.today != initial.today }
    XCTAssertEqual(sheet.meal.id, initial.meal?.id)
    XCTAssertFalse(sheet.closed)
  }

  /// Clamps both edges through a change in viewport and a reduction in magnification.
  func testZoomedPhotoEdgesFollowGeometry() {
    let pull = CGSize(width: 2_000, height: -2_000)
    let tall = RecordPhotoPan(
      viewport: .init(width: 400, height: 800), photo: .init(width: 400, height: 530),
      baseY: 12, zoom: 2)
    XCTAssertEqual(tall.clamped(pull), .init(width: 200, height: -142))
    let wide = RecordPhotoPan(
      viewport: .init(width: 800, height: 400), photo: .init(width: 300, height: 400),
      baseY: -10, zoom: 2)
    XCTAssertEqual(wide.clamped(pull), .init(width: 0, height: -190))
    let smaller = RecordPhotoPan(viewport: wide.viewport, photo: wide.photo, baseY: -10, zoom: 1.25)
    XCTAssertEqual(smaller.clamped(wide.clamped(pull)), .init(width: 0, height: -40))
    XCTAssertEqual(
      RecordPhotoPan(viewport: wide.viewport, photo: wide.photo, baseY: -10, zoom: 1).clamped(pull),
      .zero)
  }

  /// Keeps late Photos failures queued while the app is in the background.
  func testRollFailureWaitsForForeground() async throws {
    let library = FailingLibrary()
    let flow = try fixture(library: library)
    flow.setScene(.active)
    let camera = try await open(flow)
    _ = try await take(camera, in: flow)
    try await keep(flow)
    flow.setScene(.background)
    await library.complete()
    try await Task.sleep(for: .milliseconds(150))
    XCTAssertNotEqual(flow.band.notice, .rollFailed)
    flow.setScene(.active)
    await until { flow.band.notice == .rollFailed }
  }

  /// A repeated download does not call the Photos job while the same item is in flight.
  func testDownloadCoalescesSameItem() async throws {
    let source = try fixture()
    let service = RollFixture(authorization: .allowed)
    let flow = RecordRollFlow(
      band: source.band, library: DeniedLibrary(), failureDelay: .zero, roll: service)
    let id = UUID()
    await service.holdNextAdd()
    flow.download(id)
    await service.waitForHeldAdd()
    flow.download(id)
    try await Task.sleep(for: .milliseconds(100))
    let count = await service.additions
    XCTAssertEqual(count, 1)
    await service.releaseAdd()
    await until { flow.notice == .downloaded }
  }

  /// Another photo's download cannot open a second permission question.
  func testDownloadsShareOutstandingPermissionQuestion() async throws {
    let source = try fixture()
    let service = RollFixture(authorization: .notDetermined)
    let flow = RecordRollFlow(
      band: source.band, library: DeniedLibrary(), failureDelay: .zero, roll: service)
    flow.download(UUID())
    await until { flow.askingPermission }
    flow.download(UUID())
    try await Task.sleep(for: .milliseconds(100))
    let counts = await (service.additions, service.requests)
    XCTAssertEqual(counts.0, 2)
    XCTAssertEqual(counts.1, 1)
    await service.releasePermission()
    await until { !flow.askingPermission }
  }

  /// An automatic addition cannot prompt while the app is outside the foreground.
  func testAutomaticPhotosPermissionWaitsForForeground() async throws {
    let source = try fixture()
    let service = RollFixture(authorization: .notDetermined)
    let flow = RecordRollFlow(
      band: source.band, library: DeniedLibrary(), failureDelay: .zero, roll: service)
    flow.setContext(foreground: false, cameraPresented: false)
    flow.savedAndLanded(UUID())
    try await Task.sleep(for: .milliseconds(100))
    let counts = await (service.additions, service.requests)
    XCTAssertEqual(counts.0, 1)
    XCTAssertEqual(counts.1, 0)
    flow.setContext(foreground: true, cameraPresented: false)
    await until { flow.askingPermission }
    await service.releasePermission()
    await until { !flow.askingPermission }
  }

  /// Reads a live pinned sheet from the record flow's authenticated test store.
  private func mealSheet(
    _ flow: RecordFlow, now: @escaping @Sendable () -> Int64 = { RecordClock.milliseconds() },
    beforeWrite: @escaping @MainActor () async throws -> Void = {}
  ) async throws -> RecordMealFlow {
    let value = try await flow.band.storage.recordSnapshot(
      .init(
        nowMs: RecordClock.milliseconds(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: true))
    flow.band.snapshot = value
    return RecordMealFlow(
      meal: try XCTUnwrap(value.meal), snapshot: value, band: flow.band,
      resolver: FixedRegionResolver(), now: now, beforeWrite: beforeWrite)
  }

  /// Takes one fixed frame and returns its durable identity.
  private func take(_ model: CameraModel, in flow: RecordFlow) async throws -> CaptureContext {
    model.take()
    await until { model.phase == .finished }
    return try XCTUnwrap(flow.draft).capture.context
  }

  /// Confirms that discard removed the protected original, even after a retake.
  private func assertDiscarded(_ capture: CaptureContext, in flow: RecordFlow) async throws {
    do {
      let url = try await flow.band.storage.originalURL(for: capture)
      XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    } catch {
      // The storage layer can reject the old path before checking the file.
    }
  }

  /// Builds this test's database and a valid small image without accessing an account or Photos.
  private func fixture(
    resolver: any RegionResolving = FixedRegionResolver(),
    library: any RecordPhotoLibrary = DeniedLibrary(),
    before: @escaping @MainActor (RecordFlow.Operation) async throws -> Void = { _ in }
  ) throws -> RecordFlow {
    let id = UUID().uuidString.lowercased()
    let folder = URL.temporaryDirectory.appending(path: id)
    let files = SQLiteAccountFiles(folder: folder)
    let ticket = SessionTicket(accountId: id, sessionId: id, generation: 1)
    let account = RememberedAccount(
      ticket: ticket, subject: "fixture", email: "test@example.invalid", signedInAt: .now)
    let database = try XCTUnwrap(
      try files.create(build: 1, at: .now, restoring: account) as? SQLiteAccountDatabase)
    let storage = database.recordStorage(ticket: ticket, build: .init(version: "1", number: 1))
    let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40))
      .jpegData(withCompressionQuality: 0.9) { _ in }
    let photo = CapturedPhoto(
      bytes: image, uniqueID: 1, stamp: ShutterStamp(), format: .jpeg,
      dimensions: .init(width: 40, height: 40), rotationAngle: 0)
    return RecordFlow(
      band: .init(storage: storage), resolver: resolver, fixed: photo, photoLibrary: library,
      rollFailureDelay: .zero, locationDriver: LocationFixture(), before: before)
  }

  /// Starts the fixed finder and drives its frame notification by hand.
  private func open(_ flow: RecordFlow) async throws -> CameraModel {
    await flow.recover()
    await flow.openCamera()
    let camera = try XCTUnwrap(flow.camera)
    camera.setActive(true)
    await ready(camera)
    return camera
  }

  /// Presents the fixed frame after the asynchronous capacity check.
  private func ready(_ camera: CameraModel) async {
    await until {
      camera.didDrawFrame()
      return camera.canShoot
    }
  }

  /// Yields while in-process storage or camera work completes.
  private func until(_ condition: () -> Bool) async {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while !condition() && ContinuousClock.now < end {
      try? await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertTrue(condition())
  }

  private final class LocationFixture: LocationDriving {
    /// Keeps permission presentation out of the test process.
    func requestWhenInUse() {}
    /// Keeps synthetic tracker input independent of Core Location.
    func apply(_ demand: LocationDemand) {}
  }

  private actor HeldResolver: RegionResolving {
    private var waiting: CheckedContinuation<Void, Never>?
    private var reader: CheckedContinuation<Void, Never>?

    /// The finder cannot complete its look-up until this test releases it.
    func region(_ location: CaptureLocation) async -> Region? {
      await withCheckedContinuation {
        waiting = $0
        reader?.resume()
        reader = nil
      }
      return nil
    }

    /// Synchronizes the exposure with the in-flight name lookup.
    func waitForLookup() async {
      if waiting == nil { await withCheckedContinuation { reader = $0 } }
    }

    /// Releases the lookup after the camera has protected the shot.
    func release() {
      waiting?.resume()
      waiting = nil
    }
  }

  private actor PermissionLibrary: RecordPhotoLibrary {
    private var released = false
    private var reading: CheckedContinuation<Void, Never>?
    private(set) var requests = 0

    /// Holds the first authorization reply until the next finder is visible.
    func authorization() async -> RecordRollAuthorization {
      if !released { await withCheckedContinuation { reading = $0 } }
      return requests == 0 ? .notDetermined : .denied
    }

    /// Counts permission prompts without invoking the OS.
    func requestAuthorization() async -> RecordRollAuthorization {
      requests += 1
      return .denied
    }

    /// Rejects a write because the test never grants permission.
    func add(
      _ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void
    ) async throws -> String { throw RecordStoreError.unavailable }

    /// Lets the flow learn that permission is required.
    func releaseAuthorization() {
      released = true
      reading?.resume()
      reading = nil
    }
  }

  private actor DownloadLibrary: RecordPhotoLibrary {
    private(set) var additions = 0

    /// Models an authorized library without touching the system's photo collection.
    func authorization() async -> RecordRollAuthorization { .allowed }
    /// Returns the test authorization without an OS question.
    func requestAuthorization() async -> RecordRollAuthorization { .allowed }

    /// Completes each explicit request under a different stub asset ID.
    func add(
      _ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void
    ) async throws -> String {
      additions += 1
      let identifier = UUID().uuidString
      placeholder(identifier)
      return identifier
    }
  }

  private actor RollFixture: RecordRollManaging {
    private var authorization: RecordRollAuthorization
    private var lastID: UUID?
    private var holdAdd = false
    private var adding: CheckedContinuation<Void, Never>?
    private var awaitingAdd: CheckedContinuation<Void, Never>?
    private var prompts: [CheckedContinuation<Void, Never>] = []
    private(set) var additions = 0
    private(set) var requests = 0

    /// Sets the permission state before any job.
    init(authorization: RecordRollAuthorization) { self.authorization = authorization }

    /// Returns permission state without the real service's storage deduplication.
    func add(photoID: UUID, intent: RecordRollIntent) async throws -> RecordRollOutcome {
      additions += 1
      lastID = photoID
      if holdAdd {
        holdAdd = false
        await withCheckedContinuation {
          adding = $0
          awaitingAdd?.resume()
          awaitingAdd = nil
        }
      }
      return authorization == .allowed ? .written(localID: "fixture") : .permissionNeeded
    }

    /// Replays the last pending automatic job.
    func resume() async throws -> [UUID: RecordRollOutcome] {
      guard let lastID else { return [:] }
      return [lastID: try await add(photoID: lastID, intent: .automatic)]
    }

    /// Holds each prompt open so concurrent requests are observable.
    func requestPermission() async -> RecordRollAuthorization {
      requests += 1
      await withCheckedContinuation { prompts.append($0) }
      return authorization
    }

    /// Suspends the next add independently of other requests.
    func holdNextAdd() { holdAdd = true }

    /// Observes that the first call reached the fake service.
    func waitForHeldAdd() async {
      if adding == nil { await withCheckedContinuation { awaitingAdd = $0 } }
    }

    /// Releases the add after the test has attempted a duplicate.
    func releaseAdd() {
      adding?.resume()
      adding = nil
    }

    /// Grants authorization and releases every recorded prompt.
    func releasePermission() {
      authorization = .allowed
      for prompt in prompts { prompt.resume() }
      prompts.removeAll()
    }
  }

  private struct DeniedLibrary: RecordPhotoLibrary {
    /// Avoids live Photos access in all tests other than the explicit roll failure.
    func authorization() async -> RecordRollAuthorization { .denied }
    /// Never asks the system in the test process.
    func requestAuthorization() async -> RecordRollAuthorization { .denied }
    /// Rejects unexpected writes.
    func add(
      _ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void
    ) async throws -> String { throw RecordStoreError.unavailable }
  }

  private actor FailingLibrary: RecordPhotoLibrary {
    private var waiting: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var failed = false

    /// The fixed library never presents a system prompt.
    func authorization() async -> RecordRollAuthorization { .allowed }
    /// Handles the permission seam without invoking Photos.
    func requestAuthorization() async -> RecordRollAuthorization { .allowed }

    /// Fails the write only after the next camera has a chance to open.
    func add(
      _ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void
    ) async throws -> String {
      if !released { await withCheckedContinuation { waiting = $0 } }
      failed = true
      throw RecordStoreError.unavailable
    }

    /// Releases the simulated Photos operation.
    func complete() {
      released = true
      waiting?.resume()
      waiting = nil
    }
  }

  @MainActor
  private final class WriteGate {
    var enabled = true
    var continuation: CheckedContinuation<Void, Never>?

    /// Suspends a write until the test releases it.
    func wait() async {
      await withCheckedContinuation { continuation = $0 }
    }
  }
}
