import Foundation
import Testing

@testable import HONOMELocation

private let shot = Date(timeIntervalSince1970: 1_000)

/// Makes measurements with intentionally different times, precisions and separations.
private func fix(_ seconds: Double, _ meters: Double, north: Double = 0, reduced: Bool = false)
  -> CaptureLocation
{
  CaptureLocation(
    latitude: north / 111_195, longitude: 0, accuracy: meters,
    measuredAt: shot.addingTimeInterval(seconds), reduced: reduced)!
}

/// Uses the fresh window first, then precision, then distance in time from the shutter.
@Test func candidateOrder() {
  var window = FixWindow(capturedAt: shot, recent: [])
  window.offer(fix(12, 10), receivedAt: shot.addingTimeInterval(12))
  window.offer(fix(9, 80), receivedAt: shot.addingTimeInterval(12))
  window.offer(fix(-4, 80), receivedAt: shot.addingTimeInterval(12))
  #expect(window.best == fix(-4, 80))
  #expect(!window.hasFreshPreciseFix)
  window.offer(fix(8, 25), receivedAt: shot.addingTimeInterval(12))
  #expect(window.best == fix(8, 25))
  #expect(window.hasFreshPreciseFix)
}

/// Only two nearby continuous measurements permit an older cached value.
@Test func preShutterFix() {
  #expect(FixWindow(capturedAt: shot, recent: [fix(-10, 12)]).best == fix(-10, 12))
  #expect(FixWindow(capturedAt: shot, recent: [fix(-10.001, 12)]).best == nil)
  #expect(
    FixWindow(capturedAt: shot, recent: [fix(-61, 12), fix(-60, 12, north: 5)]).best
      == fix(-60, 12, north: 5))
  #expect(FixWindow(capturedAt: shot, recent: [fix(-50, 12), fix(-40, 12, north: 30)]).best == nil)
  #expect(
    FixWindow(capturedAt: shot, recent: [fix(-50, 12), fix(-40, 12)], moving: true).best == nil)
}

/// Rejects invalid coordinates, cached post-shutter deliveries and clear movement away.
@Test func locationValidityAndMovement() {
  #expect(CaptureLocation(latitude: .infinity, longitude: 0, accuracy: 1, measuredAt: shot) == nil)
  #expect(CaptureLocation(latitude: 0, longitude: 181, accuracy: 1, measuredAt: shot) == nil)
  #expect(CaptureLocation(latitude: 0, longitude: 0, accuracy: -1, measuredAt: shot) == nil)
  var window = FixWindow(capturedAt: shot, recent: [fix(-1, 50)])
  window.offer(fix(2, 10, north: 90), receivedAt: shot.addingTimeInterval(2))
  #expect(window.best == fix(-1, 50))
  window.offer(fix(-20, 2), receivedAt: shot.addingTimeInterval(2))
  #expect(window.best == fix(-1, 50))
  window.offer(fix(3, 34, north: 80), receivedAt: shot.addingTimeInterval(3))
  #expect(window.best == fix(3, 34, north: 80))
}

/// Counts only active measurement, including elapsed time if the process dies while running.
@Test func measurementBudget() throws {
  var window = FixWindow(capturedAt: shot, recent: [])
  window.resume(at: shot.addingTimeInterval(50))
  window.pause(at: shot.addingTimeInterval(54))
  #expect(window.remaining(at: shot.addingTimeInterval(100)) == 11)
  window.resume(at: shot.addingTimeInterval(100))
  let data = try JSONEncoder().encode(window)
  var restored = try JSONDecoder().decode(FixWindow.self, from: data)
  restored.pause(at: shot.addingTimeInterval(104))
  #expect(restored.remaining(at: shot.addingTimeInterval(105)) == 7)
  restored.resume(at: shot.addingTimeInterval(117))
  #expect(restored.remaining(at: shot.addingTimeInterval(119)) == 5)
  #expect(restored.expired(at: shot.addingTimeInterval(120)))
  #expect(restored.expired(at: shot.addingTimeInterval(-1)))
}

/// Applies the wall deadline to a timestamp even if the budget was paused.
@Test func measurementDeadline() {
  var window = FixWindow(capturedAt: shot, recent: [])
  window.offer(fix(120, 60), receivedAt: shot.addingTimeInterval(120))
  #expect(window.best == fix(120, 60))
  window.offer(fix(120.001, 5), receivedAt: shot.addingTimeInterval(120.001))
  #expect(window.best == fix(120, 60))
  var future = FixWindow(capturedAt: shot, recent: [])
  future.offer(fix(20, 10), receivedAt: shot.addingTimeInterval(10))
  #expect(future.best == nil)
}

