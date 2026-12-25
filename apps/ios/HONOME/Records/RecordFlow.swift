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
  var changeFailed = false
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
  private var downloading: Set<UUID> = []
  private var noticeExpiry: Task<Void, Never>?
  private var deferredRollFailure = false
  private var askingRollPermission = false
  private var drainingCamera: CameraModel?
  private var queuedSave: (shown: RecordSaveView, pressedAt: TimeInterval)?
  private var finderRegion: (fix: CaptureLocation, value: Region?)?
  private var pendingFlight: PendingFlight?
  private var opening = false
  private var cameraOpenAt: TimeInterval?
  private var recoveryTask: Task<Bool, Never>?
  private var startedRecovery = false
  private var screenVisible = false
  private var active = false
  private let driver: DeviceLocationDriver?
  private let fixed: CapturedPhoto?
  private let photoLibrary: any RecordPhotoLibrary
  private let rollFailureDelay: Duration
  private let before: @MainActor (Operation) async throws -> Void
  private let resolver: any RegionResolving
  private var finderFix: CaptureLocation?
  private var locationSession: RecordLocationSession?
  var tracker: LocationTracker? { locationSession?.tracker }
  private var shutterFinderFix: CaptureLocation?
  private var locationAuthorization: LocationAuthorization = .undetermined
  private let logger = Logger(subsystem: "HONOME", category: "RecordFlow")

  /// Operations whose suspension or failure can be exercised without a camera or Photos.
  enum Operation: Equatable { case recover, reopen, project, protect, discard, edit }
  enum LibraryNotice: Equatable { case downloaded, denied, failed }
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
    let pressedAt: TimeInterval
  }

  private var storage: RecordStorage { band.storage }
  var hasOpenedBefore: Bool { band.snapshot?.meal != nil }
  var locationIsUndetermined: Bool { locationAuthorization == .undetermined }
  var locationIsDenied: Bool { locationAuthorization == .denied }
  var shownForSave: RecordSaveView? {
    guard let view = projection?.preview, view.itemID == draftContext?.itemID,
      view.revision == (draft?.revision ?? 0),
      draft != nil || camera?.phase == .protecting
    else { return nil }
    return view
  }
  var areaIsLocating: Bool {
    guard areaOption == nil, !locationIsDenied else { return false }
    if let locationState { return locationState == .pending }
    if let draft { return draft.isWaitingForLocation }
    if draftContext != nil { return true }
    return locationAuthorization == .allowed && (finderFix == nil || finderRegion?.fix != finderFix)
  }

  /// Installs the regular camera entry beside the existing development camera entry.
  init(
    band: RecordBandModel, resolver: any RegionResolving = FixedRegionResolver(),
    fixed: CapturedPhoto? = nil, photoLibrary: any RecordPhotoLibrary = PhotoKitRecordLibrary(),
    rollFailureDelay: Duration = .seconds(4), locationDriver: (any LocationDriving)? = nil,
    before: @escaping @MainActor (Operation) async throws -> Void = { _ in }
  ) {
    self.band = band
    self.resolver = resolver
    self.fixed = fixed
    self.photoLibrary = photoLibrary
    self.rollFailureDelay = rollFailureDelay
    self.before = before
    let location: any LocationDriving
    if let locationDriver {
      driver = nil
      location = locationDriver
    } else {
      let device = DeviceLocationDriver()
      driver = device
      location = device
    }
    band.startCamera = { [weak self] in
      Task { await self?.openCamera() }
    }
    let session = RecordLocationSession(
      storage: band.storage, driver: location, resolver: resolver,
      onState: { [weak self] id, state in self?.receivedLocation(id, state: state) },
      onFinderLocation: { [weak self] value in self?.updateFinderLocation(value) },
      onError: { [weak self] _ in self?.logger.error("Record location write failed") })
    self.locationSession = session
    driver?.attach(session.tracker)
  }

  /// Applies the same finder measurement entry used by the system location driver.
  func updateFinderLocation(_ value: CaptureLocation?) {
    finderFix = value
    finderPosition = value.map(Self.position)
    if draft == nil { updateFinderProjection() }
  }

  /// Resumes a readable draft on launch without opening a finder for unreadable drafts.
  func recover() async {
    guard !startedRecovery, !Task.isCancelled, await loadRecovery() else { return }
    if !recovered.isEmpty { await presentCamera(allowFinder: false) }
    resumePhotosIfPossible()
  }

  /// Shares one recovery attempt between launch and the explicit camera entry.
  private func loadRecovery() async -> Bool {
    if startedRecovery { return true }
    if let recoveryTask { return await recoveryTask.value }
    let attempt = Task { [self] in
      do {
        try await before(.recover)
        install = try await storage.recordInstallID()
        let result = try await storage.recoverOnLaunch()
        try await locationSession?.resume(atMs: RecordClock.milliseconds())
        recovered = result.drafts
        roll = try? await RecordCameraRoll.current(storage: storage, library: photoLibrary)
        startedRecovery = true
        resumeRollPending = roll != nil
        return true
      } catch {
        logger.error("Record recovery failed")
        return false
      }
    }
    recoveryTask = attempt
    let restored = await attempt.value
    recoveryTask = nil
    return restored
  }

  /// Resumes the same location windows when the scene returns.
  func setScene(_ phase: ScenePhase) {
    active = phase == .active
    if active {
      driver?.publishAuthorization()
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

  /// Opens the live finder or retries the storage preparation from launch.
  func openCamera() async {
    guard !showingCamera, !opening, !askingRollPermission else { return }
    let joiningLaunch = recoveryTask != nil
    var restored = await loadRecovery()
    if !restored, joiningLaunch { restored = await loadRecovery() }
    guard restored else {
      band.say(.recoveryFailed)
      return
    }
    await presentCamera(allowFinder: true)
  }

  /// Opens the first readable recovered draft, falling back to the finder only on request.
  private func presentCamera(allowFinder: Bool) async {
    guard !showingCamera, !opening, !askingRollPermission, !Task.isCancelled else { return }
    opening = true
    let openedAt = ProcessInfo.processInfo.systemUptime
    defer {
      opening = false
      if !showingCamera {
        showDeferredRollFailure()
        resumePhotosIfPossible()
      }
    }
    if let drainingCamera { await drainingCamera.finishOutstandingCapture() }
    guard !Task.isCancelled else { return }
    draft = nil
    draftContext = nil
    projection = nil
    placeLabel = String(localized: .placeNone)
    intent = .init()
    saveFailed = false
    changeFailed = false
    resumed = false
    libraryNotice = nil
    locationState = nil
    areaOption = nil
    newMealID = RecordClock.id()
    let model = makeCamera()
    while !recovered.isEmpty {
      let candidate = recovered.removeFirst()
      let capture = candidate.capture.context
      do {
        try await before(.reopen)
        let url = try await storage.originalURL(for: capture)
        guard let pixels = await RecordImages.thumbnail(url, maxPixels: 3072) else {
          throw RecordStoreError.unavailable
        }
        let reopened = try await storage.resumeRecordSelection(itemID: capture.itemID)
        intent = try reopened.previewIntent()
        draft = reopened
        draftContext = reopened.capture.context
        resumed = true
        model.showRecoveredRecord(pixels)
        break
      } catch {
        do {
          try await storage.keepRecordForRetake(itemID: capture.itemID)
        } catch {
          // The editing slot might still belong to this draft. Retry before using another one.
          recovered.insert(candidate, at: 0)
          return
        }
        logger.error("Protected preview could not be reopened")
      }
    }
    guard resumed || allowFinder else { return }
    band.clearNotice()
    camera = model
    showingCamera = true
    if let draftContext {
      project(capture: draftContext, editing: true)
    } else {
      updateFinderProjection()
    }
    cameraOpenAt = model.frozen ? nil : openedAt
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
      if let openedAt = cameraOpenAt {
        let readyAt = ProcessInfo.processInfo.systemUptime
        logger.notice(
          "record_camera_open_at=\(openedAt) record_camera_ready_at=\(readyAt) record_camera_open_to_ready_ms=\((readyAt - openedAt) * 1000)"
        )
        cameraOpenAt = nil
      }
    }
  }

  /// Records the exposure frame for the animation back to the strip.
  func updateOrigin(_ box: CGRect) { origin = box }

  /// Preserves a draft and lets an in-flight shutter finish across cover dismissal.
  func cameraDismissed() {
    screenVisible = false
    tracker?.setCameraOpen(false)
    let model = camera
    model?.allowShutter(false)
    if let context = draftContext {
      if let draft {
        tracker?.dismissPreview(id: context.itemID)
        enqueueRecovery(draft)
      } else if model?.hasOutstandingCapture != true {
        locationSession?.cancel(itemID: context.itemID)
      }
    }
    if let model, model.hasOutstandingCapture {
      drainingCamera = model
      Task {
        await model.finishOutstandingCapture()
        if drainingCamera === model { drainingCamera = nil }
        if !showingCamera, draft == nil, let id = draftContext?.itemID {
          locationSession?.cancel(itemID: id)
        }
      }
    }
    camera = nil
    queuedSave = nil
    projectionTask?.cancel()
    if let pendingFlight {
      landOrFly(pendingFlight)
    } else {
      showDeferredRollFailure()
    }
    pendingFlight = nil
    resumePhotosIfPossible()
  }

  /// Keeps the current owner alive until the active exposure reaches durable storage or fails.
  /// Call before replacing this flow or invalidating its account storage on an auth change.
  @discardableResult
  func prepareForReplacement() async -> Bool {
    guard let model = camera ?? drainingCamera else { return true }
    await model.finishOutstandingCapture()
    return model.phase != .protectionFailed
  }

  /// Stops both shutter inputs before dismissing or discarding the previous photo.
  func closeFinder() {
    guard !blocked, showingCamera else { return }
    camera?.allowShutter(false)
    guard let previousCapture else {
      changeFailed = false
      showingCamera = false
      return
    }
    blocked = true
    Task {
      defer { blocked = false }
      do {
        try await discard(previousCapture)
        self.previousCapture = nil
        changeFailed = false
        showingCamera = false
      } catch {
        changeFailed = true
        camera?.allowShutter(true)
        logger.error("Previous photo could not be discarded")
      }
    }
  }

  /// Changes the explicit meal switch, always asking the store for the next displayed value.
  func selectMeal(new: Bool) {
    guard !blocked else { return }
    let mode: RecordPreviewIntent.Switch = new ? .new : .join
    if draft != nil {
      updateSelection { storage, id, revision in
        try await storage.switchPreviewMeal(itemID: id, revision: revision, mode: mode)
      }
    } else {
      let joining =
        projection?.joinOption?.mealID == projection?.meal?.id
        ? projection?.meal?.place.joiningSelection : nil
      intent = intent.switchingMeal(to: mode, joiningPlace: joining)
      changeFailed = false
      refreshUnprotectedProjection()
    }
  }

  /// Sends hand-picked places through the place-specific operation.
  func selectPlace(_ place: RecordPlace) {
    guard !blocked else { return }
    if draft != nil {
      updateSelection { storage, id, revision in
        try await storage.selectPreviewPlace(
          itemID: id, revision: revision, place: place, surface: .preview)
      }
    } else {
      let surface: PlaceRecordBodyDecisionSurface = draftContext == nil ? .camera : .preview
      intent = intent.selectingPlace(place, surface: surface)
      changeFailed = false
      refreshUnprotectedProjection()
    }
    showingPlace = false
  }

  /// Loads the applicable catalog once for the editor's search field.
  func shopCatalog() async throws -> RecordShopCatalog {
    let search: RecordShopSearch =
      draftContext.map { .preview($0.itemID) } ?? .camera(finderPosition)
    return try await storage.previousShopCatalog(search: search)
  }

  /// Freezes the exact drawn selection while protection completes.
  func save(shown: RecordSaveView) {
    guard !blocked, !showingPlace, shown == shownForSave else { return }
    let pressedAt = ProcessInfo.processInfo.systemUptime
    blocked = true
    saveFailed = false
    changeFailed = false
    if let draft {
      commit(shown: shown, context: draft.capture.context, pressedAt: pressedAt)
    } else {
      projectionTask?.cancel()
      queuedSave = (shown, pressedAt)
    }
  }

  /// Commits the selected values, binding only the persisted draft's revision.
  private func commit(shown: RecordSaveView, context: CaptureContext, pressedAt: TimeInterval) {
    let image = camera?.still ?? camera?.frames?.latest
    let from = origin
    let movedMeal =
      shown.action == .add && shown.choice == .selected
      && band.snapshot?.meal?.place.joiningSelection != shown.place
    Task {
      defer { blocked = false }
      do {
        _ = try await storage.save(capture: context, shown: shown, atMs: RecordClock.milliseconds())
        band.keptPlaceChanged = movedMeal
        let committedAt = ProcessInfo.processInfo.systemUptime
        logger.notice(
          "record_save_pressed_at=\(pressedAt) record_save_committed_at=\(committedAt) record_save_to_commit_ms=\((committedAt - pressedAt) * 1000)"
        )
        if !reduceMotion { band.inFlight.insert(context.photoID) }
        pendingFlight = PendingFlight(
          image: image, photoID: context.photoID, origin: from, pressedAt: pressedAt)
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
          try await discard(context)
        } else {
          if let previousCapture {
            try await discard(previousCapture)
            self.previousCapture = nil
          }
          try await storage.keepRecordForRetake(itemID: context.itemID)
          previousCapture = context
        }
        locationSession?.cancel(itemID: context.itemID)
        draft = nil
        draftContext = nil
        projection = nil
        intent = intent.forRetake()
        resumed = false
        saveFailed = false
        changeFailed = false
        locationState = nil
        areaOption = nil
        libraryNotice = nil
        newMealID = RecordClock.id()
        camera.retakeRecord()
        updateFinderProjection()
      } catch {
        changeFailed = true
      }
    }
  }

  /// Allows a different photo to download even while a previous result is visible.
  func download() {
    guard let id = draft?.capture.context.photoID, downloading.insert(id).inserted else { return }
    Task {
      defer { downloading.remove(id) }
      let result = await addToPhotos(id, intent: .download)
      guard draft?.capture.context.photoID == id else { return }
      noticeExpiry?.cancel()
      switch result {
      case .written:
        libraryNotice = .downloaded
        noticeExpiry = Task {
          do { try await Task.sleep(for: .seconds(3)) } catch { return }
          if draft?.capture.context.photoID == id, libraryNotice == .downloaded {
            libraryNotice = nil
          }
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
      shotFailed: { [weak self] in self?.failedShutter() },
      protectionFailed: { [weak self] in
        self?.queuedSave = nil
        self?.blocked = false
      })
  }

  /// Allocates IDs and starts the location window at the camera's shutter timestamp.
  private func shutter(_ stamp: ShutterStamp) {
    let context = captureContext(stamp, position: nil)
    draftContext = context
    shutterFinderFix = finderFix
    projection = nil
    tracker?.shutter(id: context.itemID, at: stamp.date)
    if let fix = tracker?.bestPosition(for: context.itemID) {
      draftContext = captureContext(
        stamp, position: Self.position(fix), ids: (context.itemID, context.photoID))
    }
    refreshUnprotectedProjection()
  }

  /// Clears a failed exposure without altering the person's camera choices.
  private func failedShutter() {
    if let id = draftContext?.itemID {
      locationSession?.cancel(itemID: id)
    }
    draftContext = nil
  }

  /// Publishes immediately with a cached finder name; the shutter tracker resolves its own fix.
  private func protect(_ photo: CapturedPhoto) async throws {
    guard let context = draftContext else { throw RecordStoreError.unavailable }
    let region = finderRegion?.fix == shutterFinderFix ? finderRegion?.value : nil
    let passedIntent = intent
    try await before(.protect)
    var protected = try await storage.protect(
      photo.bytes, capture: context, intent: passedIntent, finderRegion: region)
    changeFailed = false
    if let previousCapture {
      do {
        try await discard(previousCapture)
        self.previousCapture = nil
      } catch {
        changeFailed = true
        logger.error("Replaced photo could not be discarded")
      }
    }
    do {
      // Another choice can arrive while the previous one is being written.
      while try protected.previewIntent() != intent {
        let latest = intent
        try await before(.edit)
        protected = try await storage.updatePreview(
          itemID: context.itemID, revision: protected.revision, intent: latest)
      }
    } catch {
      changeFailed = true
      intent = (try? protected.previewIntent()) ?? passedIntent
      queuedSave = nil
      blocked = false
    }
    guard showingCamera, draftContext?.itemID == context.itemID else {
      // The store may still regard this as editing if the release fails. Retry it on reopen.
      do { try await storage.keepRecordForRetake(itemID: context.itemID) } catch {
        logger.error("Protected preview could not release its editing slot")
      }
      tracker?.dismissPreview(id: context.itemID)
      enqueueRecovery(protected)
      return
    }
    draft = protected
    if let queuedSave {
      self.queuedSave = nil
      let shown = queuedSave.shown
      let written = RecordSaveView(
        itemID: shown.itemID, revision: protected.revision, mealID: shown.mealID,
        action: shown.action, basis: shown.basis, count: shown.count, place: shown.place,
        shownDecisionID: shown.shownDecisionID, choice: shown.choice, surface: shown.surface,
        locationRevision: shown.locationRevision)
      commit(shown: written, context: context, pressedAt: queuedSave.pressedAt)
    } else {
      project(capture: context, editing: true)
    }
  }

  /// Stores a retained draft once, including those that finish after the cover disappears.
  private func enqueueRecovery(_ draft: RecordDraft) {
    let id = draft.capture.context.itemID
    recovered.removeAll { $0.capture.context.itemID == id }
    recovered.insert(draft, at: 0)
  }

  /// Discards all copies associated with an explicitly rejected draft.
  private func discard(_ context: CaptureContext) async throws {
    try await before(.discard)
    try await storage.discardRecordSelection(capture: context)
    recovered.removeAll { $0.capture.context.itemID == context.itemID }
    locationSession?.cancel(itemID: context.itemID)
  }

  /// Updates choice rendering under the actual shutter identity before the draft is readable.
  private func refreshUnprotectedProjection() {
    if let draftContext {
      projection = nil
      project(capture: draftContext, editing: false)
    } else {
      updateFinderProjection()
    }
  }

  /// Refreshes the store's camera projection as the finder position or visible choice changes.
  private func updateFinderProjection() {
    guard draftContext == nil, camera != nil else { return }
    let context = captureContext(ShutterStamp(), position: finderPosition)
    project(capture: context, editing: false)
  }

  /// Observes the exact request, retrying a failed read until the request is replaced.
  private func project(capture: CaptureContext, editing: Bool) {
    projectionTask?.cancel()
    let shutter = draftContext?.itemID == capture.itemID
    let finderFix = editing ? nil : shutter ? shutterFinderFix : self.finderFix
    let selection = editing ? nil : intent
    let locating = !editing && locationAuthorization == .allowed && (shutter || finderFix == nil)
    let cached = self.finderRegion
    let newMealID = self.newMealID
    let online = self.online
    projectionTask = Task { [weak self, resolver, storage] in
      let region: Region?
      if let finderFix, cached?.fix == finderFix {
        region = cached?.value
      } else if let finderFix, !shutter {
        region = await resolver.region(finderFix)
      } else {
        region = nil
      }
      guard !Task.isCancelled else { return }
      if let finderFix, !shutter {
        self?.finderRegion = (finderFix, region)
      }
      let input = RecordPreviewRequest(
        capture: capture, newMealID: newMealID, cameraIntent: selection,
        finderRegion: region, finderLocating: locating && region == nil)
      let request = RecordReadRequest(
        nowMs: RecordClock.milliseconds(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: online, preview: input)
      while !Task.isCancelled {
        do {
          try await self?.before(.project)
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
          return
        } catch {
          guard !Task.isCancelled else { return }
          self?.projection = nil
          do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
      }
    }
  }

  /// Persists one edit against the preview revision before updating the projection.
  private func updateSelection(
    _ edit: @escaping (RecordStorage, UUID, Int) async throws -> RecordDraft
  ) {
    guard !blocked, let draft else { return }
    blocked = true
    projection = nil
    Task {
      defer { blocked = false }
      let context = draft.capture.context
      do {
        try await before(.edit)
        let updated = try await edit(storage, context.itemID, draft.revision)
        self.draft = updated
        intent = try updated.previewIntent()
        changeFailed = false
      } catch {
        changeFailed = true
      }
      project(capture: context, editing: true)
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
    case nil, .some(.noPlace): String(localized: locating ? .placeLocating : .placeNone)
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
  }

  /// Resumes only an already requested Photos job, away from the first-location prompt.
  private func resumePhotosIfPossible() {
    guard resumeRollPending, !resumingRoll, active, !showingCamera, !opening, let roll else {
      return
    }
    resumingRoll = true
    Task {
      defer { resumingRoll = false }
      guard var outcomes = try? await roll.resume() else { return }
      if outcomes.values.contains(.permissionNeeded) {
        guard active, !showingCamera, !opening, !askingRollPermission else { return }
        askingRollPermission = true
        _ = await roll.requestPermission()
        askingRollPermission = false
        outcomes = (try? await roll.resume()) ?? [:]
      }
      resumeRollPending = false
      if outcomes.values.contains(where: { if case .failed = $0 { true } else { false } }) {
        queueRollFailure()
      }
    }
  }

  /// Asks Photos only on the explicit download or after the print has landed.
  private func addToPhotos(_ photoID: UUID, intent: RecordRollIntent) async -> RecordRollOutcome {
    guard let roll else { return .unavailable }
    do {
      let first = try await roll.add(photoID: photoID, intent: intent)
      if first == .permissionNeeded {
        if intent == .automatic, !active || showingCamera || opening || askingRollPermission {
          resumeRollPending = true
          return first
        }
        guard !askingRollPermission else { return first }
        askingRollPermission = true
        _ = await roll.requestPermission()
        askingRollPermission = false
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
    let landedAt = ProcessInfo.processInfo.systemUptime
    logger.notice(
      "record_save_pressed_at=\(flight.pressedAt) record_strip_landed_at=\(landedAt) record_save_to_landing_ms=\((landedAt - flight.pressedAt) * 1000)"
    )
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    band.say(.kept, untilPermission: true)
    if deferredRollFailure {
      Task { [weak self] in
        guard let self else { return }
        do { try await Task.sleep(for: rollFailureDelay) } catch { return }
        showDeferredRollFailure()
      }
    }
    Task {
      let result = await addToPhotos(flight.photoID, intent: .automatic)
      if band.notice == .kept { band.expireNotice() }
      if case .failed = result {
        do { try await Task.sleep(for: rollFailureDelay) } catch { return }
        queueRollFailure()
      }
    }
  }

  /// Defers a camera-roll failure until the strip is visible.
  private func queueRollFailure() {
    deferredRollFailure = true
    showDeferredRollFailure()
  }

  /// Starts the notice lifetime only after the camera's cover has left.
  private func showDeferredRollFailure() {
    guard deferredRollFailure, !showingCamera, !opening, camera == nil else { return }
    deferredRollFailure = false
    band.say(.rollFailed)
  }
}

/// Crosses from the camera's protection callback back to its owning record session.
private struct RecordCaptureSink: CaptureProtecting {
  let operation: @MainActor @Sendable (CapturedPhoto) async throws -> Void

  /// Hands the original bytes to the owner of the current capture.
  func protect(_ photo: CapturedPhoto) async throws { try await operation(photo) }
}

/// Keeps the first touch from spilling into the preview while it appears.
@MainActor
enum RecordPreviewPressDelay {
  /// A cancelled appearance never enables the old preview.
  static func wait(
    sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async -> Bool {
    do {
      try await sleep(.milliseconds(300))
      return !Task.isCancelled
    } catch {
      return false
    }
  }
}
