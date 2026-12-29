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
  private let beforeWrite: @MainActor () async throws -> Void
  private var pending: [Write] = []
  private var visiblePrints: Set<UUID> = []

  private enum Write {
    case place(RecordPlace, shown: RecordMealView)
    case removal(UUID, online: Bool, expected: RecordRemovalContext?)

    func problem(for error: any Error) -> Problem {
      let reason = Problem.Reason(error: error)
      switch self {
      case .place: return .place(reason)
      case .removal: return .removal(reason)
      }
    }
  }
  private(set) var snapshot: RecordSnapshot
  private(set) var meal: RecordMealView
  private(set) var closed = false
  private(set) var working = false
  var shownPhoto: UUID?
  struct RemovalConfirmation {
    let id = UUID()
    let item: RecordItemView
    let context: RecordRemovalContext

    var note: LocalizedStringResource {
      if context.isLastItem, context.hasMealMemo {
        return item.isInCameraRoll ? .mealRemoveMemoNoteInRoll : .mealRemoveMemoNote
      }
      return item.isInCameraRoll ? .mealRemoveNoteInRoll : .mealRemoveNote
    }
  }

  var removing: UUID?
  private var removalRead: UUID?
  var removalConfirmation: RemovalConfirmation?
  var editingPlace = false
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

  /// Closes a confirmation when the band no longer considers this meal current.
  func currentMealChanged() {
    if !isCurrent { invalidateRemoval() }
  }

  /// Changes the observed meal without switching another open modal to an unrelated item.
  private func apply(_ value: RecordSnapshot) {
    guard let next = value.sheet, !next.items.isEmpty else {
      // Keep the place picker mounted for the shared exit animation. A leaving sheet raises no
      // alert: the item it would name is already gone with the meal.
      cancelRemoval()
      hidePhoto()
      closed = true
      return
    }
    if value.band != .current || value.meal?.id != id { invalidateRemoval() }
    snapshot = value
    meal = next
    if let removing, !next.items.contains(where: { $0.id == removing }) { invalidateRemoval() }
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

  /// Commits the shown meal and closes only the place picker.
  func changePlace(_ place: RecordPlace) {
    defer { editingPlace = false }
    guard !closed else { return }
    guard isCurrent else {
      problem = .place(.mealChanged)
      return
    }
    enqueue(.place(place, shown: meal))
  }

  func cancelRemoval() {
    removing = nil
    removalRead = nil
    removalConfirmation = nil
  }

  /// A late dismissal of an old alert must not clear the replacement confirmation.
  func dismissRemovalConfirmation(_ id: UUID?) {
    guard let id, removalConfirmation?.id == id else { return }
    cancelRemoval()
  }

  private func invalidateRemoval() {
    guard removing != nil || removalConfirmation != nil else { return }
    cancelRemoval()
    problem = .removal(.mealChanged)
  }

  func confirmRemoval(_ itemID: UUID, online: Bool) async {
    guard !closed else { return }
    guard isCurrent, let item = meal.items.first(where: { $0.id == itemID }) else {
      cancelRemoval()
      problem = .removal(.mealChanged)
      return
    }
    let read = UUID()
    removalRead = read
    removing = itemID
    do {
      let context = try await storage.removalContext(itemID, request: request(online: online))
      guard removalRead == read else { return }
      guard isCurrent, let context, context.mealID == id, context.isCurrentMeal else {
        invalidateRemoval()
        return
      }
      removalConfirmation = .init(item: item, context: context)
    } catch {
      guard removalRead == read else { return }
      cancelRemoval()
      problem = .removal(.init(error: error))
    }
  }

  /// Queues the exact item and context named by the confirmation, preserving Photos.
  func remove(
    _ itemID: UUID, online: Bool, expected: RecordRemovalContext? = nil
  ) {
    cancelRemoval()
    guard !closed else { return }
    guard isCurrent, meal.items.contains(where: { $0.id == itemID }) else {
      problem = .removal(.mealChanged)
      return
    }
    enqueue(.removal(itemID, online: online, expected: expected))
  }

  /// Runs one writer at a time and revalidates queued operations against the visible meal.
  private func enqueue(_ write: Write) {
    pending.append(write)
    guard !working else { return }
    working = true
    Task {
      defer { working = false }
      while !pending.isEmpty {
        let next = pending.removeFirst()
        do {
          try await beforeWrite()
          guard !closed else { continue }
          guard isCurrent else {
            problem = next.problem(for: RecordStoreError.staleRevision)
            continue
          }
          try await perform(next)
        } catch RecordMemoError.removalConfirmationChanged {
          if case .removal(let itemID, let online, _) = next {
            await confirmRemoval(itemID, online: online)
          }
        } catch {
          if !closed { problem = next.problem(for: error) }
        }
      }
    }
  }

  /// Applies each completed write before the queue proceeds to the next one.
  private func perform(_ write: Write) async throws {
    switch write {
    case .place(let place, let shown):
      _ = try await storage.changeMealPlace(shown: shown, place: place, atMs: now())
      band.recordPlaceUsage(place)
    case .removal(let itemID, let online, let expected):
      guard meal.items.contains(where: { $0.id == itemID }) else {
        throw RecordStoreError.notFound
      }
      let read = request(online: online)
      let context: RecordRemovalContext
      if let expected {
        context = expected
      } else {
        guard let current = try await storage.removalContext(itemID, request: read) else {
          throw RecordStoreError.notFound
        }
        if current.isCurrentMeal, current.isLastItem, current.hasMealMemo {
          throw RecordMemoError.removalConfirmationChanged
        }
        context = current
      }
      guard context.isCurrentMeal, context.mealID == id else {
        throw RecordStoreError.staleRevision
      }
      let result = try await storage.removeItem(
        itemID, request: read, expected: context)
      if result.committedRemoval { band.recordUsage { await $0.remove() } }
      apply(result.snapshot)
      band.snapshot = result.snapshot
      for photo in result.retiredPhotos { await thumbnails.remove(photoID: photo) }
      band.cancelTransfers?(result.cancelledTransfers)
      if closed { band.didRemove(photoIsInRoll: result.wasInCameraRoll) }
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

  /// Supplies both the band and the pinned sheet to a single read transaction.
  private func request(online: Bool) -> RecordReadRequest {
    .init(
      nowMs: now(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
      online: online, mealID: id)
  }
}
