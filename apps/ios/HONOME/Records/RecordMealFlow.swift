import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMELocation
import HONOMEStore
import Observation

/// Owns an observed meal and the identity of each operation opened from its grid.
@MainActor @Observable
final class RecordMealFlow {
  enum Problem: Equatable {
    case removal(Reason)
    case place(Reason)

    enum Reason: Equatable {
      case mealChanged, outOfSpace, other

      /// Distinguishes a changed meal from a storage failure without inferring either from I/O alone.
      init(error: any Error) {
        switch error as? RecordStoreError {
        case .staleRevision, .notFound: self = .mealChanged
        case .insufficientSpace: self = .outOfSpace
        default: self = StoreError.isOutOfSpace(error) ? .outOfSpace : .other
        }
      }
    }

    var title: LocalizedStringResource {
      switch self {
      case .removal: .mealRemoveFailed
      case .place: .mealPlaceFailed
      }
    }

    var note: LocalizedStringResource {
      switch self {
      case .removal(.outOfSpace): .mealRemoveFailedNote
      case .place(.outOfSpace): .mealPlaceFailedNote
      case .removal(.mealChanged), .place(.mealChanged): .mealChangedNote
      case .removal(.other), .place(.other): .mealTryAgainNote
      }
    }
  }

  let id: UUID
  let questionOpening: RecordBandModel.RecordBandMealOpening?
  private let band: RecordBandModel
  private let resolver: any RegionResolving
  private let now: @Sendable () -> Int64
  let removal: RecordRemovalFlow
  private let beforeWrite: @MainActor () async throws -> Void
  private var pending: [Write] = []
  private var visiblePrints: Set<UUID> = []

  private enum Write {
    case place(RecordPlace, shown: RecordMealView)
    case removal(RecordRemovalFlow.Confirmation, online: Bool)
  }

  private(set) var snapshot: RecordSnapshot
  private(set) var meal: RecordMealView
  private(set) var closed = false
  private(set) var working = false
  var shownPhoto: UUID?
  private(set) var placeOpening: RecordMealView?
  var editingPlace: Bool { placeOpening != nil }
  var problem: Problem?
  var unsentItemIDs: Set<UUID> { meal.visibleUnsentItemIDs }

  var isCurrent: Bool {
    guard let observed = band.snapshot else {
      return snapshot.band == .current && snapshot.meal?.id == id
    }
    return observed.band == .current && observed.meal?.id == id
  }
  var bandModel: RecordBandModel { band }
  var storage: RecordStorage { band.storage }
  var thumbnails: RecordThumbnailCache { band.thumbnails }
  var visiblePhotos: Set<UUID> {
    guard !closed, !editingPlace else { return [] }
    let visible = shownPhoto.map { Set([$0]) } ?? visiblePrints
    return Set(meal.items.filter { visible.contains($0.id) }.compactMap(\.photoID))
  }
  var unsentCount: Int { unsentItemIDs.count }

  /// Retains the originals of the grid cells inside the scroll viewport.
  func setPrintVisible(_ id: UUID, _ shown: Bool) {
    if shown { visiblePrints.insert(id) } else { visiblePrints.remove(id) }
  }

  /// Pins the sheet to the identity tapped in the strip, even if another meal becomes current.
  init(
    meal: RecordMealView, snapshot: RecordSnapshot, band: RecordBandModel,
    resolver: any RegionResolving,
    questionOpening: RecordBandModel.RecordBandMealOpening? = nil,
    now: @escaping @Sendable () -> Int64 = { RecordClock.milliseconds() },
    beforeWrite: @escaping @MainActor () async throws -> Void = {}
  ) {
    id = meal.id
    removal = RecordRemovalFlow(mealID: meal.id, band: band, now: now)
    self.questionOpening = questionOpening
    self.meal = meal
    self.snapshot = snapshot
    self.band = band
    self.resolver = resolver
    self.now = now
    self.beforeWrite = beforeWrite
  }

  /// Reads the pinned meal and closes confirmations whose item was removed meanwhile.
  func observe(online: Bool) async {
    guard !closed else { return }
    await RecordSnapshotObservation.read(
      storage: storage, online: online, mealID: id, now: now, retryDelay: .milliseconds(250)
    ) { value in
      apply(value)
      return !closed
    }
  }

