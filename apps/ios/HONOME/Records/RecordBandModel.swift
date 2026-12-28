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
  var usage: UsageRecorder?
  var visiblePhotos: Set<UUID> = []
  var snapshot: RecordSnapshot? {
    didSet {
      if let snapshot {
        let previous = snapshot.band == .previous ? snapshot.meal?.id : nil
        questionScope.bandChanged(to: previous)
      }
    }
  }
  var receivingInitialRecords = false
  var keptPlaceChanged = false
  var notice: Notice?
  var toast: AppNotice?
  var startCamera: (() -> Void)?
  var cancelTransfers: (([UUID]) -> Void)?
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
  private var openingQuestion = false
  private var nextMealOpening: RecordBandMealOpening?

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
    await RecordSnapshotObservation.read(storage: storage, online: online) { value in
      snapshot = value
      return true
    }
  }

  /// Captures the previous meal at the foreground clock, even when initial receipt took longer.
  func observeQuestion(
    worker: RecordSync, entry: RecordBandForeground.Entry, online: Bool, uncovered: Bool
  ) async {
    let observation = UUID()
    questionObservationID = observation
    defer {
      if questionObservationID == observation { hideQuestion() }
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
      questionScope.bandChanged(to: snapshot?.band == .previous ? snapshot?.meal?.id : nil)
    }
    guard let questionSnapshot, questionScope.candidateID != nil else { return }
    let canShow = questionScope.permits(
      mealID: snapshot?.meal?.id, uncovered: uncovered, notice: notice != nil || toast != nil)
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
          || !questionScope.permits(
            mealID: mealID, uncovered: canShow, notice: notice != nil || toast != nil)
        {
          shownQuestionMealID = nil
        } else if shownQuestionMealID != mealID {
          let shown = await worker.showFeelingQuestion(context)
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

  func hideQuestion() {
    questionObservationID = nil
    questionContext = nil
    shownQuestionMealID = nil
  }

  /// Resolves the origin before the existing sheet opens. Its presenter may consume it once.
  func prepareQuestionOpening(_ tapped: RecordSnapshot) async -> Bool {
    guard !openingQuestion, let meal = tapped.meal else { return false }
    discardMealOpening()
    guard let context = questionContext, let worker = questionWorker else { return true }
    let entry = questionEntry
    openingQuestion = true
    defer { openingQuestion = false }
    let origin = await worker.openFeelingQuestion(context)
    guard !Task.isCancelled, questionEntry == entry, questionContext?.canShow == true,
      questionScope.permits(
        mealID: snapshot?.meal?.id, uncovered: true, notice: notice != nil || toast != nil),
      snapshot?.meal?.id == meal.id
    else {
      return false
    }
    if let origin, origin.mealID == meal.id {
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

  /// Displays a transient notice without shifting the accessory.
  func say(_ notice: Notice, untilPermission: Bool = false) {
    expiry?.cancel()
    self.notice = notice
    if notice == .kept {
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
    apply: (RecordSnapshot) -> Bool
  ) async {
    while !Task.isCancelled {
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
