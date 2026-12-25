import Foundation
import HONOMEAPI
import HONOMEDesign
import HONOMEDomain
import HONOMELocation
import HONOMEStore
import Observation

/// Owns an observed meal and the identity of each operation opened from its grid.
@MainActor @Observable
final class RecordMealFlow {
  enum Problem { case removal, place }

  let id: UUID
  let roll: RecordRollFlow
  private let band: RecordBandModel
  private let resolver: any RegionResolving
  private(set) var snapshot: RecordSnapshot
  private(set) var meal: RecordMealView
  private(set) var closed = false
  private(set) var working = false
  var shownPhoto: UUID?
  var removing: UUID?
  var editingPlace = false
  var problem: Problem?
  /// Receives the visible item IDs from transfer integration when available.
  var unsentItemIDs: Set<UUID> = []

  var isCurrent: Bool {
    guard let observed = band.snapshot else {
      return snapshot.band == .current && snapshot.meal?.id == id
    }
    return observed.band == .current && observed.meal?.id == id
  }
  var storage: RecordStorage { band.storage }
  var unsentCount: Int { meal.items.filter { unsentItemIDs.contains($0.id) }.count }

  /// Pins the sheet to the identity tapped in the strip, even if another meal becomes current.
  init(
    meal: RecordMealView, snapshot: RecordSnapshot, band: RecordBandModel,
    roll: RecordRollFlow, resolver: any RegionResolving
  ) {
    id = meal.id
    self.meal = meal
    self.snapshot = snapshot
    self.band = band
    self.roll = roll
    self.resolver = resolver
  }

  /// Reads the pinned meal and closes confirmations whose item was removed meanwhile.
  func observe(online: Bool) async {
    while !Task.isCancelled && !closed {
      do {
        for try await value in try await storage.observeRecords(request(online: online)) {
          guard !Task.isCancelled, !closed else { return }
          apply(value)
        }
        return
      } catch {
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
      }
    }
  }

  /// Changes the observed meal without switching another open modal to an unrelated item.
  private func apply(_ value: RecordSnapshot) {
    snapshot = value
    guard let next = value.sheet, !next.items.isEmpty else {
      closed = true
      return
    }
    meal = next
    if let removing, !next.items.contains(where: { $0.id == removing }) { self.removing = nil }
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
    guard isCurrent, !closed, !working else { return }
    let shown = meal
    working = true
    editingPlace = false
    Task {
      defer { working = false }
      do {
        _ = try await storage.changeMealPlace(
          shown: shown, place: place, atMs: RecordClock.milliseconds())
      } catch { problem = .place }
    }
  }

  /// Removes the exact item named by the confirmation, preserving Photos.
  func remove(_ itemID: UUID, online: Bool) {
    guard isCurrent, !closed, !working, meal.items.contains(where: { $0.id == itemID }) else {
      return
    }
    removing = nil
    working = true
    Task {
      defer { working = false }
      do {
        let result = try await storage.removeItem(itemID, request: request(online: online))
        apply(result.snapshot)
        band.snapshot = result.snapshot
        if closed { band.didRemove(photoIsInRoll: result.wasInCameraRoll) }
      } catch { problem = .removal }
    }
  }

  /// Opens the selected original and invalidates any result from the previous viewer.
  func showPhoto(_ itemID: UUID) {
    roll.clearDownload()
    shownPhoto = itemID
  }

  /// Returns from the viewer to the same print.
  func hidePhoto() {
    roll.clearDownload()
    shownPhoto = nil
  }

  /// Starts an explicit download of the photo associated with this live item.
  func download(_ item: RecordItemView) {
    guard meal.items.contains(where: { $0.id == item.id }), let photo = item.photoID else { return }
    roll.download(photo)
  }

  /// Supplies both the band and the pinned sheet to a single read transaction.
  private func request(online: Bool) -> RecordReadRequest {
    .init(
      nowMs: RecordClock.milliseconds(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
      online: online, mealID: id)
  }
}

extension RecordWords {
  /// Formats the photo's own timestamp using the recorded time-zone offset.
  static func dishTime(_ item: RecordItemView) -> String {
    guard let offset = item.offsetMinutes else { return "" }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let date = Date(timeIntervalSince1970: Double(item.atMs) / 1000 + Double(offset) * 60)
    let time = calendar.dateComponents([.hour, .minute], from: date)
    return "\(time.hour ?? 0):" + String(format: "%02d", time.minute ?? 0)
  }

  /// Adds today's explicit label and the item count to the strip's meal caption.
  static func mealCaption(_ meal: RecordMealView, in snapshot: RecordSnapshot, current: Bool)
    -> String
  {
    let kind = String(localized: current ? .mealNow : .mealEarlier)
    let when = detail(meal, in: snapshot).components(separatedBy: " · ").dropFirst().first ?? ""
    let firstDay = meal.items.last.flatMap { first in
      first.offsetMinutes.flatMap { dayOf(atMs: first.atMs, offsetMinutes: $0) }
    }
    let date =
      firstDay != nil && firstDay == snapshot.today
      ? String(localized: .mealToday) + " " + when : when
    let count = JapaneseCounter.join(meal.items.count, counter: String(localized: .mealDishes))
    return [kind, date, count].filter { !$0.isEmpty }.joined(separator: " · ")
  }
}
