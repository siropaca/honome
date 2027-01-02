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

  /// Refreshes the pinned meal or marks it closed when it disappears, without switching another
  /// open modal to an unrelated item.
  private func apply(_ value: RecordSnapshot) {
    guard let next = value.sheet, !next.items.isEmpty else {
      // The open confirmation checks its own target, which can survive in another meal.
      if removal.confirmation == nil { removal.cancel() }
      hidePhoto()
      closed = true
      return
    }
    snapshot = value
    meal = next
    if let shownPhoto, !next.items.contains(where: { $0.id == shownPhoto }) { hidePhoto() }
  }

  /// Loads the recorded shops from the meal's stored position, not the device's.
  func catalog() async throws -> RecordShopCatalog {
    try await storage.previousShopCatalog(search: .sheet(id))
  }

  /// Resolves the area from the positions stored on the meal, even while a shop is selected.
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

  /// Pins the meal shown when the place picker opens.
  func openPlace() {
    guard !closed, placeOpening == nil else { return }
    placeOpening = meal
  }

  /// Releases the place picker’s retained meal.
  func closePlace() { placeOpening = nil }

  /// Queues a place change against the meal captured when the picker opened.
  func changePlace(_ place: RecordPlace) {
    defer { closePlace() }
    guard !closed, let shown = placeOpening else { return }
    enqueue(.place(place, shown: shown))
  }

  /// Reads the removal confirmation for the selected dish.
  func prepareRemoval(_ item: UUID) async {
    guard !closed else { return }
    await removal.prepare(.item(item))
  }

  /// Queues a confirmed removal with the origin sheet’s writes.
  func removeConfirmed(_ shown: RecordRemovalFlow.Confirmation, online: Bool) {
    guard removal.beginCommit(shown) else { return }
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

  /// Applies the snapshot returned by the removal transaction.
  private func apply(_ result: RecordRemoval) { apply(result.snapshot) }
}

/// Runs the same confirmation and transaction for a sheet or a review.
@MainActor @Observable
final class RecordRemovalFlow {
  struct Confirmation: Identifiable {
    let id: UUID
    let value: RecordRemovalConfirmation

    /// Retains the identity used by the displayed confirmation.
    init(id: UUID = UUID(), value: RecordRemovalConfirmation) {
      self.id = id
      self.value = value
    }

    var orderedPhotos:
      [(item: RecordRemovalConfirmation.Item, photo: RecordRemovalConfirmation.Photo)]
    {
      let owners = Dictionary(
        value.items.flatMap { item in item.photos.map { ($0.itemID, item) } },
        uniquingKeysWith: { first, _ in first })
      return value.photos.compactMap { photo in
        owners[photo.itemID].map { ($0, photo) }
      }
    }

    var note: String {
      let item = value.items.first
      return RecordItemRemovalConfirmation(
        inRoll: item?.photos.contains(where: \.isInCameraRoll) == true,
        removesMealMemo: value.clearsMealMemo && value.hasMealMemo, photoCount: value.photoCount,
        writtenGroupCount: item?.hasWrittenWithoutPhoto == true ? item?.memberIDs.count : nil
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

  /// Scopes a removal flow to one meal and its record storage.
  init(
    mealID: UUID, band: RecordBandModel,
    now: @escaping @Sendable () -> Int64 = { RecordClock.milliseconds() }
  ) {
    self.mealID = mealID
    self.band = band
    self.now = now
  }

  var presenting: Bool { target != nil || committing || problem != nil }

  /// Loads a confirmation and discards responses from superseded requests.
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
      let originals = Set(shown.value.items.flatMap(\.memberIDs))
      var leftMeal = false
      await RecordSnapshotObservation.read(
        storage: band.storage, online: online, mealID: shown.value.mealID, now: now
      ) { snapshot in
        guard confirmation?.id == shown.id, confirmation?.value == shown.value else { return false }
        if committing { return true }
        if let meal = snapshot.sheet {
          switch shown.value.target {
          case .meal: return true
          case .item(let id):
            if meal.items.contains(where: { item in
              item.id == id || item.members.contains { originals.contains($0.id) }
            }) {
              return true
            }
          }
        }
        leftMeal = true
        return false
      }
      // An item can disappear from the displayed meal after a split and still be removable.
      if leftMeal {
        do {
          let exists = try await hasVisibleTarget(for: shown)
          if !exists, !Task.isCancelled, confirmation?.value == shown.value {
            cancel(shown.id)
          }
        } catch {
          // A failed read does not establish that the target is gone.
        }
      }
    } else {
      await waitForCompleteness(shown)
    }
  }