  /// Changes the observed meal without switching another open modal to an unrelated item.
  private func apply(_ value: RecordSnapshot) {
    guard let next = value.sheet, !next.items.isEmpty else {
      // Keep the place picker mounted for the shared exit animation. A leaving sheet raises no
      // alert: the item it would name is already gone with the meal.
      removal.cancel()
      hidePhoto()
      closed = true
      return
    }
    snapshot = value
    meal = next
    if let shownPhoto, !next.items.contains(where: { $0.id == shownPhoto }) { hidePhoto() }
  }

  /// Loads the catalog from the meal's stored location, independently of the device's position.
  func catalog() async throws -> RecordShopCatalog {
    try await storage.previousShopCatalog(search: .sheet(id))
  }

  /// Makes the measured region available even if an explicit shop is currently selected.
  func area() async -> RecordPlace? {
    guard let item = meal.items.first(where: { $0.position != nil }),
      let position = item.position, let accuracy = position.point.accuracyM,
      let fix = CaptureLocation(
        latitude: position.point.lat, longitude: position.point.lon,
        accuracy: accuracy,
        measuredAt: Date(
          timeIntervalSince1970: Double(position.measuredAtMs ?? item.atMs) / 1000),
        reduced: position.reduced),
      let result = await resolver.region(fix)
    else {
      if case .region = meal.place.joiningSelection { return meal.place.joiningSelection }
      return nil
    }
    let level: PlaceRecordBodyDecisionRegionLevel =
      switch result.level {
      case .town: .town
      case .groupedTown: .group
      case .municipality: .municipality
      }
    return .region(
      .init(
        datasetYear: result.datasetYear, areaCode: result.areaCode, level: level,
        originalName: result.originalName, label: result.label,
        dictionaryVersion: result.dictionaryVersion))
  }

  func openPlace() {
    guard !closed, placeOpening == nil else { return }
    placeOpening = meal
  }

  func closePlace() { placeOpening = nil }

  /// Commits the meal and displayed decision captured when the picker opened.
  func changePlace(_ place: RecordPlace) {
    defer { closePlace() }
    guard !closed, let shown = placeOpening else { return }
    enqueue(.place(place, shown: shown))
  }

  func prepareRemoval(_ item: UUID) async {
    guard !closed else { return }
    await removal.prepare(.item(item))
  }

  func removeConfirmed(_ shown: RecordRemovalFlow.Confirmation, online: Bool) {
    guard !closed, removal.beginCommit(shown) else { return }
    enqueue(.removal(shown, online: online))
  }

  /// Runs place changes and the confirmed removal in order for this sheet.
  private func enqueue(_ write: Write) {
    pending.append(write)
    guard !working else { return }
    working = true
    Task {
      defer { working = false }
      while !pending.isEmpty {
        switch pending.removeFirst() {
        case .place(let place, let shown):
          do {
            try await beforeWrite()
            guard !closed else { continue }
            _ = try await storage.changeMealPlace(shown: shown, place: place, atMs: now())
            band.recordPlaceUsage(place)
          } catch {
            if !closed { problem = .place(.init(error: error)) }
          }
        case .removal(let shown, let online):
          await removal.finishCommit(
            shown, online: online, beforeWrite: beforeWrite, applied: apply)
        }
      }
    }
  }

  /// Opens the selected original.
  func showPhoto(_ itemID: UUID) {
    shownPhoto = itemID
  }

  /// Returns from the viewer to the same print.
  func hidePhoto() {
    shownPhoto = nil
  }

  private func apply(_ result: RecordRemoval) { apply(result.snapshot) }
}

/// Runs the same confirmation and transaction for a sheet or a review.
@MainActor @Observable
final class RecordRemovalFlow {
  struct Confirmation: Identifiable {
    let id = UUID()
    let value: RecordRemovalConfirmation

    var note: LocalizedStringResource {
      RecordItemRemovalConfirmation(
        inRoll: value.items.first?.photos.contains(where: \.isInCameraRoll) == true,
        removesMealMemo: value.clearsMealMemo && value.hasMealMemo
      ).note
    }
  }

  let band: RecordBandModel
  let mealID: UUID
  private var reading: UUID?
  private(set) var confirmation: Confirmation?
  private(set) var committing = false
  private(set) var target: RecordRemovalTarget?
  var problem: RecordMealFlow.Problem?