/// Tracks the 6-second burst and keeps reduced accuracy unchanged.
@Test func activityAccuracy() {
  #expect(
    LocationDemand.select(allowed: false, reduced: false, active: true, requested: true, fine: true)
      == .off)
  #expect(
    LocationDemand.select(allowed: true, reduced: false, active: false, requested: true, fine: true)
      == .off)
  #expect(
    LocationDemand.select(allowed: true, reduced: false, active: true, requested: false, fine: true)
      == .off)
  #expect(
    LocationDemand.select(allowed: true, reduced: true, active: true, requested: true, fine: true)
      == .reduced)
  #expect(
    LocationDemand.select(allowed: true, reduced: false, active: true, requested: true, fine: false)
      == .coarse)
  #expect(
    LocationDemand.select(allowed: true, reduced: false, active: true, requested: true, fine: true)
      == .fine)
}

/// Fixed answers can be replaced, including a valid location without a region name.
@Test func regionBoundary() async {
  let location = fix(0, 300, reduced: true)
  let name = "Test"
  let region = Region(
    datasetYear: 2020, areaCode: "00123", level: .municipality,
    originalName: name, label: name, dictionaryVersion: "test")
  #expect(await FixedRegionResolver(response: region).region(location) == region)
  #expect(await FixedRegionResolver(response: nil).region(location) == nil)
}

/// Records the sensor mode and any attempt to show the system's permission question.
@MainActor
private final class Driver: LocationDriving {
  var requests = 0
  var modes: [LocationDemand] = []

  /// Counts permission prompts without showing system UI.
  func requestWhenInUse() { requests += 1 }

  /// Records the sensor configuration as the tracker changes it.
  func apply(_ demand: LocationDemand) { modes.append(demand) }
}

/// Keeps time and observed state deterministic in coordinator tests.
@MainActor
private final class Scenario {
  let driver = Driver()
  var wall = shot
  var elapsed: TimeInterval = 0
  var states: [UUID: LocationStatus] = [:]
  var stateChanged: ((UUID, LocationStatus) -> Void)?
  var checkpoints: [UUID: FixWindow] = [:]
  lazy var tracker = LocationTracker(
    driver: driver, resolver: FixedRegionResolver(response: nil),
    time: { [unowned self] in .init(wall: wall, uptime: elapsed) },
    onState: { [unowned self] id, status in
      states[id] = status
      stateChanged?(id, status)
    },
    onCheckpoint: { [unowned self] id, checkpoint in checkpoints[id] = checkpoint })

  /// Advances both clocks and runs scheduled transitions without real delays.
  func advance(_ seconds: Double) {
    wall = wall.addingTimeInterval(seconds)
    elapsed += seconds
    tracker.refresh()
  }
}

/// Defers the question until a preview and limits it to one per preview.
@Test @MainActor func permissionTiming() {
  let s = Scenario()
  let id = UUID()
  s.tracker.setForeground(true)
  s.tracker.setCameraOpen(true)
  s.tracker.shutter(id: id, at: shot)
  #expect(s.states[id] == .pending)
  #expect(s.driver.requests == 0)
  #expect(s.driver.modes.last ?? .off == .off)
  s.tracker.preview(id: id)
  s.tracker.preview(id: id)
  #expect(s.driver.requests == 1)
  s.advance(40)
  #expect(s.checkpoints[id]?.remaining(at: s.wall) == 15)
  s.tracker.authorizationChanged(.denied, reduced: false)
  #expect(s.states[id] == .denied)
  s.tracker.setForeground(false)
  s.advance(10)
  s.tracker.authorizationChanged(.allowed, reduced: true)
  s.tracker.setForeground(true)
  #expect(s.states[id] == .pending)
  #expect(s.driver.modes.last == .reduced)
  #expect(s.checkpoints[id]?.remaining(at: s.wall) == 15)
}

/// Camera-only readings downshift, shutter readings restart, and removal ends the pending search.
@Test @MainActor func cancelAndDownshift() {
  let s = Scenario()
  let id = UUID()
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.setForeground(true)
  #expect(s.driver.modes.last ?? .off == .off)
  s.tracker.setCameraOpen(true)
  #expect(s.driver.modes.last == .fine)
  s.advance(6)
  #expect(s.driver.modes.last == .coarse)
  s.tracker.shutter(id: id, at: s.wall)
  #expect(s.driver.modes.last == .fine)
  s.tracker.setCameraOpen(false)
  #expect(s.driver.modes.last == .fine)
  s.tracker.cancel(id: id)
  #expect(s.checkpoints[id] == nil)
  #expect(s.driver.modes.last == .off)
  s.tracker.receive([fix(6, 10)], moving: false)
  #expect(s.states[id] == .pending)
}