  /// Completeness is stored independently of the visible records. Watch only during this prompt.
  private func waitForCompleteness(_ shown: Confirmation) async {
    guard !shown.value.canRemove else { return }
    while confirmation?.id == shown.id, confirmation?.value == shown.value {
      do {
        try await Task.sleep(for: .milliseconds(500))
        let current = try await band.storage.removalConfirmation(for: shown.value.target)
        guard !Task.isCancelled, confirmation?.id == shown.id,
          confirmation?.value == shown.value
        else { return }
        guard let current else {
          cancel()
          return
        }
        if current != shown.value {
          replace(shown, with: current)
          return
        }
      } catch {
        guard !Task.isCancelled, confirmation?.id == shown.id,
          confirmation?.value == shown.value
        else { return }
        confirmation = nil
        problem = .removal(.init(error: error))
        return
      }
    }
  }

  /// Checks whether the dish or one of its original items can still be removed.
  private func hasVisibleTarget(for shown: Confirmation) async throws -> Bool {
    let originals = Set(shown.value.items.flatMap(\.memberIDs))
    let itemIDs = Set(shown.value.items.map(\.id))
    var targets = [shown.value.target]
    if case .item(let id) = shown.value.target {
      targets += originals.subtracting([id]).map(RecordRemovalTarget.item)
    }
    for target in targets {
      if let value = try await band.storage.removalConfirmation(for: target),
        value.items.contains(where: { item in
          itemIDs.contains(item.id) || item.memberIDs.contains(where: originals.contains)
        })
      {
        return true
      }
    }
    return false
  }

  /// Clears the matching confirmation and invalidates its pending read.
  func cancel(_ id: UUID? = nil) {
    guard !committing, id == nil || confirmation?.id == id else { return }
    target = nil
    reading = nil
    confirmation = nil
    problem = nil
  }

  /// Claims the exact confirmation before either presentation can submit it.
  func beginCommit(_ shown: Confirmation) -> Bool {
    guard !committing, confirmation?.id == shown.id, confirmation?.value == shown.value,
      shown.value.canRemove
    else { return false }
    committing = true
    // The system closes an item's alert with the press. A meal's sheet stays up until the write.
    if case .item = shown.value.target { confirmation = nil }
    return true
  }

  /// A sheet swaps its contents in place. An alert has to open again to show other words.
  private func replace(_ shown: Confirmation, with fresh: RecordRemovalConfirmation) {
    if case .meal = fresh.target {
      confirmation = .init(id: shown.id, value: fresh)
    } else {
      confirmation = .init(value: fresh)
    }
  }

  /// Starts the removal after claiming the confirmation.
  func commit(
    _ shown: Confirmation, online: Bool, beforeApplying: @escaping () async -> Void = {}
  ) {
    guard beginCommit(shown) else { return }
    Task {
      await finishCommit(shown, online: online, beforeApplying: beforeApplying, applied: { _ in })
    }
  }

  /// Applies the stored result or requests a new confirmation when the record changed.
  func finishCommit(
    _ shown: Confirmation, online: Bool, beforeWrite: () async throws -> Void = {},
    beforeApplying: () async -> Void = {},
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
        await beforeApplying()
        confirmation = nil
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
        target = fresh.target
        replace(shown, with: fresh)
      case .noTarget:
        confirmation = nil
        target = nil
      }
    } catch {
      confirmation = nil
      problem = .removal(.init(error: error))
    }
  }

}

struct RecordItemRemovalConfirmation {
  let inRoll: Bool
  let removesMealMemo: Bool
  var photoCount = 1
  var writtenGroupCount: Int?

  var note: String {
    let detail = String(localized: removalNote)
    let group: String
    if let writtenGroupCount, writtenGroupCount > 1 {
      group =
        String(localized: .mealRemoveJoinedBefore)
        + RecordWords.count(writtenGroupCount, .mealRemoveJoinedAfter)
    } else {
      group = ""
    }
    let photos =
      photoCount > 1
      ? String(localized: .mealRemovePhotosBefore)
        + RecordWords.count(photoCount, .mealRemovePhotosAfter)
      : ""
    return group + photos + detail
  }

  private var removalNote: LocalizedStringResource {
    if photoCount == 0 {
      return removesMealMemo ? .mealRemoveMemoNoteNoPhoto : .mealRemoveNoteNoPhoto
    }
    if removesMealMemo { return inRoll ? .mealRemoveMemoNoteInRoll : .mealRemoveMemoNote }
    return inRoll ? .mealRemoveNoteInRoll : .mealRemoveNote
  }
}
