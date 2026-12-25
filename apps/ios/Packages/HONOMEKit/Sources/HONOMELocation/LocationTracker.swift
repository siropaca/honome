import Foundation

public enum LocationAuthorization: Equatable, Sendable { case undetermined, allowed, denied }

/// The one shared Core Location configuration needed by the active camera or pending captures.
public enum LocationDemand: Equatable, Sendable {
  case off, reduced, coarse, fine

  /// Acquires no fixes when offscreen or without permission, and never fine-tunes reduced accuracy.
  public static func select(
    allowed: Bool, reduced: Bool, active: Bool, requested: Bool, fine: Bool
  ) -> Self {
    guard allowed && active && requested else { return .off }
    if reduced { return .reduced }
    return fine ? .fine : .coarse
  }
}

/// The operating-system actions driven by the testable location coordinator.
@MainActor
public protocol LocationDriving: AnyObject {
  /// Shows the operating system's when-in-use question.
  func requestWhenInUse()
  /// Applies the shared accuracy and distance-filter settings.
  func apply(_ demand: LocationDemand)
}

/// Position is reported independently of a region's name and never gates capture or saving.
public enum LocationStatus: Equatable, Sendable {
  case pending, denied, unavailable
  case located(CaptureLocation, Region?)
}

/// Owns one foreground measurement stream and independent, cancellable windows for each shutter.
@MainActor
public final class LocationTracker {
  public struct Time: Sendable {
    public let wall: Date
    public let uptime: TimeInterval

    /// Samples wall and monotonic time together so discontinuities can be detected.
    public init(wall: Date, uptime: TimeInterval) {
      self.wall = wall
      self.uptime = uptime
    }