/// Preserves the wall limit across background and resumes an unfinished item on the strip.
@Test @MainActor func restoredMeasurement() {
  let s = Scenario()
  let id = UUID()
  var checkpoint = FixWindow(capturedAt: shot, recent: [])
  checkpoint.resume(at: shot)
  s.advance(10)
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.restore(id: id, window: checkpoint)
  s.tracker.setForeground(true)
  #expect(s.driver.modes.last == .fine)
  #expect(s.checkpoints[id]?.remaining(at: s.wall) == 5)
  s.advance(5)
  #expect(s.states[id] == .unavailable)
  #expect(s.driver.modes.last == .off)
}

/// Ends measurement when the wall clock changes while preserving a previously valid location.
@Test @MainActor func clockJump() {
  let s = Scenario()
  let id = UUID()
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.setForeground(true)
  s.tracker.shutter(id: id, at: shot)
  s.wall.addTimeInterval(60)
  s.tracker.receive([fix(60, 10)], moving: false)
  #expect(s.states[id] == .unavailable)
}

/// Cancelled region work must not publish a late fix after the draft has been discarded.
@Test @MainActor func cancelledLookup() async {
  let s = Scenario()
  let id = UUID()
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.setForeground(true)
  s.tracker.shutter(id: id, at: shot)
  s.tracker.receive([fix(0, 10)], moving: false)
  s.tracker.cancel(id: id)
  for _ in 0..<5 { await Task.yield() }
  #expect(s.states[id] == .pending)
  #expect(s.checkpoints[id] == nil)
}

/// Retains a more precise fix anywhere in the fresh window, even after two newer readings.
@Test @MainActor func finderRetainsBestFreshFix() {
  let s = Scenario()
  let id = UUID()
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.setForeground(true)
  s.tracker.setCameraOpen(true)
  let best = fix(-8, 18)
  s.tracker.receive([best, fix(-3, 80), fix(-1, 70)], moving: false)
  s.tracker.shutter(id: id, at: shot)
  #expect(s.checkpoints[id]?.best == best)
  #expect(s.checkpoints[id]?.isResolving == true)
}

/// A dismissed question cannot block the next preview, and waiting never extends wall time.
@Test @MainActor func expiredQuestionCanBeAskedAgain() {
  let s = Scenario()
  let first = UUID()
  let second = UUID()
  s.tracker.setForeground(true)
  s.tracker.shutter(id: first, at: s.wall)
  s.tracker.preview(id: first)
  s.advance(121)
  #expect(s.states[first] == .unavailable)
  #expect(s.checkpoints[first] == nil)
  s.tracker.shutter(id: second, at: s.wall)
  s.tracker.preview(id: second)
  #expect(s.driver.requests == 2)
}

/// A withdrawn draft cannot be reinserted by a reentrant state callback.
@Test @MainActor func cancelFromStateCallback() {
  let s = Scenario()
  let id = UUID()
  s.tracker.setForeground(true)
  s.tracker.authorizationChanged(.denied, reduced: false)
  s.tracker.shutter(id: id, at: s.wall)
  s.stateChanged = { candidate, status in
    if candidate == id, status == .pending { s.tracker.cancel(id: id) }
  }
  s.tracker.authorizationChanged(.allowed, reduced: false)
  #expect(s.checkpoints[id] == nil)
  #expect(s.driver.modes.last ?? .off == .off)
}

/// Distant measurements in time do not establish that the device stayed put.
@Test func stationarySamplesMustBeConsecutive() {
  let window = FixWindow(capturedAt: shot, recent: [fix(-59, 10), fix(-25, 10)])
  #expect(window.best == nil)
}

/// Each item retains its own elapsed budget across a shared suspension.
@Test @MainActor func overlappingWindowsAcrossBackground() {
  let s = Scenario()
  let first = UUID()
  let second = UUID()
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.setForeground(true)
  s.tracker.shutter(id: first, at: s.wall)
  s.advance(4)
  s.tracker.shutter(id: second, at: s.wall)
  s.advance(3)
  s.tracker.setForeground(false)
  s.advance(20)
  #expect(s.checkpoints[first]?.remaining(at: s.wall) == 8)
  #expect(s.checkpoints[second]?.remaining(at: s.wall) == 12)
  s.tracker.setForeground(true)
  s.advance(8)
  #expect(s.states[first] == .unavailable)
  #expect(s.states[second] == .pending)
  s.advance(4)
  #expect(s.states[second] == .unavailable)
}

/// A backward wall-clock jump ends a pending measurement on both items.
@Test @MainActor func backwardsClock() {
  let s = Scenario()
  let id = UUID()
  s.tracker.authorizationChanged(.allowed, reduced: false)
  s.tracker.setForeground(true)
  s.tracker.shutter(id: id, at: s.wall)
  s.wall.addTimeInterval(-5)
  s.tracker.refresh()
  #expect(s.states[id] == .unavailable)
  #expect(s.checkpoints[id] == nil)
}
