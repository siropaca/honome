import CoreImage
import Foundation
import HONOMEAPI
import HONOMECamera
import HONOMEDomain
import HONOMELocation
import HONOMEShell
import HONOMEStore
import Observation
import SwiftUI
import os

/// Coordinates the camera, drawn selection and the authenticated storage boundary for one window.
@MainActor @Observable
final class RecordFlow {
  let band: RecordBandModel
  var camera: CameraModel?
  var showingCamera = false
  var showingPlace = false
  var draft: RecordDraft?
  var projection: RecordSnapshot?
  var placeLabel = String(localized: .placeNone)
  var intent = RecordPreviewIntent()
  var blocked = false
  var saveFailed = false
  var resumed = false
  var locationState: LocationStatus?
  var areaOption: RecordPlace?
  var libraryNotice: LibraryNotice?
  var flightImages: [UUID: FlightImage] = [:]
  var flights = RecordFlights()
  var origin: CGRect = .zero
  var online = true
  var reduceMotion = false
  private var finderPosition: CapturePosition?
  private var draftContext: CaptureContext?
  private var newMealID = RecordClock.id()
  private var projectionTask: Task<Void, Never>?
  private var roll: RecordCameraRoll?
  private var install: UUID?
  private var recovered: [RecordDraft] = []
  private var previousCapture: CaptureContext?
  private var resumingRoll = false
  private var resumeRollPending = false
  private var downloadTask: Task<Void, Never>?
  private var pendingFlight: PendingFlight?
  private var opening = false
  private var lastSaveAt: ContinuousClock.Instant?
  private var loadingRecovery = false
  private var startedRecovery = false
  private var screenVisible = false
  private var active = false
  private let driver = DeviceLocationDriver()
  private let resolver: any RegionResolving
  private var finderFix: CaptureLocation?
  private var tracker: LocationTracker?
  private var locationAuthorization: LocationAuthorization = .undetermined
  private var buffered: [UUID: [LocationEvent]] = [:]
  private var attached: Set<UUID> = []
  private var writers: [UUID: Task<Void, Never>] = [:]
  private let logger = Logger(subsystem: "HONOME", category: "RecordFlow")

  enum LibraryNotice: Equatable { case downloaded, denied, failed }
  private enum LocationEvent: Sendable {
    case checkpoint(FixWindow)
    case result(LocationStatus, Int64)
  }

  struct FlightImage: Identifiable {
    let id: UUID
    let image: CIImage
    let from: CGRect
    let to: CGRect
  }

  private struct PendingFlight {
    let image: CIImage?
    let photoID: UUID
    let origin: CGRect
    let savedAt: ContinuousClock.Instant
  }

  private var storage: RecordStorage { band.storage }
  var hasOpenedBefore: Bool { band.snapshot?.meal != nil }
  var locationIsUndetermined: Bool { locationAuthorization == .undetermined }
  var locationIsDenied: Bool { locationAuthorization == .denied }

  /// Installs the regular camera entry beside the existing development camera entry.
  init(band: RecordBandModel, resolver: any RegionResolving = FixedRegionResolver()) {
    self.band = band
    self.resolver = resolver
    band.startCamera = { [weak self] in
      Task { await self?.openCamera() }
    }
    let tracker = LocationTracker(
      driver: driver, resolver: resolver,
      onState: { [weak self] id, state in self?.receivedLocation(id, state: state) },
      onCheckpoint: { [weak self] id, value in
        guard let value else { return }
        self?.enqueue(.checkpoint(value), id: id)
      },
      onFinderLocation: { [weak self] value in
        self?.finderFix = value
        self?.finderPosition = value.map(Self.position)
        if self?.draft == nil { self?.updateFinderProjection() }
      })
    self.tracker = tracker
    driver.attach(tracker)
  }

  /// Restores durable drafts once per account window, before offering another shutter.
  func recover() async {
    guard !startedRecovery, !loadingRecovery, !Task.isCancelled else { return }
    loadingRecovery = true
    defer { loadingRecovery = false }
    do {
      install = try await storage.recordInstallID()
      let result = try await storage.recoverOnLaunch()
      guard !Task.isCancelled else { return }
      recovered = result.drafts
      for job in try await storage.locationJobs(atMs: RecordClock.milliseconds()) {
        attached.insert(job.itemID)
        tracker?.restore(id: job.itemID, window: job.window)
      }
      roll = try? await RecordCameraRoll.current(storage: storage, library: PhotoKitRecordLibrary())
      startedRecovery = true
      if !recovered.isEmpty { await openCamera() }
      resumeRollPending = roll != nil
      resumePhotosIfPossible()
    } catch {
      if !Task.isCancelled { logger.error("Record recovery failed") }
    }
  }

