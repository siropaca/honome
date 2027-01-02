import Foundation
import HONOMEAccount
import HONOMEDesign
import HONOMEDomain
import HONOMEShell
import HONOMEStore
import Observation
import SwiftUI

/// Reads the authenticated band and reissues the read at the store's next clock boundary.
@MainActor @Observable
final class RecordBandModel {
  let storage: RecordStorage
  let thumbnails: RecordThumbnailCache
  var firstUploadPhotos: RecordFirstUploadPhotos?
  /// The sync-status adapter may supply a connection reason for photos still on their way.
  enum PhotoDelay: Equatable { case offline, down }
  var photoDelay: PhotoDelay?
  var previewVersions: [UUID: Int] = [:]

  var usage: UsageRecorder?
  var visiblePhotos: Set<UUID> = []
  private var displayedSnapshot: RecordSnapshot?
  var snapshot: RecordSnapshot? {
    get { displayedSnapshot }
    set { applyBandSnapshot(newValue, startedAt: .now) }
  }
  private var bandReadStartedAt: ContinuousClock.Instant?
  var receivingInitialRecords = false
  var keptPlaceChanged = false
  private(set) var keptMeals = 1
  private(set) var keptDishes = 1
  var notice: Notice?
  var toast: AppNotice?
  var onRemovalCommitted: (([UUID]) -> Void)?
  var printFrame: CGRect = .zero
  var inFlight: Set<UUID> = []
  private var expiry: Task<Void, Never>?
  private var questionEntry: RecordBandForeground.Entry?
  private var questionScope = RecordBandQuestionScope()
  private var questionSnapshot: RecordSnapshot?
  private var questionObservationID: UUID?
  private var questionContext: RecordFeelingQuestionContext?
  private var questionWorker: RecordSync?
  private var shownQuestionMealID: UUID?
  private(set) var openingQuestion = false
  private var nextMealOpening: RecordBandMealOpening?
  private var questionSurfaces = RecordBandQuestionSurfaces<QuestionSurface>()
  private var questionDriver: Task<Void, Never>?

  struct QuestionSurface: Equatable {
    let entry: RecordBandForeground.Entry?
    let online: Bool
    let uncovered: Bool
    let previousMealID: UUID?
  }

  struct RecordBandMealOpening {
    let mealID: UUID
    let itemID: UUID?
    let question: RecordFeelingQuestionOpening
  }

  enum Notice: Equatable {
    case kept, removed, removedInRoll, rollFailed, recoveryFailed

    /// Returns the shared copy used in the accessory.
    var resource: LocalizedStringResource {
      switch self {
      case .kept: .stripKept
      case .removed, .removedInRoll: .stripRemoved
      case .rollFailed: .stripRollFailed
      case .recoveryFailed: .cameraOpenFailed
      }
    }

    /// Builds the same notice for a live event or a fixed screenshot.
    func makeToast(timed: Bool = true) -> AppNotice {
      AppNotice(
        message: resource, detail: self == .removedInRoll ? .stripRemovedInRoll : nil,
        timed: timed && (self == .removed || self == .removedInRoll))
    }
  }

  /// Transfers the save assertion to the account worker after the record is durable.
  var onSaved: (@MainActor (UUID, RecordSyncExecution) async -> Void)?

  /// Transfers the assertion to the account’s sync wake-up after either kind of save.
  func wakeAfterSave(_ id: UUID, execution: RecordSyncExecution) -> Bool {
    guard let onSaved else { return false }
    Task { await onSaved(id, execution) }
    return true
  }

  /// Associates the accessory with the active signed-in storage.
  init(storage: RecordStorage, thumbnails: RecordThumbnailCache? = nil) {
    self.storage = storage
    self.thumbnails = thumbnails ?? RecordThumbnailCache(account: UUID())
  }

  /// Dispatches an account-scoped event without extending the originating UI operation.
  func recordUsage(_ event: @escaping @Sendable (UsageRecorder) async -> Void) {
    guard let usage else { return }
    Task(priority: .utility) { await event(usage) }
  }

  /// Records the category of a committed hand selection without handling its name or coordinates.
  func recordPlaceUsage(_ place: RecordPlace) {
    let detail: UsagePlace? =
      switch place {
      case .shop, .newShop: .shop
      case .home: .home
      case .region: .region
      case .noPlace: nil
      }
    recordUsage { await $0.placeChange(detail) }
  }

  /// Reads the current meal even when the camera has never been opened.
  func observe(online: Bool) async {
    var startedAt = ContinuousClock.now
    await RecordSnapshotObservation.read(
      storage: storage, online: online,
      willRead: { startedAt = .now },
      apply: { value in
        applyBandSnapshot(value, startedAt: startedAt)
        return true
      })
  }

  private var previousMealID: UUID? { snapshot?.band == .previous ? snapshot?.meal?.id : nil }

