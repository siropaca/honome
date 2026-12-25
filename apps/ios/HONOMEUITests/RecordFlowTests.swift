import HONOMECamera
import HONOMEDomain
import HONOMELocation
import HONOMEStore
import XCTest

/// Exercises the shipping record coordinator against disposable storage without a screen.
@MainActor
final class RecordFlowTests: XCTestCase {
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
    let restarted = RecordFlow(band: .init(storage: first.band.storage)) { operation in
      if operation == .reopen { throw RecordStoreError.unavailable }
    }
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
    var continuation: CheckedContinuation<Void, Never>?

    /// Suspends a write until the test releases it.
    func wait() async {
      await withCheckedContinuation { continuation = $0 }
    }
  }
}