  /// Resumes the same location windows when the scene returns.
  func setScene(_ phase: ScenePhase) {
    active = phase == .active
    if active {
      driver.publishAuthorization()
      switch CLLocationPermission.current {
      case .undetermined: locationAuthorization = .undetermined
      case .allowed: locationAuthorization = .allowed
      case .denied: locationAuthorization = .denied
      }
    }
    tracker?.setForeground(active)
    if active, screeningFinder { updateFinderProjection() }
    resumePhotosIfPossible()
  }

  /// Opens the live finder or resumes the next protected draft.
  func openCamera() async {
    guard !showingCamera, !opening, startedRecovery else { return }
    opening = true
    defer { opening = false }
    band.clearNotice()
    draft = nil
    draftContext = nil
    projection = nil
    intent = .init()
    saveFailed = false
    resumed = false
    libraryNotice = nil
    locationState = nil
    areaOption = nil
    newMealID = RecordClock.id()
    let model = makeCamera()
    camera = model
    if let first = recovered.first {
      do {
        let reopened = try await storage.resumeRecordSelection(itemID: first.capture.context.itemID)
        let url = try await storage.originalURL(for: reopened.capture.context)
        guard let pixels = await RecordImages.thumbnail(url, maxPixels: 3072) else {
          throw RecordStoreError.unavailable
        }
        recovered.removeFirst()
        draft = reopened
        draftContext = reopened.capture.context
        intent = try reopened.previewIntent()
        resumed = true
        model.showRecoveredRecord(pixels)
        project(capture: reopened.capture.context, editing: true)
      } catch {
        logger.error("Protected preview could not be reopened")
        return
      }
    } else {
      updateFinderProjection()
    }
    showingCamera = true
  }

  /// Tracks the visible finder and asks location only after a protected preview can be seen.
  func cameraChanged(_ phase: CameraModel.Phase) {
    screenVisible = showingCamera
    tracker?.setCameraOpen(screeningFinder)
    if phase == .finished, let id = draftContext?.itemID {
      tracker?.preview(id: id)
    }
    if phase == .ready {
      updateFinderProjection()
      if let lastSaveAt {
        let duration = lastSaveAt.duration(to: .now).components
        logger.notice(
          "record_save_to_next_ready_ms=\(Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15)"
        )
        self.lastSaveAt = nil
      }
    }
  }

  /// Records the exposure frame for the animation back to the strip.
  func updateOrigin(_ box: CGRect) { origin = box }

  /// Preserves a protected draft when an external dismissal closes the camera.
  func cameraDismissed() {
    screenVisible = false
    tracker?.setCameraOpen(false)
    if let context = draftContext {
      tracker?.dismissPreview(id: context.itemID)
      if let draft, !recovered.contains(where: { $0.capture.context.itemID == context.itemID }) {
        recovered.insert(draft, at: 0)
      }
    }
    camera = nil
    projectionTask?.cancel()
    if let pendingFlight { landOrFly(pendingFlight) }
    pendingFlight = nil
    resumePhotosIfPossible()
  }

  /// Closes the finder and finalizes an explicit decision to leave the previous photo.
  func closeFinder() {
    guard !blocked else { return }
    guard let previousCapture else {
      showingCamera = false
      return
    }
    blocked = true
    Task {
      defer { blocked = false }
      do {
        try await storage.discardRecordSelection(capture: previousCapture)
        self.previousCapture = nil
        showingCamera = false
      } catch {
        logger.error("Previous photo could not be discarded")
      }
    }
  }

  /// Changes the explicit meal switch, always asking the store for the next displayed value.
  func selectMeal(new: Bool, shown: RecordSaveView?) {
    let keep = new && intent.selectedPlace == nil ? shown?.place : intent.selectedPlace
    changeIntent(.init(mode: new ? .new : .join, selectedPlace: keep, surface: intent.surface))
  }

  /// Changes the selected place while preserving the explicit meal switch.
  func selectPlace(_ place: RecordPlace) {
    changeIntent(
      .init(
        mode: intent.mode, selectedPlace: place, surface: draft == nil ? .camera : .preview))
    showingPlace = false
  }