    /// Returns the current time without exposing a mutable clock to the tracker.
    public static func current() -> Self {
      let elapsed = origin.duration(to: .now).components
      return Self(wall: .now, uptime: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    private static let origin = ContinuousClock.now
  }

  private let driver: any LocationDriving
  private let resolver: any RegionResolving
  private let time: () -> Time
  private let onState: (UUID, LocationStatus) -> Void
  private let onCheckpoint: (UUID, FixWindow?) -> Void
  private let onFinderLocation: (CaptureLocation?) -> Void
  private var windows: [UUID: FixWindow] = [:]
  private var reported: [UUID: LocationStatus] = [:]
  private var lookups: [UUID: Task<Void, Never>] = [:]
  private var timer: Task<Void, Never>?
  private var recent: [CaptureLocation] = []
  private var moving = false
  private var lastTime: Time?
  private var currentPreview: UUID?
  private var requestedPreview: UUID?
  private var requestingPermission = false
  private var finderFineUntil: Date?
  private var demand: LocationDemand = .off
  private var authorization: LocationAuthorization = .undetermined
  private var reduced = false
  private var foreground = false
  private var cameraOpen = false

  /// The owner persists checkpoints and applies final results to the given ID.
  public init(
    driver: any LocationDriving, resolver: any RegionResolving,
    time: @escaping () -> Time = Time.current,
    onState: @escaping (UUID, LocationStatus) -> Void,
    onCheckpoint: @escaping (UUID, FixWindow?) -> Void,
    onFinderLocation: @escaping (CaptureLocation?) -> Void = { _ in }
  ) {
    self.driver = driver
    self.resolver = resolver
    self.time = time
    self.onState = onState
    self.onCheckpoint = onCheckpoint
    self.onFinderLocation = onFinderLocation
  }

  deinit {
    timer?.cancel()
    for task in lookups.values { task.cancel() }
  }

  /// Starts or suspends measurement with scene activity. Re-entry collects a fresh stream.
  public func setForeground(_ active: Bool) {
    guard foreground != active else { return }
    foreground = active
    forgetFinderLocation()
    finderFineUntil = active && cameraOpen ? time().wall.addingTimeInterval(6) : nil
    refresh()
  }

  /// Opens the pre-shot stream only while the camera is able to shoot.
  public func setCameraOpen(_ open: Bool) {
    guard cameraOpen != open else { return }
    cameraOpen = open
    if !open { forgetFinderLocation() }
    finderFineUntil = open && foreground ? time().wall.addingTimeInterval(6) : nil
    refresh()
  }

  /// Updates system authorization after a reply, a settings change or allow-once expiring.
  public func authorizationChanged(_ state: LocationAuthorization, reduced: Bool) {
    let upgraded = authorization != .allowed && state == .allowed
    if authorization != state || self.reduced != reduced { forgetFinderLocation() }
    authorization = state
    self.reduced = reduced
    if state != .undetermined { requestingPermission = false }
    if upgraded && foreground && cameraOpen { finderFineUntil = time().wall.addingTimeInterval(6) }
    refresh()
  }

  /// Creates a position window from the same instant as the camera shutter without asking permission.
  public func shutter(id: UUID, at capturedAt: Date) {
    guard windows[id] == nil else { return }
    let window = FixWindow(capturedAt: capturedAt, recent: recent, moving: moving)
    windows[id] = window
    onCheckpoint(id, window)
    guard windows[id] != nil else { return }
    report(.pending, for: id)
    if foreground && cameraOpen { finderFineUntil = time().wall.addingTimeInterval(6) }
    refresh()
  }

  /// Reads the position attached to a shutter without starting another measurement.
  public func bestPosition(for id: UUID) -> CaptureLocation? { windows[id]?.best }

  /// Lets the permission question appear only after the corresponding preview is visible.
  public func preview(id: UUID) {
    guard windows[id] != nil else { return }
    if currentPreview != id { closePermissionPreview() }
    currentPreview = id
    refresh()
  }

  /// Keeps ongoing measurement after save, while limiting settings recovery to the current preview.
  public func dismissPreview(id: UUID) {
    if currentPreview == id { closePermissionPreview() }
    if authorization == .denied && windows[id]?.isResolving == false {
      finish(id, status: .denied)
    }
    refresh()
  }

  /// Restores an unfinished draft or saved item, accounting for time charged before process death.
  public func restore(id: UUID, window stored: FixWindow) {
    guard windows[id] == nil else { return }
    var window = stored
    window.pause(at: time().wall)
    windows[id] = window
    onCheckpoint(id, window)
    guard windows[id] != nil else { return }
    report(.pending, for: id)
    refresh()
  }

  /// Cancels a discarded or removed item, dropping its checkpoint and late responses.
  public func cancel(id: UUID) {
    guard windows[id] != nil else { return }
    remove(id)
    reported[id] = nil
    refresh()
  }

  /// Applies a Core Location batch to the finder and all live measurement windows.
  public func receive(_ values: [CaptureLocation], moving: Bool) {
    let current = time()
    if clockJumped(at: current) {
      refresh()
      return
    }
    let now = current.wall
    guard foreground, authorization == .allowed, demand != .off else { return }
    let valid = values.filter { $0.measuredAt <= now && $0.reduced == reduced }
      .sorted { $0.measuredAt < $1.measuredAt }
    if cameraOpen, !valid.isEmpty {
      self.moving = moving
      for value in valid where recent.last.map({ value.measuredAt > $0.measuredAt }) ?? true {
        recent.append(value)
      }
      let fresh = now.addingTimeInterval(-10)
      // Keep every candidate near the shutter and the last two for the stationary fallback.
      recent = recent.enumerated().compactMap { index, value in
        index >= recent.count - 2 || value.measuredAt >= fresh ? value : nil
      }
      if recent.contains(where: { $0.measuredAt >= fresh && $0.accuracy <= 25 }) {
        finderFineUntil = nil
      }
      if let latest = recent.last, latest.measuredAt >= fresh { onFinderLocation(latest) }
    }
    for id in Array(windows.keys) {
      guard var window = windows[id], window.startedAt != nil, !window.isResolving,
        window.remaining(at: now) > 0
      else { continue }
      let before = window
      for location in valid { window.offer(location, receivedAt: now) }
      if before != window {
        windows[id] = window
        onCheckpoint(id, window)
      }
    }
    refresh()
  }

  /// Advances permission, scheduling and measurement state to the current time.
  public func refresh() {
    let now = time()
    let jump =
      lastTime.map {
        abs(now.wall.timeIntervalSince($0.wall) - (now.uptime - $0.uptime)) > 2
      } ?? false
    lastTime = now
    if jump {
      forgetFinderLocation()
      finderFineUntil = foreground && cameraOpen ? now.wall.addingTimeInterval(6) : nil
    }
    for id in Array(windows.keys) {
      advance(id, at: now.wall, clockJump: jump)
    }
    updateDemand(at: now.wall)
    requestPermissionIfNeeded()
    schedule(at: now.wall)
  }

  /// A discontinuity invalidates measurements arriving after the current clock changed.
  private func clockJumped(at now: Time) -> Bool {
    guard let lastTime else { return false }
    return abs(now.wall.timeIntervalSince(lastTime.wall) - (now.uptime - lastTime.uptime)) > 2
  }

  /// Discards motion history when the stream has been interrupted.
  private func forgetFinderLocation() {
    recent.removeAll()
    moving = false
    onFinderLocation(nil)
  }

  /// Migrates a single checkpoint between waiting, measuring and looking up a region.
  private func advance(_ id: UUID, at now: Date, clockJump: Bool) {
    guard var window = windows[id] else { return }
    if window.isResolving {
      if let location = window.best {
        if lookups[id] == nil { resolve(id, location: location) }
      } else {
        finish(id, status: .unavailable)
      }
      return
    }
    if clockJump || window.expired(at: now) || window.hasFreshPreciseFix {
      if let location = window.best {
        window.beginResolving(at: now)
        windows[id] = window
        onCheckpoint(id, window)
        resolve(id, location: location)
      } else {
        finish(id, status: authorization == .denied ? .denied : .unavailable)
      }
      return
    }
    let before = window
    if foreground && authorization == .allowed {
      window.resume(at: now)
    } else {
      window.pause(at: now)
    }
    if before != window {
      windows[id] = window
      onCheckpoint(id, window)
    }
    guard windows[id] != nil else { return }
    if foreground && authorization == .allowed {
      report(.pending, for: id)
    } else if authorization == .denied {
      report(.denied, for: id)
    }
  }

  /// Releases the prompt guard when its preview goes away without an authorization callback.
  private func closePermissionPreview() {
    currentPreview = nil
    requestingPermission = false
  }

  /// Prevents overlapping permission prompts and repeated prompts for one preview.
  private func requestPermissionIfNeeded() {
    guard foreground, authorization == .undetermined, !requestingPermission,
      let currentPreview, windows[currentPreview]?.isResolving == false,
      currentPreview != requestedPreview
    else { return }
    requestedPreview = currentPreview
    requestingPermission = true
    driver.requestWhenInUse()
  }

  /// Gives active shutter measurements priority over the camera's lower-power search.
  private func updateDemand(at now: Date) {
    let measuring = windows.values.contains { $0.startedAt != nil && !$0.isResolving }
    let fine = measuring || (finderFineUntil.map { now < $0 } ?? false)
    let next = LocationDemand.select(
      allowed: authorization == .allowed, reduced: reduced, active: foreground,
      requested: cameraOpen || measuring, fine: fine)
    if next != demand {
      demand = next
      driver.apply(next)
    }
  }

  /// Schedules the earliest pending wall deadline, active budget or finder downshift.
  private func schedule(at now: Date) {
    timer?.cancel()
    timer = nil
    var delays = windows.values.filter { !$0.isResolving }.map { window in
      let untilDeadline = window.deadline.timeIntervalSince(now)
      return window.startedAt == nil ? untilDeadline : min(untilDeadline, window.remaining(at: now))
    }
    if foreground, cameraOpen, let finderFineUntil, finderFineUntil > now {
      delays.append(finderFineUntil.timeIntervalSince(now))
    }
    guard let delay = delays.min() else { return }
    timer = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(max(0.01, delay))) } catch { return }
      self?.refresh()
    }
  }

  /// Starts a dictionary request whose result is ignored if the item goes away.
  private func resolve(_ id: UUID, location: CaptureLocation) {
    guard windows[id] != nil else { return }
    let resolver = self.resolver
    lookups[id] = Task { [weak self] in
      let region = await resolver.region(location)
      guard !Task.isCancelled, let self, self.windows[id] != nil else { return }
      self.finish(id, status: .located(location, region))
      self.refresh()
    }
  }

  /// Forwards changed intermediate state without repeated announcements.
  private func report(_ state: LocationStatus, for id: UUID) {
    guard reported[id] != state else { return }
    reported[id] = state
    onState(id, state)
  }

  /// Gives the owner the final outcome before dropping the persisted checkpoint.
  private func finish(_ id: UUID, status: LocationStatus) {
    report(status, for: id)
    if windows[id] != nil { remove(id) }
    reported[id] = nil
  }

  /// Drops all work for the specified shutter.
  private func remove(_ id: UUID) {
    windows[id] = nil
    lookups.removeValue(forKey: id)?.cancel()
    if currentPreview == id { closePermissionPreview() }
    onCheckpoint(id, nil)
  }
}
