import CoreImage
import Foundation
import HONOMEAPI
import HONOMEAccount
import HONOMECamera
import HONOMEDesign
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
  var showingCamera = false {
    didSet {
      if !showingCamera { camera?.allowShutter(false) }
    }
  }
  var showingPlace = false
  var draft: RecordDraft?
  var projection: RecordSnapshot?
  private var previousProjection: RecordSnapshot?
  var displayedProjection: RecordSnapshot? { projection ?? previousProjection }
  var canChangeMeal: Bool { !blocked && !replacementPaused && projection != nil }
  private(set) var shownPlace = RecordWords.place(.noPlace)
  var placeLabel: String { shownPlace.name }
  var intent = RecordPreviewIntent()
  private var pendingPlaceUsage: RecordPlace?
  var blocked = false
  var saveFailed = false
  var changeFailed = false
  var resumed = false
  var locationState: LocationStatus?
  var areaOption: RecordPlace?
  var libraryNotice: RecordRollFlow.Notice? { rollFlow.notice }
  let rollFlow: RecordRollFlow
  var flightImages: [UUID: FlightImage] = [:]
  var flights = RecordFlights()
  var origin: CGRect = .zero
  var online = true
  var reduceMotion = false
  var fadingSavedCamera = false
  var captureDecisionFinished: (() -> Void)?
  var canOpenCamera: () -> Bool = { true }
  /// Records that the automatic preview has been presented or there is nothing to show.
  private(set) var recoveryReady = false
  /// Allows the account worker to start after local recovery and a settled presentation attempt.
  private(set) var syncRecoveryReady = false
  /// A visible exposure still belongs to the current UI until it is saved or retaken.
  var awaitsCaptureDecision: Bool { showingCamera && draftContext != nil }
  var blocksWriting: Bool { showingCamera || opening || openingFinder }
  var hasProtectionFailure: Bool { (camera ?? drainingCamera)?.phase == .protectionFailed }
  private var finderPosition: CapturePosition?
  private var draftContext: CaptureContext?
  private var newMealID = RecordClock.id()
  private var projectionTask: Task<Void, Never>?
  private var install: UUID?
  private var recovered: [RecordDraft] = []
  private var previousCapture: CaptureContext?
  private var drainingCamera: CameraModel?
  private var dismissalTask: Task<Void, Never>?
  private var writeTask: Task<Void, Never>?
  private var reopenRequested = false
  private var replacementPaused = false
  private var holdsNewCaptures = false
  private var openingWaiters: [CheckedContinuation<Void, Never>] = []
  private var queuedSave: (shown: RecordSaveView, pressedAt: TimeInterval)?
  private var finderRegion: (fix: CaptureLocation, value: Region?)?
  private var pendingFlight: PendingFlight?
  private var opening = false
  private var openingFinder = false
  private var cameraOpenAt: TimeInterval?
  private var recoveryTask: Task<RecoveryLoad, Never>?
  private var startedRecovery = false
  private var screenVisible = false
  private(set) var active = false
  private let driver: DeviceLocationDriver?
  private let fixed: CapturedPhoto?
  private let recoverDrafts: @MainActor () async throws -> [RecordDraft]
  private let before: @MainActor (Operation) async throws -> Void
  private let resolver: any RegionResolving
  private var finderFix: CaptureLocation?
  private var locationSession: RecordLocationSession?
  var locationDidChange: ((UUID, LocationStatus) -> Void)?
  var tracker: LocationTracker? { locationSession?.tracker }
  private var shutterFinderFix: CaptureLocation?
  private var locationAuthorization: LocationAuthorization = .undetermined
  private let logger = Logger(subsystem: "HONOME", category: "RecordFlow")

  /// Operations whose suspension or failure can be exercised without a camera or Photos.
  enum Operation: Equatable {
    case recover, resumeLocation, reopen, parkRecovery, project, protect, discard, edit, commit
  }

  private enum RecoveryPresentation {
    case finished, retry, interrupted
  }

  private enum RecoveryLoad: Equatable {
    case ready, interrupted, failed
  }
  enum FlightContent {
    case photo(CGImage)
    case slip(name: String)
  }

  struct FlightImage: Identifiable {
    let id: UUID
    let content: FlightContent
    let from: CGRect
    let to: CGRect
    let deadline: TimeInterval
  }

  private struct PendingFlight {
    let image: CGImage?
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
    recoverDrafts: (@MainActor () async throws -> [RecordDraft])? = nil,
    before: @escaping @MainActor (Operation) async throws -> Void = { _ in }
  ) {
    self.band = band
    self.recoverDrafts =
      recoverDrafts ?? { try await band.storage.recoverDraftsForPresentation().drafts }
    self.resolver = resolver
    self.fixed = fixed
    self.rollFlow = RecordRollFlow(
      band: band, library: photoLibrary, failureDelay: rollFailureDelay)
    self.before = before
    let location: any LocationDriving
    if let locationDriver {
      driver = nil
      location = locationDriver
    } else {
      let device = DeviceLocationDriver { status, reduced in
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
          band.recordUsage {
            await $0.permission(.location(reduced ? .reduced : .decision(.allowed)))
          }
        case .denied: band.recordUsage { await $0.permission(.location(.decision(.denied))) }
        case .restricted:
          band.recordUsage { await $0.permission(.location(.decision(.restricted))) }
        default: break
        }
      }
      driver = device
      location = device
    }
    let session = RecordLocationSession(
      storage: band.storage, driver: location, resolver: resolver,
      onState: { [weak self] id, state in
        self?.receivedLocation(id, state: state)
        self?.locationDidChange?(id, state)
      },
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

  /// Keeps the launch presentation pending until a preview appears or no readable draft remains.
  func recover() async {
    guard !recoveryReady, !presentationInterrupted(allowFinder: false),
      await loadRecoveryForPresentation(allowFinder: false)
    else { return }
    // A new foreground task can arrive before the cancelled presentation parks its draft.
    while opening && !Task.isCancelled {
      await withCheckedContinuation { openingWaiters.append($0) }
    }
    guard !recoveryReady, !presentationInterrupted(allowFinder: false) else { return }
    if recovered.isEmpty {
      finishRecovery(.finished)
    } else {
      finishRecovery(await presentCamera(allowFinder: false))
    }
    updateRollContext()
  }

  /// Gives an interrupted foreground claim or a joined failure one fresh attempt.
  private func loadRecoveryForPresentation(allowFinder: Bool) async -> Bool {
    let joined = recoveryTask != nil
    let result = await loadRecovery()
    if result == .ready { return true }
    guard joined || (!allowFinder && result == .interrupted),
      !presentationInterrupted(allowFinder: allowFinder)
    else { return false }
    return await loadRecovery() == .ready
  }

  /// Shares a recovery read and retires its task before any caller can retry it.
  private func loadRecovery() async -> RecoveryLoad {
    if startedRecovery { return .ready }
    if let recoveryTask { return await recoveryTask.value }
    let attempt = Task { [self] () -> RecoveryLoad in
      defer { recoveryTask = nil }
      do {
        try await before(.recover)
        install = try await storage.recordInstallID()
        let drafts = try await recoverDrafts()
        let parked = Set(recovered.map { $0.capture.context.itemID })
        recovered += drafts.filter { !parked.contains($0.capture.context.itemID) }
        try await before(.resumeLocation)
        try await locationSession?.resume(atMs: RecordClock.milliseconds())
        await rollFlow.prepare(storage)
        startedRecovery = true
        return .ready
      } catch is CancellationError {
        return .interrupted
      } catch {
        logger.error("Record recovery failed")
        return .failed
      }
    }
    recoveryTask = attempt
    return await attempt.value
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
    updateRollContext()
  }

  /// Opens the live finder or retries the storage preparation from launch.
  func openCamera() async {
    guard canOpenCamera(), !replacementPaused, !holdsNewCaptures, !blocksWriting,
      !rollFlow.askingPermission
    else { return }
    band.clearNotice()
    if camera != nil || dismissalTask != nil {
      reopenRequested = true
      return
    }
    openingFinder = true
    defer { openingFinder = false }
    guard await loadRecoveryForPresentation(allowFinder: true) else {
      band.say(.recoveryFailed)
      return
    }
    finishRecovery(await presentCamera(allowFinder: true))
  }

  /// Leaves an unfinished preview retryable without holding back already saved records.
  private func finishRecovery(_ presentation: RecoveryPresentation) {
    switch presentation {
    case .finished:
      recoveryReady = true
      syncRecoveryReady = true
    case .retry:
      syncRecoveryReady = true
    case .interrupted:
      break
    }
  }

  /// Automatic presentation belongs to the active scene and may be cancelled during a read.
  private func presentationInterrupted(allowFinder: Bool) -> Bool {
    !canOpenCamera() || replacementPaused || holdsNewCaptures || Task.isCancelled
      || (!allowFinder && !active)
  }

  /// Completes presentation by opening a cover or exhausting the automatic draft candidates.
  private func presentCamera(allowFinder: Bool) async -> RecoveryPresentation {
    guard !presentationInterrupted(allowFinder: allowFinder), camera == nil, dismissalTask == nil,
      !opening, !rollFlow.askingPermission
    else { return .interrupted }
    opening = true
    updateRollContext()
    let openedAt = ProcessInfo.processInfo.systemUptime
    defer {
      opening = false
      let waiters = openingWaiters
      openingWaiters.removeAll()
      for waiter in waiters { waiter.resume() }
      updateRollContext()
    }
    if showRetainedProtectionFailure() { return allowFinder ? .finished : .retry }
    draft = nil
    draftContext = nil
    projection = nil
    previousProjection = nil
    shownPlace = RecordWords.place(.noPlace)
    intent = .init()
    pendingPlaceUsage = nil
    saveFailed = false
    changeFailed = false
    resumed = false
    rollFlow.clearDownload()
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
        if presentationInterrupted(allowFinder: allowFinder) {
          enqueueRecovery(candidate)
          return .interrupted
        }
        let reopened = try await storage.resumeRecordSelection(itemID: capture.itemID)
        if presentationInterrupted(allowFinder: allowFinder) {
          try await parkRecovery(itemID: capture.itemID)
          enqueueRecovery(reopened)
          return .interrupted
        }
        intent = try reopened.previewIntent()
        draft = reopened
        draftContext = reopened.capture.context
        resumed = true
        model.showRecoveredRecord(pixels)
        break
      } catch let openError {
        do {
          try await parkRecovery(itemID: capture.itemID)
        } catch {
          // The editing slot might still belong to this draft. Retry before using another one.
          enqueueRecovery(candidate)
          if openError is CancellationError || error is CancellationError
            || presentationInterrupted(allowFinder: allowFinder)
          {
            return .interrupted
          }
          return .retry
        }
        if openError is CancellationError || presentationInterrupted(allowFinder: allowFinder) {
          enqueueRecovery(candidate)
          return .interrupted
        }
        logger.error("Protected preview could not be reopened")
      }
    }
    if !resumed {
      guard !presentationInterrupted(allowFinder: allowFinder) else { return .interrupted }
      guard allowFinder else { return .finished }
    }
    band.clearNotice()
    camera = model
    showingCamera = true
    band.recordUsage { await $0.cameraOpen() }
    if let draftContext {
      project(capture: draftContext, editing: true)
    } else {
      updateFinderProjection()
    }
    cameraOpenAt = model.frozen ? nil : openedAt
    return .finished
  }

  /// Releases the draft's editing slot before trying another presentation.
  private func parkRecovery(itemID: UUID) async throws {
    try await before(.parkRecovery)
    try await storage.keepRecordForRetake(itemID: itemID)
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

  /// Finishes the old cover before a queued open can publish another model.
  func cameraDismissed() {
    guard !showingCamera, let model = camera else { return }
    fadingSavedCamera = false
    screenVisible = false
    tracker?.setCameraOpen(false)
    model.allowShutter(false)
    projectionTask?.cancel()
    queuedSave = nil
    drainingCamera = model
    camera = nil
    let context = draftContext
    if let flight = pendingFlight {
      pendingFlight = nil
      landOrFly(flight)
    }
    let needsDrain = model.hasOutstandingCapture || writeTask != nil || draft != nil
    if needsDrain {
      dismissalTask = Task {
        await model.finishOutstandingCapture()
        await writeTask?.value
        if let draft, draft.capture.context.itemID == context?.itemID {
          await park(draft)
          self.draft = nil
        }
        finishDismissal(model, context: context)
        dismissalTask = nil
        updateRollContext()
        await openQueuedCamera()
      }
    } else {
      finishDismissal(model, context: context)
      Task { await openQueuedCamera() }
    }
    captureDecisionFinished?()
  }

  /// Cancels measurements for an unprotected exposure and retains its original on failure.
  private func finishDismissal(_ model: CameraModel, context: CaptureContext?) {
    if model.phase == .protectionFailed {
      if let context { locationSession?.cancel(itemID: context.itemID) }
    } else {
      if let context, !recovered.contains(where: { $0.capture.context.itemID == context.itemID }) {
        locationSession?.cancel(itemID: context.itemID)
      }
      drainingCamera = nil
      draftContext = nil
    }
    blocked = false
    if let flight = pendingFlight {
      pendingFlight = nil
      landOrFly(flight)
    }
    updateRollContext()
  }

  /// Consumes one or more taps received while the previous camera was closing.
  private func openQueuedCamera() async {
    guard reopenRequested, !replacementPaused else { return }
    reopenRequested = false
    await openCamera()
  }

  /// Prevents new exposure while still allowing the person to resolve their current preview.
  func holdNewCaptures(_ held: Bool) {
    holdsNewCaptures = held
    camera?.allowShutter(showingCamera && !held && !replacementPaused)
  }

  /// Presents an existing failed exposure even while the finder is held for an account change.
  @discardableResult
  func showRetainedProtectionFailure() -> Bool {
    guard !showingCamera, dismissalTask == nil, let retained = drainingCamera,
      retained.phase == .protectionFailed
    else { return false }
    cancelReplacement()
    drainingCamera = nil
    camera = retained
    retained.allowShutter(!holdsNewCaptures)
    showingCamera = true
    band.recordUsage { await $0.cameraOpen() }
    return true
  }

  /// Quiesces the recorder before authentication replaces its owner or invalidates storage.
  /// While this returns false, keep this RecordFlow, its camera and its account storage.
  /// Sign-out may make one retry while the recorder is paused.
  /// Call cancelReplacement() before a user retry or before continuing the session.
  @discardableResult
  func prepareForReplacement(retryUnwritten: Bool = false) async -> Bool {
    replacementPaused = true
    reopenRequested = false
    let model = camera ?? drainingCamera
    model?.allowShutter(false)
    if opening { await withCheckedContinuation { openingWaiters.append($0) } }
    _ = await recoveryTask?.value
    await model?.finishOutstandingCapture()
    await writeTask?.value
    await dismissalTask?.value
    let failed = camera ?? drainingCamera ?? model
    if replacementPaused, retryUnwritten, let failed, failed.phase == .protectionFailed {
      failed.retry()
      await failed.finishOutstandingCapture()
    }
    return replacementPaused && model?.phase != .protectionFailed
      && drainingCamera?.phase != .protectionFailed
  }

  /// Returns the retained recorder to the current account when replacement is abandoned.
  func cancelReplacement() {
    replacementPaused = false
    camera?.allowShutter(showingCamera && !holdsNewCaptures)
  }

  /// Moves already protected drafts to another window when this one is permanently closed.
  func handOffParkedDrafts(to recipient: RecordFlow) {
    guard storage === recipient.storage else { return }
    for draft in recovered { recipient.enqueueRecovery(draft) }
  }

  /// Drops this generation's rendered records after a successful replacement preparation.
  func releaseForAccountExit() {
    showingCamera = false
    camera?.setActive(false)
    camera = nil
    drainingCamera = nil
    projectionTask?.cancel()
    projectionTask = nil
    tracker?.setCameraOpen(false)
    tracker?.setForeground(false)
    locationSession = nil
    draft = nil
    draftContext = nil
    previousCapture = nil
    recovered.removeAll()
    projection = nil
    previousProjection = nil
    finderPosition = nil
    finderFix = nil
    finderRegion = nil
    shutterFinderFix = nil
    areaOption = nil
    locationState = nil
    shownPlace = RecordWords.place(.noPlace)
    intent = .init()
    pendingFlight = nil
    flightImages.removeAll()
    flights = .init()
    rollFlow.clearDownload()
    rollFlow.setContext(foreground: false, cameraPresented: false)
    band.snapshot = nil
    band.inFlight.removeAll()
    band.clearNotice()
    captureDecisionFinished = nil
  }

  /// Retries a failed protection only while the preview accepts input.
  func retryProtection() {
    guard !blocked, !replacementPaused, showingCamera, camera?.phase == .protectionFailed else {
      return
    }
    camera?.retry()
  }

  /// Stops both shutter inputs before dismissing or discarding the previous photo.
  func closeFinder() {
    guard !blocked, !replacementPaused, showingCamera else { return }
    camera?.allowShutter(false)
    guard let previousCapture else {
      changeFailed = false
      showingCamera = false
      return
    }
    blocked = true
    runWrite { [self] in
      do {
        try await discard(previousCapture)
        self.previousCapture = nil
        changeFailed = false
        showingCamera = false
      } catch {
        changeFailed = true
        camera?.allowShutter(!holdsNewCaptures)
        logger.error("Previous photo could not be discarded")
      }
    }
  }

  /// Changes the explicit meal switch, always asking the store for the next displayed value.
  func selectMeal(new: Bool) {
    guard !blocked, !replacementPaused else { return }
    let mode: RecordPreviewIntent.Switch = new ? .new : .join
    let target = displayedProjection?.joinOption?.mealID
    if draft != nil {
      updateSelection { storage, id, revision in
        try await storage.switchPreviewMeal(
          itemID: id, revision: revision, mode: mode, shownJoinMealID: target)
      }
    } else {
      let joining =
        projection?.joinOption?.mealID == projection?.meal?.id
        ? projection?.meal?.place.joiningSelection : nil
      intent = intent.showingJoinTarget(target).switchingMeal(to: mode, joiningPlace: joining)
      changeFailed = false
      refreshUnprotectedProjection()
    }
  }

  /// Sends hand-picked places through the place-specific operation.
  func selectPlace(_ place: RecordPlace) {
    defer { showingPlace = false }
    guard !blocked, !replacementPaused else {
      changeFailed = true
      return
    }
    if draft != nil {
      updateSelection(placeUsage: place) { storage, id, revision in
        try await storage.selectPreviewPlace(
          itemID: id, revision: revision, place: place, surface: .preview)
      }
    } else {
      let surface: PlaceRecordBodyDecisionSurface = draftContext == nil ? .camera : .preview
      intent = intent.selectingPlace(place, surface: surface)
      pendingPlaceUsage = place
      changeFailed = false
      refreshUnprotectedProjection()
    }
  }

  /// Loads the applicable catalog once for the editor's search field.
  func shopCatalog() async throws -> RecordShopCatalog {
    let search: RecordShopSearch =
      draftContext.map { .preview($0.itemID) } ?? .camera(finderPosition)
    return try await storage.previousShopCatalog(search: search)
  }

  /// Freezes the exact drawn selection while protection completes.
  func save(shown: RecordSaveView) {
    guard !blocked, !replacementPaused, !showingPlace, shown == shownForSave else { return }
    band.clearNotice()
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
    let execution = RecordSyncExecution {}
    let image = camera?.still ?? camera?.frames?.latest
    let from = origin
    let movedMeal =
      shown.action == .add && shown.choice == .selected
      && band.snapshot?.meal?.place.joiningSelection != shown.place
    runWrite { [self] in
      var handedOff = false
      defer { if !handedOff { execution.end() } }
      do {
        try await before(.commit)
        let save = try await storage.save(
          capture: context, shown: shown, atMs: RecordClock.milliseconds())
        let committedAt = ProcessInfo.processInfo.systemUptime
        handedOff = band.wakeAfterSave(save, execution: execution)
        band.recordUsage { await $0.save() }
        band.keptPlaceChanged = movedMeal
        logger.notice(
          "record_save_pressed_at=\(pressedAt) record_save_committed_at=\(committedAt) record_save_to_commit_ms=\((committedAt - pressedAt) * 1000)"
        )
        if !reduceMotion { band.inFlight.insert(context.photoID) }
        let rendered = reduceMotion ? nil : await Self.flightBitmap(image)
        if rendered == nil { band.inFlight.remove(context.photoID) }
        pendingFlight = PendingFlight(
          image: rendered, photoID: context.photoID, origin: from, pressedAt: pressedAt)
        tracker?.dismissPreview(id: context.itemID)
        draft = nil
        draftContext = nil
        fadingSavedCamera = true
        if !reduceMotion, let flight = pendingFlight, flight.image != nil, !band.printFrame.isEmpty
        {
          pendingFlight = nil
          landOrFly(flight)
        }
        try? await Task.sleep(for: .seconds(SurfaceMotion.fadeSeconds))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showingCamera = false }
      } catch {
        saveFailed = true
        project(capture: context, editing: true)
      }
    }
  }

  /// Keeps a normal retake's draft until replacement, but discards the borrowed preview on close.
  func retake(discardingOnClose: Bool = false) {
    guard !blocked, !replacementPaused, let camera, let context = draftContext else { return }
    blocked = true
    runWrite { [self] in
      do {
        if discardingOnClose || draft == nil {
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
        pendingPlaceUsage = nil
        band.recordUsage { await $0.retake() }
        resumed = false
        saveFailed = false
        changeFailed = false
        locationState = nil
        areaOption = nil
        rollFlow.clearDownload()
        newMealID = RecordClock.id()
        camera.retakeRecord()
        updateFinderProjection()
      } catch {
        changeFailed = true
      }
    }
  }

  /// Starts an explicit download for the current protected draft.
  func download() {
    guard let id = draft?.capture.context.photoID else { return }
    rollFlow.download(id)
  }

  /// Retains account writes so authentication can await their exact completion.
  private func runWrite(_ operation: @escaping @MainActor () async -> Void) {
    writeTask = Task {
      await operation()
      writeTask = nil
      blocked = false
      captureDecisionFinished?()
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
      permissionAnswered: { [band] answer in
        band.recordUsage { await $0.permission(.camera(answer ? .allowed : .denied)) }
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
    band.recordUsage { await $0.shutter() }
    intent = intent.showingJoinTarget(displayedProjection?.joinOption?.mealID)
    let context = captureContext(stamp, position: nil)
    draftContext = context
    shutterFinderFix = finderFix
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
    intent = intent.showingJoinTarget(nil)
    captureDecisionFinished?()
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
    if let place = pendingPlaceUsage,
      (try? protected.previewIntent().selectedPlace) == place
    {
      pendingPlaceUsage = nil
      band.recordPlaceUsage(place)
    }
    guard showingCamera, draftContext?.itemID == context.itemID else {
      await park(protected)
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
        locationRevision: shown.locationRevision, shownLeadIDs: shown.shownLeadIDs)
      commit(shown: written, context: context, pressedAt: queuedSave.pressedAt)
    } else {
      project(capture: context, editing: true)
    }
  }

  /// Releases the editing slot before offering a draft to a later camera.
  private func park(_ draft: RecordDraft) async {
    let id = draft.capture.context.itemID
    do { try await storage.keepRecordForRetake(itemID: id) } catch {
      logger.error("Protected preview could not release its editing slot")
    }
    tracker?.dismissPreview(id: id)
    enqueueRecovery(draft)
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

  /// Keeps the last drawing visible while disabling actions that need a fresh projection.
  private func invalidateProjection() {
    previousProjection = projection ?? previousProjection
    projection = nil
  }

  /// Updates choice rendering before the draft is readable.
  private func refreshUnprotectedProjection() {
    invalidateProjection()
    if let draftContext {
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
            let place = await band.placeWords(
              for: value.preview?.place, locating: value.previewLocating && !locationIsDenied)
            let area = try? await storage.recordAreaOption(
              itemID: editing ? capture.itemID : nil, finderRegion: region)
            guard !Task.isCancelled else { return }
            areaOption = area
            projection = value
            previousProjection = nil
            if !value.previewLocating || finderRegion?.value?.label != placeLabel {
              shownPlace = place
            }
          }
          return
        } catch {
          guard !Task.isCancelled else { return }
          self?.invalidateProjection()
          do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
      }
    }
  }

  /// Persists one edit against the preview revision before updating the projection.
  private func updateSelection(
    placeUsage: RecordPlace? = nil,
    _ edit: @escaping (RecordStorage, UUID, Int) async throws -> RecordDraft
  ) {
    guard !blocked, !replacementPaused, let draft else { return }
    blocked = true
    projectionTask?.cancel()
    invalidateProjection()
    runWrite { [self] in
      let context = draft.capture.context
      do {
        try await before(.edit)
        let updated = try await edit(storage, context.itemID, draft.revision)
        self.draft = updated
        intent = try updated.previewIntent()
        if let placeUsage { band.recordPlaceUsage(placeUsage) }
        changeFailed = false
      } catch {
        changeFailed = true
      }
      if showingCamera { project(capture: context, editing: true) }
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
          shownPlace = RecordWords.place(.noPlace)
        }
        // A return from Settings can still finish the same protected preview's window.
        return
      }
    }
  }

  /// Lets Photos ask only after the cover and the print flight have completed.
  private func updateRollContext() {
    rollFlow.setContext(
      foreground: active,
      cameraPresented: camera != nil || opening || dismissalTask != nil || pendingFlight != nil
        || !flightImages.isEmpty)
  }

  /// Makes a bounded bitmap without drawing or blocking the main actor.
  nonisolated private static func flightBitmap(_ image: CIImage?) async -> CGImage? {
    guard let image, !image.extent.isEmpty, !image.extent.isInfinite else { return nil }
    return await Task.detached(priority: .userInitiated) {
      let scale = min(1, 960 / max(image.extent.width, image.extent.height))
      let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      return CIContext().createCGImage(scaled, from: scaled.extent)
    }.value
  }

  /// Lands immediately under Reduce Motion, otherwise publishes a noninteractive moving print.
  func flyPrint(
    _ content: FlightContent?, id: UUID, from origin: CGRect, landed: @escaping () -> Void
  ) {
    let target = band.printFrame
    guard let content, !target.isEmpty, !origin.isEmpty,
      flights.start(id, reduceMotion: reduceMotion) == .animate
    else {
      landed()
      return
    }
    band.inFlight.insert(id)
    flightImages[id] = FlightImage(
      id: id, content: content, from: origin, to: target,
      deadline: ProcessInfo.processInfo.systemUptime + SurfaceMotion.flightSeconds)
    Task {
      try? await Task.sleep(for: .seconds(SurfaceMotion.flightSeconds))
      guard flights.land(id) else { return }
      flightImages[id] = nil
      band.inFlight.remove(id)
      landed()
    }
  }

  private func landOrFly(_ flight: PendingFlight) {
    flyPrint(flight.image.map(FlightContent.photo), id: flight.photoID, from: flight.origin) {
      self.landed(flight)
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
    rollFlow.savedAndLanded(flight.photoID)
    updateRollContext()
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
      try await sleep(FeelingRound<Bool>.pressGuard)
      return !Task.isCancelled
    } catch {
      return false
    }
  }
}