  /// Reads only the names applicable to the location of this finder or preview.
  func shopOffers(_ query: String) async throws -> RecordShopOffers {
    let search: RecordShopSearch =
      draftContext.map { .preview($0.itemID) } ?? .camera(finderPosition)
    return try await storage.previousShops(search: search, query: query)
  }

  /// Saves the exact value drawn by the current button, without projecting it again.
  func save(shown: RecordSaveView) {
    guard !blocked, let context = draft?.capture.context, shown.itemID == context.itemID else {
      return
    }
    blocked = true
    saveFailed = false
    let image = camera?.still ?? camera?.frames?.latest
    let from = origin
    Task {
      defer { blocked = false }
      do {
        _ = try await storage.save(capture: context, shown: shown, atMs: RecordClock.milliseconds())
        let savedAt = ContinuousClock.now
        lastSaveAt = savedAt
        if !reduceMotion { band.inFlight.insert(context.photoID) }
        pendingFlight = PendingFlight(
          image: image, photoID: context.photoID, origin: from, savedAt: savedAt)
        if case .denied? = locationState {
          enqueue(.result(.denied, RecordClock.milliseconds()), id: context.itemID)
        }
        tracker?.dismissPreview(id: context.itemID)
        draft = nil
        draftContext = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showingCamera = false }
      } catch {
        saveFailed = true
        project(capture: context, editing: true)
      }
    }
  }

  /// Keeps the protected photo until a replacement is safe or the finder is closed.
  func retake() {
    guard !blocked, let camera, let context = draftContext else { return }
    blocked = true
    Task {
      defer { blocked = false }
      do {
        if draft == nil {
          try await storage.discardRecordSelection(capture: context)
        } else {
          try await storage.keepRecordForRetake(itemID: context.itemID)
          previousCapture = context
        }
        tracker?.cancel(id: context.itemID)
        buffered[context.itemID] = nil
        attached.remove(context.itemID)
        draft = nil
        draftContext = nil
        projection = nil
        intent = intent.forRetake()
        resumed = false
        saveFailed = false
        locationState = nil
        areaOption = nil
        libraryNotice = nil
        newMealID = RecordClock.id()
        camera.retakeRecord()
        updateFinderProjection()
      } catch {
        saveFailed = true
      }
    }
  }

  /// Adds a single preview photo to the camera roll on an explicit download action.
  func download() {
    guard downloadTask == nil, let id = draft?.capture.context.photoID else { return }
    downloadTask = Task {
      defer { downloadTask = nil }
      let result = await addToPhotos(id, intent: .download)
      guard draft?.capture.context.photoID == id else { return }
      switch result {
      case .written:
        libraryNotice = .downloaded
        try? await Task.sleep(for: .seconds(3))
        if draft?.capture.context.photoID == id, libraryNotice == .downloaded {
          libraryNotice = nil
        }
      case .denied: libraryNotice = .denied
      case .failed, .unavailable: libraryNotice = .failed
      default: break
      }
    }
  }

  private var screeningFinder: Bool { screenVisible && camera?.phase == .ready }

  /// Creates the same AVFoundation camera used by the developer screen, with a durable sink.
  private func makeCamera() -> CameraModel {
    let storage = self.storage
    #if INTERNAL && targetEnvironment(simulator)
      let fixed = DeveloperCamera.fixture()
    #else
      let fixed: CapturedPhoto? = nil
    #endif
    return CameraModel(
      protector: RecordCaptureSink { [weak self] photo in
        guard let self else { throw RecordStoreError.unavailable }
        try await protect(photo)
      }, fixed: fixed,
      checkCapacity: {
        #if INTERNAL && targetEnvironment(simulator)
          if ProcessInfo.processInfo.arguments.contains("-record-storage-full") { return false }
        #endif
        return (try? await storage.requireCaptureSpace()) != nil
      },
      shutterPressed: { [weak self] stamp in self?.shutter(stamp) },
      shotFailed: { [weak self] in self?.failedShutter() })
  }

  /// Allocates IDs and starts the location window at the camera's shutter timestamp.
  private func shutter(_ stamp: ShutterStamp) {
    let context = captureContext(stamp, position: nil)
    draftContext = context
    buffered[context.itemID] = []
    tracker?.shutter(id: context.itemID, at: stamp.date)
    let fixes = buffered[context.itemID]?.compactMap { event -> CaptureLocation? in
      if case .checkpoint(let window) = event { return window.best }
      return nil
    }
    if let fix = fixes?.last {
      draftContext = captureContext(
        stamp, position: Self.position(fix), ids: (context.itemID, context.photoID))
    }
  }

  /// Clears a failed exposure without altering the person's camera choices.
  private func failedShutter() {
    if let id = draftContext?.itemID {
      tracker?.cancel(id: id)
      buffered[id] = nil
    }
    draftContext = nil
  }

  /// Publishes the original and then attaches any measurement already delivered for this shutter.
  private func protect(_ photo: CapturedPhoto) async throws {
    guard let context = draftContext else { throw RecordStoreError.unavailable }
    let protected = try await storage.protect(photo.bytes, capture: context, intent: intent)
    draft = protected
    if let previousCapture {
      do {
        try await storage.discardRecordSelection(capture: previousCapture)
        self.previousCapture = nil
      } catch {
        logger.error("Replaced photo could not be discarded")
      }
    }
    attached.insert(context.itemID)
    let waiting = buffered.removeValue(forKey: context.itemID) ?? []
    for event in waiting { write(event, id: context.itemID) }
    project(capture: context, editing: true)
  }

  /// Refreshes the store's camera projection as the finder position or visible choice changes.
  private func updateFinderProjection() {
    guard draftContext == nil, camera != nil else { return }
    let context = captureContext(ShutterStamp(), position: finderPosition)
    project(capture: context, editing: false)
  }

  /// Projects and observes the selection associated with this exact view request.
  private func project(capture: CaptureContext, editing: Bool) {
    projectionTask?.cancel()
    let finderFix = editing ? nil : self.finderFix
    let selection = editing ? nil : intent
    let locating = !editing && locationAuthorization == .allowed && finderFix == nil
    let newMealID = self.newMealID
    let online = self.online
    projectionTask = Task { [weak self, resolver, storage] in
      let region: Region?
      if let finderFix { region = await resolver.region(finderFix) } else { region = nil }
      guard !Task.isCancelled else { return }
      let input = RecordPreviewRequest(
        capture: capture, newMealID: newMealID, cameraIntent: selection,
        finderRegion: region, finderLocating: locating)
      let request = RecordReadRequest(
        nowMs: RecordClock.milliseconds(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: online, preview: input)
      do {
        for try await value in try await storage.observeRecords(request) {
          guard !Task.isCancelled, let self else { return }
          let label = await label(
            for: value.preview?.place, locating: value.previewLocating && !locationIsDenied)
          let area = try? await storage.recordAreaOption(
            itemID: editing ? capture.itemID : nil, finderRegion: region)
          guard !Task.isCancelled else { return }
          areaOption = area
          projection = value
          placeLabel = label
        }
      } catch {}
    }
  }

  /// Persists an explicit change before drawing the new selection.
  private func changeIntent(_ next: RecordPreviewIntent) {
    guard !blocked else { return }
    if let draft {
      blocked = true
      projection = nil
      Task {
        defer { blocked = false }
        do {
          let context = draft.capture.context
          self.draft = try await storage.changeRecordSelection(
            itemID: context.itemID, from: intent, to: next)
          intent = next
          project(capture: context, editing: true)
        } catch {
          saveFailed = true
          project(capture: draft.capture.context, editing: true)
        }
      }
    } else {
      intent = next
      updateFinderProjection()
    }
  }

  /// Resolves a shop's display name without re-running meal or place rules.
  private func label(for place: RecordPlace?, locating: Bool) async -> String {
    switch place {
    case .shop(let id):
      (try? await storage.recordShopLabel(id: id)) ?? String(localized: .placeNone)
    case .newShop(_, let text): text
    case .home: String(localized: .placeHome)
    case .region(let region): region.label
    case nil, .some(.none): String(localized: locating ? .placeLocating : .placeNone)
    }
  }

  /// Snapshots the clock and location without deriving a meal or place.
  private func captureContext(
    _ stamp: ShutterStamp, position: CapturePosition?, ids: (UUID, UUID)? = nil
  ) -> CaptureContext {
    let at = RecordClock.milliseconds(stamp.date)
    return CaptureContext(
      itemID: ids?.0 ?? RecordClock.id(at: at), photoID: ids?.1 ?? RecordClock.id(at: at), atMs: at,
      offsetMinutes: stamp.offsetMinutes, timeZone: stamp.zone, position: position,
      appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      build: (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(
        Int.init),
      installID: install)
  }

  /// Passes the measured values to the metadata boundary.
  private static func position(_ fix: CaptureLocation) -> CapturePosition {
    CapturePosition(
      point: .init(lat: fix.latitude, lon: fix.longitude, accuracyM: fix.accuracy),
      measuredAtMs: RecordClock.milliseconds(fix.measuredAt), source: .device, reduced: fix.reduced)
  }

  /// Keeps the active preview in sync with the tracker and persists terminal answers.
  private func receivedLocation(_ id: UUID, state: LocationStatus) {
    if id == draftContext?.itemID {
      locationState = state
      if case .denied = state {
        if projection?.preview?.place == nil {
          placeLabel = String(localized: .placeNone)
        }
        // A return from Settings can still finish the same protected preview's window.
        return
      }
    }
    switch state {
    case .pending: break
    case .denied, .unavailable, .located:
      enqueue(.result(state, RecordClock.milliseconds()), id: id)
    }
  }

  /// Holds early answers until the draft exists, so a quick fix does not get lost.
  private func enqueue(_ event: LocationEvent, id: UUID) {
    if attached.contains(id) {
      write(event, id: id)
    } else if buffered[id] != nil {
      buffered[id, default: []].append(event)
    }
  }

  /// Preserves per-item location event order across actor hops.
  private func write(_ event: LocationEvent, id: UUID) {
    let previous = writers[id]
    writers[id] = Task { [storage] in
      _ = await previous?.value
      switch event {
      case .checkpoint(let window):
        try? await storage.checkpointLocation(itemID: id, window: window)
      case .result(let state, let now):
        try? await storage.finishLocation(itemID: id, status: state, atMs: now)
      }
    }
  }

  /// Resumes only an already requested Photos job, away from the first-location prompt.
  private func resumePhotosIfPossible() {
    guard resumeRollPending, !resumingRoll, active, !showingCamera, let roll else { return }
    resumingRoll = true
    Task {
      defer { resumingRoll = false }
      guard var outcomes = try? await roll.resume() else { return }
      if outcomes.values.contains(.permissionNeeded) {
        guard active, !showingCamera else { return }
        _ = await roll.requestPermission()
        outcomes = (try? await roll.resume()) ?? [:]
      }
      resumeRollPending = false
      if outcomes.values.contains(where: { if case .failed = $0 { true } else { false } }) {
        band.say(.rollFailed)
      }
    }
  }

  /// Asks Photos only on the explicit download or after the print has landed.
  private func addToPhotos(_ photoID: UUID, intent: RecordRollIntent) async -> RecordRollOutcome {
    guard let roll else { return .unavailable }
    do {
      let first = try await roll.add(photoID: photoID, intent: intent)
      if first == .permissionNeeded {
        _ = await roll.requestPermission()
        return try await roll.add(photoID: photoID, intent: intent)
      }
      return first
    } catch { return .failed(uncertain: false) }
  }

  /// Lands immediately under Reduce Motion, otherwise publishes a noninteractive moving print.
  private func landOrFly(_ flight: PendingFlight) {
    let id = flight.photoID
    let target = band.printFrame
    if let image = flight.image, !target.isEmpty, !flight.origin.isEmpty,
      flights.start(id, reduceMotion: reduceMotion) == .animate
    {
      flightImages[id] = FlightImage(id: id, image: image, from: flight.origin, to: target)
      Task {
        try? await Task.sleep(for: .milliseconds(500))
        guard flights.land(id) else { return }
        flightImages[id] = nil
        landed(flight)
      }
    } else {
      landed(flight)
    }
  }

  /// Shows the confirmation, queues the camera-roll addition and plays the landing haptic.
  private func landed(_ flight: PendingFlight) {
    band.inFlight.remove(flight.photoID)
    let elapsed = flight.savedAt.duration(to: .now).components
    logger.notice(
      "record_landing_ms=\(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)")
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    band.say(.kept, untilPermission: true)
    Task {
      let result = await addToPhotos(flight.photoID, intent: .automatic)
      if band.notice == .kept { band.expireNotice() }
      if case .failed = result {
        do { try await Task.sleep(for: .seconds(4)) } catch { return }
        band.say(.rollFailed)
      }
    }
  }
}

/// Crosses from the camera's protection callback back to its owning record session.
private struct RecordCaptureSink: CaptureProtecting {
  let operation: @MainActor @Sendable (CapturedPhoto) async throws -> Void

  /// Hands the original bytes to the owner of the current capture.
  func protect(_ photo: CapturedPhoto) async throws { try await operation(photo) }
}