  private func applyBandSnapshot(_ value: RecordSnapshot?, startedAt: ContinuousClock.Instant) {
    displayedSnapshot = value
    bandReadStartedAt = value == nil ? nil : startedAt
    reconcileQuestionWithBand()
  }

  private func reconcileQuestionWithBand() {
    guard snapshot != nil, let bandReadStartedAt, let questionEntry else { return }
    questionScope.bandChanged(
      to: previousMealID, readStartedAt: bandReadStartedAt, in: questionEntry)
  }

  /// SwiftUI may keep both accessory placements alive through a transition.
  func setQuestionSurface(
    _ surface: QuestionSurface?, id: UUID, worker: @escaping @MainActor () async -> RecordSync?
  ) {
    guard questionSurfaces.update(surface, for: id) else { return }
    questionDriver?.cancel()
    questionDriver = nil
    questionObservationID = nil
    questionContext = nil
    guard let surface = questionSurfaces.current, let entry = surface.entry else {
      shownQuestionMealID = nil
      return
    }
    questionDriver = Task { [weak self] in
      guard let worker = await worker(), !Task.isCancelled else { return }
      await self?.observeQuestion(worker: worker, entry: entry, online: surface.online)
    }
  }

  /// Captures the previous meal at the foreground clock, even when initial receipt took longer.
  private func observeQuestion(
    worker: RecordSync, entry: RecordBandForeground.Entry, online: Bool
  ) async {
    let observation = UUID()
    questionObservationID = observation
    defer {
      if questionObservationID == observation {
        questionContext = nil
        shownQuestionMealID = nil
      }
    }
    if questionEntry != entry {
      questionEntry = entry
      questionScope = .init()
      questionSnapshot = nil
      questionContext = nil
      shownQuestionMealID = nil
      nextMealOpening = nil
    }
    if !questionScope.hasCaptured {
      let request = RecordReadRequest(
        nowMs: entry.atMs, offsetMinutes: entry.offsetMinutes, online: online)
      guard let captured = try? await storage.recordSnapshot(request),
        !Task.isCancelled, questionObservationID == observation
      else { return }
      let meal = captured.meal
      let previous =
        captured.band == .previous
        && meal?.items.last.map { $0.atMs <= entry.atMs } == true
      questionScope.capture(previousMealID: previous ? meal?.id : nil)
      questionSnapshot = captured
      reconcileQuestionWithBand()
    }
    guard let questionSnapshot, questionScope.candidateID != nil else { return }
    let canShow = permitsQuestion(in: entry, mealID: previousMealID)
    let context = RecordFeelingQuestionContext(
      foreground: questionSnapshot, foregroundID: entry.id, online: online,
      canShow: canShow, offsetMinutes: entry.offsetMinutes)
    questionContext = context
    questionWorker = worker
    if !canShow { shownQuestionMealID = nil }
    do {
      for try await decision in try await worker.observeFeelingQuestion(context) {
        guard !Task.isCancelled, questionObservationID == observation else { return }
        let mealID = decision.mealId.flatMap(UUID.init(uuidString:))
        if decision.display == .none
          || !canShow || !permitsQuestion(in: entry, mealID: mealID)
        {
          shownQuestionMealID = nil
        } else if shownQuestionMealID != mealID {
          let shown = await worker.showFeelingQuestion(context) { [weak self] in
            self?.permitsQuestion(in: entry, mealID: mealID) == true
          }
          guard !Task.isCancelled, questionObservationID == observation else { return }
          shownQuestionMealID = shown?.mealId.flatMap(UUID.init(uuidString:))
        }
      }
    } catch {}
  }

  func showsQuestion(in entry: RecordBandForeground.Entry?, uncovered: Bool) -> Bool {
    guard let entry, questionEntry == entry, snapshot?.band == .previous,
      shownQuestionMealID == snapshot?.meal?.id
    else { return false }
    return questionScope.permits(
      mealID: shownQuestionMealID, uncovered: uncovered, notice: notice != nil || toast != nil)
  }

  private func permitsQuestion(in entry: RecordBandForeground.Entry, mealID: UUID?) -> Bool {
    guard let surface = questionSurfaces.current, surface.entry == entry,
      previousMealID == mealID
    else { return false }
    return questionScope.permits(
      mealID: mealID, uncovered: surface.uncovered, notice: notice != nil || toast != nil)
  }

