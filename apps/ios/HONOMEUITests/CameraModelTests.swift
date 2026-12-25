import AVFoundation
import HONOMECamera
import XCTest

/// Exercises the app's camera model in process, without launching the app or using hardware.
@MainActor
final class CameraModelTests: XCTestCase {
  /// Leaves immediately after the press while the original still needs protection.
  func testLeavingAfterShutterDoesNotCancelTheShot() async {
    let fixture = Harness()
    await fixture.open()
    fixture.model.take()
    XCTAssertEqual(fixture.session.captures, 1)
    XCTAssertEqual(fixture.checks, 1)
    fixture.model.setActive(false, keepRunning: true)
    fixture.model.setActive(false)
    XCTAssertEqual(fixture.session.stops, 0)
    fixture.session.deliver()
    await waitUntil { fixture.model.phase == .finished }
    XCTAssertEqual(fixture.session.stops, 1)
    XCTAssertEqual(fixture.sink.attempts, 1)
    XCTAssertEqual(fixture.leases, 1)
    XCTAssertEqual(fixture.releases, 1)
  }

  /// Control Center only suspends interaction; returning checks capacity again.
  func testInactiveKeepsTheFinderRunning() async {
    let fixture = Harness()
    await fixture.open()
    fixture.model.setActive(false, keepRunning: true)
    fixture.model.take()
    XCTAssertEqual(fixture.session.stops, 0)
    XCTAssertEqual(fixture.session.captures, 0)
    await fixture.open()
    XCTAssertEqual(fixture.checks, 2)
  }

  /// An interruption blocks the shutter until it ends; a media reset aborts the pending capture.
  func testInterruptionAndReset() async {
    let fixture = Harness()
    await fixture.open()
    fixture.event?(.interrupted)
    XCTAssertEqual(fixture.model.phase, .interrupted)
    fixture.model.take()
    XCTAssertEqual(fixture.session.captures, 0)
    fixture.event?(.interruptionEnded)
    await fixture.ready()
    fixture.model.take()
    let late = fixture.session.callback
    fixture.event?(.reset)
    await fixture.ready()
    late?(.success(fixture.session.shot!))
    XCTAssertEqual(fixture.failures, 1)
    XCTAssertEqual(fixture.sink.attempts, 0)
    XCTAssertEqual(fixture.session.rebuilt, 1)
    XCTAssertEqual(fixture.releases, 1)
  }

  /// A timed-out request ends once, even if its callback is delivered again.
  func testMissingReplyAndLateCompletion() async {
    let fixture = Harness()
    await fixture.open()
    fixture.model.take()
    let late = fixture.session.callback
    fixture.session.abortCapture(.timedOut)
    await fixture.ready()
    late?(.success(fixture.session.shot!))
    XCTAssertEqual(fixture.failures, 1)
    XCTAssertEqual(fixture.sink.attempts, 0)
    XCTAssertEqual(fixture.releases, 1)
  }

  /// Protection can retry the same bytes without another capture; retake opens a new finder.
  func testProtectionRetryAndImmediateRetake() async {
    let fixture = Harness()
    fixture.sink.shouldFail = true
    await fixture.open()
    fixture.model.take()
    fixture.model.take()
    XCTAssertEqual(fixture.session.captures, 1)
    fixture.session.deliver()
    await waitUntil { fixture.model.phase == .protectionFailed }
    XCTAssertEqual(fixture.releases, 1)
    fixture.sink.shouldFail = false
    fixture.model.retry()
    await waitUntil { fixture.model.phase == .finished }
    XCTAssertEqual(fixture.sink.attempts, 2)
    XCTAssertEqual(fixture.releases, 2)
    fixture.model.retake()
    fixture.model.take()
    XCTAssertEqual(fixture.session.captures, 1)
    await fixture.ready()
    fixture.model.take()
    XCTAssertEqual(fixture.session.captures, 2)
    fixture.expire?()
    await fixture.ready()
    XCTAssertEqual(fixture.releases, 3)
  }

  /// Waits for in-process async work and fails rather than spinning indefinitely.
  private func waitUntil(_ condition: @MainActor () -> Bool) async {
    let end = ContinuousClock.now.advanced(by: .seconds(2))
    while !condition() && ContinuousClock.now < end {
      try? await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertTrue(condition())
  }

  @MainActor
  private final class Harness {
    let session = StubSession()
    let sink = Sink()
    var event: (@MainActor @Sendable (CameraSession.Event) -> Void)?
    var expire: (@MainActor @Sendable () -> Void)?
    var checks = 0
    var leases = 0
    var releases = 0
    var failures = 0
    lazy var model = CameraModel(
      protector: sink,
      checkCapacity: { [unowned self] in await self.checkSpace() },
      authorization: { true },
      makeSession: { [unowned self] handler in
        self.event = handler
        return self.session
      },
      extendExecution: { [unowned self] expiration in
        self.leases += 1
        self.expire = expiration
        return { [unowned self] in self.releases += 1 }
      },
      shotFailed: { [unowned self] in self.failures += 1 })

    /// Counts capacity reads while leaving the finder available.
    func checkSpace() -> Bool {
      checks += 1
      return true
    }

    /// Activates and waits for the first visible frame.
    func open() async {
      model.setActive(true)
      await ready()
    }

    /// Simulates the first rendered frame after startup or recovery.
    func ready() async {
      let end = ContinuousClock.now.advanced(by: .seconds(2))
      while model.phase != .ready && ContinuousClock.now < end {
        model.didDrawFrame()
        try? await Task.sleep(for: .milliseconds(5))
      }
      XCTAssertEqual(model.phase, .ready)
    }
  }

  @MainActor
  private final class Sink: CaptureProtecting {
    var shouldFail = false
    var attempts = 0

    /// Counts durable-protection attempts without touching storage.
    func protect(_ photo: CapturedPhoto) async throws {
      attempts += 1
      if shouldFail { throw CameraSession.Failure.unavailable }
    }
  }

  @MainActor
  private final class StubSession: CameraSessionDriving {
    let frames = CameraFrames()
    var captures = 0
    var stops = 0
    var rebuilt = 0
    var callback: (@MainActor @Sendable (Result<CapturedPhoto, any Error>) -> Void)?
    var shot: CapturedPhoto?

    /// Reports a configured test device without opening the camera.
    func start(rebuild: Bool) async throws -> AVCaptureDevice? {
      if rebuild { rebuilt += 1 }
      return nil
    }
    /// Counts stop requests.
    func stop() { stops += 1 }
    /// Ignores zoom in the state-machine fixture.
    func zoom(_ magnification: CGFloat) {}
    /// Provides fixed diagnostic data.
    func configuration() async -> (maximum: CGFloat, diagnostic: String) { (6, "") }
    /// Stores the requested shot for explicit delivery.
    func take(
      stamp: ShutterStamp, rotation: CGFloat, flash: Bool,
      completion: @escaping @MainActor @Sendable (Result<CapturedPhoto, any Error>) -> Void
    ) {
      captures += 1
      callback = completion
      shot = CapturedPhoto(
        bytes: Data([1]), uniqueID: Int64(captures), stamp: stamp, format: .jpeg,
        dimensions: .init(width: 4, height: 3), rotationAngle: 0)
    }
    /// Ends the current request with a failure.
    func abortCapture(_ failure: CameraSession.Failure) {
      let completion = callback
      callback = nil
      completion?(.failure(failure))
    }
    /// Delivers the pending original.
    func deliver() {
      let completion = callback
      callback = nil
      if let shot { completion?(.success(shot)) }
    }
  }
}