  private let now: @Sendable () -> Int64

  init(
    mealID: UUID, band: RecordBandModel,
    now: @escaping @Sendable () -> Int64 = { RecordClock.milliseconds() }
  ) {
    self.mealID = mealID
    self.band = band
    self.now = now
  }

  var presenting: Bool { target != nil || committing || problem != nil }

  func prepare(_ target: RecordRemovalTarget) async {
    guard !committing else { return }
    let read = UUID()
    reading = read
    self.target = target
    confirmation = nil
    problem = nil
    do {
      let value = try await band.storage.removalConfirmation(for: target)
      guard reading == read else { return }
      guard let value, value.mealID == mealID else {
        cancel()
        return
      }
      confirmation = .init(value: value)
    } catch {
      guard reading == read else { return }
      problem = .removal(.init(error: error))
    }
  }

  /// Closes the prompt if another window or a received removal takes its target away.
  func watchConfirmation(_ shown: Confirmation, online: Bool) async {
    if shown.value.canRemove {
      await RecordSnapshotObservation.read(
        storage: band.storage, online: online, mealID: mealID, now: now
      ) { snapshot in
        guard confirmation?.id == shown.id else { return false }
        if let meal = snapshot.sheet {
          switch shown.value.target {
          case .meal: return true
          case .item(let id):
            if meal.items.contains(where: { $0.id == id }) { return true }
          }
        }
        cancel(shown.id)
        return false
      }
    } else {
      await waitForCompleteness(shown)
    }
  }

  /// Completeness is stored independently of the visible records. Watch only during this prompt.
  private func waitForCompleteness(_ shown: Confirmation) async {
    guard !shown.value.canRemove else { return }
    while confirmation?.id == shown.id {
      do {
        try await Task.sleep(for: .milliseconds(500))
        let current = try await band.storage.removalConfirmation(for: shown.value.target)
        guard !Task.isCancelled, confirmation?.id == shown.id else { return }
        guard let current, current.mealID == mealID else {
          cancel()
          return
        }
        if current != shown.value {
          confirmation = .init(value: current)
          return
        }
      } catch {
        guard !Task.isCancelled, confirmation?.id == shown.id else { return }
        confirmation = nil
        problem = .removal(.init(error: error))
        return
      }
    }
  }

  func cancel(_ id: UUID? = nil) {
    guard !committing, id == nil || confirmation?.id == id else { return }
    target = nil
    reading = nil
    confirmation = nil
    problem = nil
  }

  func beginCommit(_ shown: Confirmation) -> Bool {
    guard !committing, confirmation?.id == shown.id, shown.value.canRemove else { return false }
    committing = true
    confirmation = nil
    return true
  }

  func commit(_ shown: Confirmation, online: Bool) {
    guard beginCommit(shown) else { return }
    Task { await finishCommit(shown, online: online, applied: { _ in }) }
  }

  func finishCommit(
    _ shown: Confirmation, online: Bool, beforeWrite: () async throws -> Void = {},
    applied: (RecordRemoval) -> Void
  ) async {
    defer { committing = false }
    do {
      try await beforeWrite()
      let request = RecordReadRequest(
        nowMs: now(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: online, mealID: mealID)
      switch try await band.storage.remove(shown.value, request: request) {
      case .removed(let result):
        target = nil
        applied(result)
        band.snapshot = result.snapshot
        if result.committedRemoval {
          band.onRemovalCommitted?(result.cancelledTransfers)
          band.recordUsage { await $0.remove() }
          if result.closedMeal { band.didRemove(photoIsInRoll: result.wasInCameraRoll) }
        }
        for photo in result.retiredPhotos { await band.thumbnails.remove(photoID: photo) }
      case .confirmationChanged(let fresh):
        confirmation = .init(value: fresh)
      case .noTarget:
        target = nil
      }
    } catch {
      problem = .removal(.init(error: error))
    }
  }

}

struct RecordItemRemovalConfirmation {
  let inRoll: Bool
  let removesMealMemo: Bool

  var note: LocalizedStringResource {
    if removesMealMemo { return inRoll ? .mealRemoveMemoNoteInRoll : .mealRemoveMemoNote }
    return inRoll ? .mealRemoveNoteInRoll : .mealRemoveNote
  }
}