  /// Resolves the origin before the existing sheet opens. Its presenter may consume it once.
  func prepareQuestionOpening(_ tapped: RecordSnapshot) async -> Bool {
    guard !openingQuestion, let meal = tapped.meal else { return false }
    discardMealOpening()
    guard let context = questionContext, let worker = questionWorker,
      let entry = questionEntry, permitsQuestion(in: entry, mealID: meal.id)
    else { return true }
    openingQuestion = true
    defer { openingQuestion = false }
    let origin = await worker.openFeelingQuestion(context) { [weak self] in
      self?.permitsQuestion(in: entry, mealID: meal.id) == true
    }
    if let origin, origin.mealID == meal.id, questionSurfaces.current?.entry == entry,
      snapshot?.meal?.id == meal.id
    {
      let items = snapshot?.meal?.items.map(\.id) ?? []
      nextMealOpening = RecordBandMealOpening(
        mealID: meal.id,
        itemID: RecordBandQuestionScope.itemToOpen(recommended: origin.itemID, items: items),
        question: origin)
      shownQuestionMealID = nil
    }
    return true
  }

  func takeMealOpening(for mealID: UUID) -> RecordBandMealOpening? {
    defer { discardMealOpening() }
    return nextMealOpening?.mealID == mealID ? nextMealOpening : nil
  }

  func discardMealOpening() {
    nextMealOpening = nil
  }

  /// Resolves a picked shop and formats the place on either recording surface.
  func placeWords(for place: RecordPlace?, locating: Bool) async -> RecordWords.Place {
    let name: String?
    if case .shop(let id) = place {
      name = try? await storage.recordShopLabel(id: id)
    } else {
      name = nil
    }
    return RecordWords.previewPlace(place, locating: locating, shopName: name)
  }

  /// Displays a transient notice without shifting the accessory.
  func say(
    _ notice: Notice, untilPermission: Bool = false, savedMeals: Int = 1, savedDishes: Int = 1
  ) {
    expiry?.cancel()
    self.notice = notice
    if notice == .kept {
      keptMeals = savedMeals
      keptDishes = savedDishes
      toast = nil
      if !untilPermission { expireNotice() }
    } else {
      toast = notice.makeToast()
    }
  }

  /// Starts the four-second lifetime after the system permission prompt leaves.
  func expireNotice() {
    expiry?.cancel()
    let current = notice
    expiry = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(4)) } catch { return }
      guard let self, notice == current else { return }
      notice = nil
    }
  }

  /// Ends a notice when the user leaves the accessory for another action.
  func clearNotice() {
    expiry?.cancel()
    notice = nil
    toast = nil
  }

  /// Opening the meal puts away its save confirmation while keeping any toast.
  func clearSaveConfirmation() {
    guard notice == .kept else { return }
    expiry?.cancel()
    notice = nil
  }

  /// Ends the visible notice without clearing a save confirmation underneath it.
  func dismissToast() {
    toast = nil
    if notice != .kept { clearNotice() }
  }

  /// Exposes the completed removal event to the later meal sheet.
  func didRemove(photoIsInRoll: Bool) {
    say(photoIsInRoll ? .removedInRoll : .removed)
  }
}

/// Reopens the observation at the store's next clock-only boundary for either surface.
@MainActor enum RecordSnapshotObservation {
  /// Watches a band or pinned sheet until its owner returns false or cancels the task.
  static func read(
    storage: RecordStorage, online: Bool, mealID: UUID? = nil,
    now: @escaping @Sendable () -> Int64 = { RecordClock.milliseconds() },
    retryDelay: Duration = .seconds(1),
    willRead: () -> Void = {},
    apply: (RecordSnapshot) -> Bool
  ) async {
    while !Task.isCancelled {
      willRead()
      let request = RecordReadRequest(
        nowMs: now(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: online, mealID: mealID)
      do {
        let observation = try await storage.observeRecords(request, nowMs: now)
        let (updates, sink) = AsyncStream.makeStream(
          of: RecordSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        let producer = Task {
          defer { sink.finish() }
          do {
            for try await value in observation {
              guard !Task.isCancelled else { return }
              sink.yield(value)
            }
          } catch {
            try? await Task.sleep(for: retryDelay)
          }
        }
        var deadline: Task<Void, Never>?
        for await value in updates {
          guard !Task.isCancelled else { break }
          if !apply(value) {
            producer.cancel()
            deadline?.cancel()
            return
          }
          deadline?.cancel()
          if let at = value.refreshAtMs {
            deadline = Task {
              let delay = max(1, at - now())
              do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
              sink.finish()
            }
          }
        }
        producer.cancel()
        deadline?.cancel()
      } catch {
        if Task.isCancelled { break }
        try? await Task.sleep(for: retryDelay)
      }
    }
  }
}

/// Supplies stable clock and UUID values without deciding membership in the screen layer.
enum RecordClock {
  /// Returns the same millisecond rounding used by storage.
  nonisolated static func milliseconds(_ date: Date = .now) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }

  /// Allocates a record identifier once at the originating operation.
  nonisolated static func id(at time: Int64 = milliseconds()) -> UUID {
    UUID.screenRecordID(atMs: time)
  }
}
