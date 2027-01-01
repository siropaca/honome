import Foundation
import HONOMEAccount
import HONOMEDomain
import HONOMELocation
import HONOMEShell
import HONOMEStore
import SwiftUI

/// One window's authenticated projections and photo demand.
@MainActor @Observable
final class DaysLive {
  let band: RecordBandModel
  let windowID = UUID()
  private(set) var content = DaysContent(state: .loading, days: [])
  private(set) var visiblePhotos: Set<UUID> = []
  private(set) var appearances: [String: DaysPhoto] = [:]
  private(set) var review: DaysMeal?
  private(set) var reviewID: UUID?
  private(set) var reviewLoading = false
  private(set) var expanded: ReviewEnlargement?
  private var feelingAnchor: CGRect?
  private var feelingOwner: DishFeelingSurface?

  @ObservationIgnored private var snapshot: RecordDaysSnapshot?
  @ObservationIgnored private var status: RecordDaysAvailability = .loading
  @ObservationIgnored private var viewport = DaysViewport()
  @ObservationIgnored private var listVisible = true
  @ObservationIgnored private var initialPhotos: Set<UUID>?
  @ObservationIgnored private var initialPhotoTask: Task<Void, Never>?
  @ObservationIgnored private var reviewVisible: [UUID] = []
  @ObservationIgnored private var expandedPhotoID: UUID?
  @ObservationIgnored private var reviewSource: RecordMealReview?
  @ObservationIgnored private var reviewShopRegion: String?
  @ObservationIgnored private var itemAppearances: [RecordDayItemAppearance] = []
  @ObservationIgnored private var appearanceWindowTask: Task<Void, Never>?
  @ObservationIgnored private var appearanceTask: Task<Void, Never>?
  @ObservationIgnored private var reviewTask: Task<Void, Never>?
  @ObservationIgnored private var reviewSyncTask: Task<Void, Never>?
  @ObservationIgnored private var reviewUnsent: Set<UUID> = []
  @ObservationIgnored private var priorityTask: Task<Void, Never>?
  @ObservationIgnored private var clockTask: Task<Void, Never>?
  @ObservationIgnored private var worker: RecordSync?
  @ObservationIgnored private var online: Bool
  @ObservationIgnored private var nameTasks: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private var names: [String: String] = [:]
  @ObservationIgnored private var observedIDs: Set<UUID> = []
  @ObservationIgnored private var explicitReview: UUID?
  @ObservationIgnored private var sheetPriority: [UUID] = []
  @ObservationIgnored private var cardPreviewPriority: [UUID] = []
  @ObservationIgnored private var stripPriority: [UUID] = []
  @ObservationIgnored private var active = false
  @ObservationIgnored private var runID = UUID()
  @ObservationIgnored private var clockRevision = 0

  struct ReviewEnlargement {
    let item: UUID
    let print: RecordMealPrint
    let frame: CGRect
    let returnFrame: () -> CGRect?
  }

  init(band: RecordBandModel, online: Bool = true) {
    self.band = band
    self.online = online
  }

  func run(worker: RecordSync?, active: Bool) async {
    let run = UUID()
    runID = run
    let previous = self.worker
    stop()
    self.worker = worker
    self.active = active
    if previous !== worker { await previous?.setPhotoPriority(nil, for: windowID) }
    guard runID == run, !Task.isCancelled else { return }
    guard active else {
      await worker?.setPhotoPriority(nil, for: windowID)
      return
    }
    observeAppearances()
    observeNames()
    observeReview()
    schedulePriority()
    defer { if runID == run { stop() } }
    async let values: Void = observeDays()
    async let photos: Void = observePreviews()
    async let firstUploads: Void = observeFirstUploads()
    _ = await (values, photos, firstUploads)
    if Task.isCancelled, runID == run { await worker?.setPhotoPriority(nil, for: windowID) }
  }

  private func stop() {
    active = false
    observedIDs = []
    appearanceWindowTask?.cancel()
    appearanceTask?.cancel()
    for task in nameTasks.values { task.cancel() }
    nameTasks = [:]
    reviewTask?.cancel()
    reviewSyncTask?.cancel()
    if reviewLoading {
      reviewLoading = false
      reviewTask = nil
    }
    priorityTask?.cancel()
    initialPhotoTask?.cancel()
    clockTask?.cancel()
  }

  private func observeDays() async {
    await RecordObservationRetry.run {
      for try await value in try await band.storage.observeDays() {
        guard !Task.isCancelled else { return }
        await apply(value)
      }
    }
  }

  private func apply(_ value: RecordDaysSnapshot) async {
    clockRevision += 1
    let revision = clockRevision
    let projection = await Task.detached(priority: .userInitiated) {
      DaysRecordProjection.content(value)
    }.value
    guard !Task.isCancelled, revision == clockRevision else { return }
    publishDays(value, projection: projection)
  }

  private func publishDays(_ value: RecordDaysSnapshot, projection: DaysContent) {
    snapshot = value
    if let pending = initialPhotos, !pending.isEmpty {
      let groups = projection.days.lazy.map(\.meals)
      let meals = (Array(groups) + [projection.undated ?? []]).lazy.flatMap { $0 }
      var remaining = Set(pending.map(\.uuidString))
      for meal in meals {
        for dish in meal.dishes { remaining.remove(dish.photo.id) }
        if remaining.isEmpty { break }
      }
      initialPhotos = Set(pending.filter { !remaining.contains($0.uuidString) })
      if initialPhotos?.isEmpty == true { initialPhotoTask?.cancel() }
    }
    applyState(to: projection)
    if let selected = reviewSource { publish(selected) }
    clockTask?.cancel()
    if let deadline = value.refreshAtMs {
      let delay = max(1, deadline - RecordClock.milliseconds())
      clockTask = Task { [weak self] in
        do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
        await self?.refreshClock()
      }
    }
  }

  private func applyState(to projection: DaysContent) {
    var next = projection
    switch status {
    case .loading:
      next.state =
        projection.days.isEmpty && projection.undated?.isEmpty != false
        ? .loading : .records
    case .empty, .removed: next.state = snapshot == nil ? .loading : .empty
    case .records: next.state = snapshot == nil ? .loading : .records
    }
    next.example = next.state == .empty ? DaysExample.content : nil
    next.photoLoading = initialPhotos?.isEmpty == true ? false : content.photoLoading ?? false
    if next != content { content = next }
    checkInitialPhotos()
  }

  func refreshClock() async {
    guard active else { return }
    if let value = try? await band.storage.daysSnapshot(request()) {
      await apply(value)
    }
  }

  enum ArrangementRefresh {
    case loaded(reviewID: UUID?)
    case superseded
    case failed
  }

  /// Installs the durable result while the user is still on the original review.
  func refreshArrangement(mealID: UUID?, replacing originalReview: UUID?) async
    -> ArrangementRefresh
  {
    for _ in 0..<2 {
      guard let value = try? await band.storage.arrangementPresentation(request(mealID: mealID))
      else { return .failed }
      let revision = clockRevision
      let projection = await Task.detached(priority: .userInitiated) {
        DaysRecordProjection.content(value.days)
      }.value
      if revision != clockRevision { continue }
      clockRevision += 1
      publishDays(value.days, projection: projection)
      band.snapshot = value.band
      guard reviewID == originalReview else { return .superseded }
      if let mealID, let source = value.review {
        setReview(mealID, explicit: false)
        reviewSource = source
        reviewUnsent = value.band.sheet?.visibleUnsentItemIDs ?? []
        reviewLoading = false
        publish(source)
      }
      return .loaded(reviewID: reviewID)
    }
    return .failed
  }

  func setAvailability(_ next: RecordDaysAvailability) {
    guard status != next else { return }
    status = next
    applyState(to: content)
  }

  private func observeFirstUploads() async {
    await RecordObservationRetry.run {
      for try await photos in try await band.storage.observeFirstUploadPhotos() {
        guard !Task.isCancelled else { return }
        band.firstUploadPhotos = photos
        refreshPhotoStates()
      }
    }
  }

  private var unavailablePhotos: Set<UUID> {
    (band.firstUploadPhotos?.waitingElsewhere ?? []).union(band.firstUploadPhotos?.lostHere ?? [])
  }

  func refreshPhotoStates() {
    publishAppearances()
    if let source = reviewSource { publish(source) }
    initialPhotos?.subtract(unavailablePhotos)
    if initialPhotos?.isEmpty == true {
      initialPhotoTask?.cancel()
      content.photoLoading = false
    } else {
      checkInitialPhotos()
    }
    schedulePriority()
  }

  private func observePreviews() async {
    for await id in await band.storage.recordPreviewChanges() {
      guard !Task.isCancelled else { return }
      band.previewVersions[id, default: 0] += 1
      if initialPhotos?.contains(id) == true { checkInitialPhotos() }
      if itemAppearances.contains(where: { $0.photo?.photoID == id }) { publishAppearances() }
      if let source = reviewSource,
        source.items.contains(where: { $0.photos.contains { $0.photoID == id } })
      {
        publish(source)
      }
    }
  }

  func setViewport(_ next: DaysViewport) {
    guard viewport != next else { return }
    let firstVisible = viewport.visible.isEmpty && !next.visible.isEmpty && !next.fast
    viewport = next
    updateVisiblePhotos()
    if initialPhotos == nil, content.state == .records, !next.visible.isEmpty {
      initialPhotos = Set(next.visible.compactMap { UUID(uuidString: $0.photo.id) })
        .subtracting(unavailablePhotos)
      checkInitialPhotos()
    }
    updateAppearanceWindow(immediate: firstVisible)
    schedulePriority(immediate: firstVisible)
  }

  func setListVisible(_ visible: Bool) {
    guard listVisible != visible else { return }
    listVisible = visible
    updateVisiblePhotos()
    updateAppearanceWindow(immediate: true)
    schedulePriority(immediate: visible)
  }

  func setOnline(_ online: Bool) {
    guard self.online != online else { return }
    self.online = online
    observeReviewReceipts()
  }

  private func updateAppearanceWindow(immediate: Bool) {
    appearanceWindowTask?.cancel()
    if immediate {
      observeAppearances()
      observeNames()
    } else {
      appearanceWindowTask = Task { [weak self] in
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        guard let self else { return }
        observeAppearances()
        observeNames()
      }
    }
  }

  private func observeAppearances() {
    guard active else { return }
    let ids =
      listVisible
      ? Set((viewport.observed + viewport.visible).compactMap { UUID(uuidString: $0.id) })
      : []
    guard ids != observedIDs else { return }
    observedIDs = ids
    appearanceTask?.cancel()
    if ids.isEmpty {
      if listVisible {
        itemAppearances = []
        publishAppearances()
      }
      return
    }
    appearanceTask = Task { [weak self, storage = band.storage] in
      await RecordObservationRetry.run { [weak self] in
        for try await value in try await storage.observeDayItemAppearances(itemIDs: Array(ids)) {
          guard let self, !Task.isCancelled else { return }
          itemAppearances = value
          publishAppearances()
          checkInitialPhotos()
        }
      }
    }
  }

  private func observeNames() {
    guard active else { return }
    let ids =
      listVisible
      ? Set(
        viewport.visible.compactMap { dish in
          dish.photo.state == .none ? UUID(uuidString: dish.id) : nil
        }) : []
    for id in nameTasks.keys where !ids.contains(id) {
      nameTasks.removeValue(forKey: id)?.cancel()
      names[id.uuidString] = nil
    }
    for id in ids where nameTasks[id] == nil {
      nameTasks[id] = Task { [weak self, storage = band.storage] in
        await RecordObservationRetry.run { [weak self] in
          let values = try await storage.observeEditedItem(
            id, online: true, nowMs: { RecordClock.milliseconds() })
          for try await snapshot in values {
            guard let self, !Task.isCancelled else { return }
            let name = snapshot?.meal?.items.first { $0.id == id }?.name
            if names[id.uuidString] != name {
              names[id.uuidString] = name
              publishAppearances()
            }
          }
        }
      }
    }
  }

  private func publishAppearances() {
    var photos: [String: DaysPhoto] = Dictionary(
      uniqueKeysWithValues: itemAppearances.compactMap { appearance in
        guard let photo = appearance.photo else { return nil }
        return (
          appearance.itemID.uuidString,
          DaysRecordProjection.photo(
            id: photo.photoID, attributes: photo, version: band.previewVersions[photo.photoID],
            wait: band.photoWait(photo.photoID))
        )
      })
    // The first-upload observation can arrive before an appearance row is installed.
    for entry in viewport.visible + viewport.observed where photos[entry.id] == nil {
      if let photo = UUID(uuidString: entry.photo.id), let wait = band.photoWait(photo) {
        photos[entry.id] = DaysRecordProjection.photo(id: photo, wait: wait)
      }
    }
    for (id, name) in names {
      photos[id] = DaysPhoto(id: "", state: .none, aspectRatio: 1, caption: name)
    }
    if appearances != photos { appearances = photos }
  }

  private func checkInitialPhotos() {
    guard active, let ids = initialPhotos, !ids.isEmpty else { return }
    initialPhotoTask?.cancel()
    initialPhotoTask = Task { [weak self, storage = band.storage] in
      var ready: Set<UUID> = []
      for id in ids {
        guard !Task.isCancelled else { return }
        if (try? await storage.recordPreviewURL(photoID: id)) != nil { ready.insert(id) }
      }
      guard !Task.isCancelled, let self else { return }
      let pending = initialPhotos?.subtracting(ready) ?? []
      initialPhotos = pending
      let missing = !pending.isEmpty
      if content.photoLoading != missing { content.photoLoading = missing }
    }
  }

  func setReview(_ id: UUID?, explicit: Bool) {
    if id != reviewID {
      reviewTask?.cancel()
      reviewSyncTask?.cancel()
      reviewSource = nil
      reviewShopRegion = nil
      reviewUnsent = []
      review = nil
      reviewVisible = []
      updateVisiblePhotos()
      reviewID = id
      reviewLoading = id != nil
      explicitReview = explicit ? id : nil
      observeReview()
    } else if explicit, id != nil, explicitReview == nil {
      explicitReview = id
      recordReviewWhenReady()
    }
    schedulePriority()
  }

  private func observeReview() {
    guard active, let id = reviewID else { return }
    reviewTask?.cancel()
    observeReviewReceipts()
    reviewTask = Task { [weak self, storage = band.storage] in
      await RecordObservationRetry.run { [weak self] in
        for try await value in try await storage.observeMeal(id: id) {
          guard !Task.isCancelled else { return }
          let region = await DaysRecordProjection.shopRegion(value?.place)
          guard let self, reviewID == id, !Task.isCancelled else { return }
          reviewShopRegion = region
          reviewSource = value
          reviewLoading = false
          if let value { publish(value) } else { review = nil }
          recordReviewWhenReady()
          schedulePriority()
        }
      }
    }
  }

  private func observeReviewReceipts() {
    reviewSyncTask?.cancel()
    guard active, let id = reviewID else { return }
    reviewSyncTask = Task { [weak self, storage = band.storage, online] in
      await RecordSnapshotObservation.read(storage: storage, online: online, mealID: id) {
        [weak self] projection in
        guard let self, reviewID == id, !Task.isCancelled else { return false }
        let ids = projection.sheet?.visibleUnsentItemIDs ?? []
        if reviewUnsent != ids {
          reviewUnsent = ids
          if let source = reviewSource { publish(source) }
        }
        return true
      }
    }
  }

  private func publish(_ source: RecordMealReview) {
    let versions = band.previewVersions
    let current = content.currentMeal?.id == source.id.uuidString
    review = DaysRecordProjection.review(
      source, current: current, versions: versions, unsent: reviewUnsent,
      shopRegion: reviewShopRegion, wait: band.photoWait)
  }

  private func recordReviewWhenReady() {
    guard let id = explicitReview, review?.id == id.uuidString else { return }
    explicitReview = nil
    Task { await band.usage?.mealReview() }
  }

  func setReviewVisible(_ photos: [UUID]) {
    guard reviewVisible != photos else { return }
    reviewVisible = photos
    updateVisiblePhotos()
    schedulePriority()
  }

  func setSheetPriority(_ photos: Set<UUID>) {
    let next = photos.sorted { $0.uuidString < $1.uuidString }
    guard sheetPriority != next else { return }
    sheetPriority = next
    schedulePriority()
  }

  func setStripPriority(_ photos: Set<UUID>) {
    let next = photos.sorted { $0.uuidString < $1.uuidString }
    guard stripPriority != next else { return }
    stripPriority = next
    schedulePriority()
  }

  func setCardPreviewPriority(_ photos: [UUID]) {
    guard cardPreviewPriority != photos else { return }
    cardPreviewPriority = photos
    schedulePriority()
  }

  private func updateVisiblePhotos() {
    let next = Set(visibleListPhotos + reviewVisible)
    if next != visiblePhotos { visiblePhotos = next }
  }

  private var visibleListPhotos: [UUID] {
    listVisible ? viewport.visible.compactMap { UUID(uuidString: $0.photo.id) } : []
  }

  private var reviewGroupPreviews: [UUID] {
    var selected = Set(reviewVisible)
    if let expandedPhotoID { selected.insert(expandedPhotoID) }
    return reviewSource?.items.flatMap { item -> [UUID] in
      guard item.photos.count > 1, item.photos.contains(where: { selected.contains($0.photoID) })
      else { return [] }
      return item.photos.map(\.photoID).filter { !selected.contains($0) }
    } ?? []
  }

  private func schedulePriority(immediate: Bool = false) {
    priorityTask?.cancel()
    guard let worker, active else { return }
    let fast = listVisible && viewport.fast
    let expandedID = expandedPhotoID
    let excluded = unavailablePhotos
    func available(_ photos: [UUID]) -> [UUID] {
      photos.filter { !excluded.contains($0) }
    }
    let expanded = expandedID.map { [$0] } ?? []
    let openPreviews =
      expanded + cardPreviewPriority + reviewVisible + sheetPriority + reviewGroupPreviews
    let priority = RecordPhotoPriority(
      expandedOriginals: expanded,
      visiblePreviews: fast
        ? []
        : available(openPreviews + visibleListPhotos + stripPriority),
      openMealOriginals: available(sheetPriority + reviewVisible),
      nearbyPreviews: listVisible && !fast
        ? available(viewport.nearby.compactMap { UUID(uuidString: $0.photo.id) }) : [],
      allowsNetwork: !fast || expandedID != nil)
    priorityTask = Task {
      if !fast && !immediate {
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
      }
      guard !Task.isCancelled else { return }
      await worker.setPhotoPriority(priority, for: windowID)
    }
  }

  var loader: DaysPhotoLoader {
    let storage = band.storage
    let thumbnails = band.thumbnails
    return { photo, quality in
      guard let id = UUID(uuidString: photo.id), !Task.isCancelled,
        await photo.isStillInGroup(storage)
      else { return nil }
      let original: @Sendable () async throws -> URL? = {
        guard !photo.state.unavailable else { return nil }
        return try await storage.syncOriginalURL(photoID: id)
      }
      let preview: @Sendable () async throws -> URL? = {
        try await storage.recordPreviewURL(photoID: id, visible: true)
      }
      let size: RecordThumbnailCache.Size =
        quality == .tray ? .days : (quality == .focused ? .detailOriginal : .sheet)
      guard
        let image = await thumbnails.image(
          photoID: id, size: size, preview: preview,
          repairPreview: { try await storage.repairRecordPreview(photoID: id, failedURL: $0) },
          original: original), !Task.isCancelled
      else { return nil }
      let light =
        quality != .tray ? await Task.detached { DaysLoadedPhoto.light(of: image) }.value : nil
      guard !Task.isCancelled, await photo.isStillInGroup(storage) else { return nil }
      return DaysLoadedPhoto(image: image, light: light)
    }
  }

  func openPhoto(
    _ dish: DaysDish, frame: CGRect, returnFrame: @escaping () -> CGRect?,
    selected: @escaping (String) -> Void
  ) {
    guard let item = reviewSource?.items.first(where: { $0.id.uuidString == dish.id }),
      let photo = item.photos.first(where: { $0.photoID.uuidString == dish.selectedPhoto.id })
    else { return }
    var print = RecordMealPrint.photoPrint(for: photo, in: item, band: band)
    print.gallery = RecordMealPrint.gallery(for: item, band: band)
    print.gallerySelected = { [weak self] id in
      selected(id.uuidString)
      self?.expandedPhotoID = id
      self?.schedulePriority(immediate: true)
    }
    expandedPhotoID = photo.photoID
    expanded = .init(item: item.id, print: print, frame: frame, returnFrame: returnFrame)
    schedulePriority(immediate: true)
  }

  func closePhoto() {
    expanded = nil
    expandedPhotoID = nil
    schedulePriority()
  }

  func setFeelingAnchor(_ frame: CGRect?, on surface: DishFeelingSurface) {
    if feelingOwner != surface { feelingOwner = surface }
    if feelingAnchor != frame { feelingAnchor = frame }
  }

  func feelingFrame(on surface: DishFeelingSurface) -> CGRect? {
    feelingOwner == surface ? feelingAnchor : nil
  }

  func arrangementNeighbors(of id: UUID, complete: Bool) -> (
    previous: UUID?, next: UUID?
  ) {
    guard complete, let day = snapshot?.days.first(where: { $0.meals.contains { $0.id == id } })
    else { return (nil, nil) }
    let starts = day.meals.map {
      RecordMealStart(
        mealId: $0.id.uuidString, atMs: $0.items.first?.atMs,
        offsetMinutes: $0.items.first?.offsetMinutes)
    }
    let neighbors = adjacentRecordMeals(mealId: id.uuidString, complete: complete, meals: starts)
    return (
      neighbors.previous.flatMap(UUID.init(uuidString:)),
      neighbors.next.flatMap(UUID.init(uuidString:))
    )
  }

  private func request(mealID: UUID? = nil) -> RecordReadRequest {
    let now = Date.now
    return .init(
      nowMs: Int64(now.timeIntervalSince1970 * 1000),
      offsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60,
      online: online, mealID: mealID)
  }
}

nonisolated enum DaysRecordProjection {
  static func content(_ snapshot: RecordDaysSnapshot) -> DaysContent {
    .init(
      state: .records,
      days: snapshot.days.map {
        .init(
          id: key($0.day), title: title($0.day, today: snapshot.today), meals: $0.meals.map(meal))
      }, undated: snapshot.undatedMeals.map(meal),
      mealTargets: navigationIDs(snapshot.mealTargets), dishLeads: navigationIDs(snapshot.dishLeads)
    )
  }

  private static func navigationIDs(_ ids: [String: String]) -> [String: String] {
    Dictionary(uniqueKeysWithValues: ids.map { ($0.key.uppercased(), $0.value.uppercased()) })
  }

  private static func meal(_ source: RecordDayMeal) -> DaysMeal {
    let place = place(source.place)
    return .init(
      id: source.id.uuidString, place: place.0, placeKind: place.1,
      current: source.isCurrent, time: clock(source.clock),
      dishes: source.items.map {
        .init(id: $0.id.uuidString, time: "", photo: photo(id: $0.photoID))
      }, memoExcerpt: source.memoExcerpt, memoPending: true)
  }

  static func review(
    _ source: RecordMealReview, current: Bool, versions: [UUID: Int], unsent: Set<UUID>,
    shopRegion: String? = nil, wait: (UUID?) -> DaysPhoto.State? = { _ in nil }
  ) -> DaysMeal {
    let appearances = Dictionary(uniqueKeysWithValues: source.appearances.map { ($0.itemID, $0) })
    let place = place(reviewPlace(source.place))
    let area = shopRegion ?? source.shopCaptureRegion
    return .init(
      id: source.id.uuidString, place: place.0, placeKind: place.1, current: current,
      time: clock(source.clock),
      dishes: source.items.map {
        .init(
          id: $0.id.uuidString,
          time: clock(recordDayClock(atMs: $0.atMs, offsetMinutes: $0.offsetMinutes)),
          name: $0.name, memo: $0.memo,
          feeling: $0.feelingAnswer,
          photo: leadPhoto(
            $0, attributes: appearances[$0.id]?.photo, versions: versions, wait: wait),
          unsent: unsent.contains($0.id), photoCount: $0.photos.count,
          additionalPhotos: groupPhotos($0, versions: versions, wait: wait))
      }, memo: source.memo, area: area)
  }

  static func shopRegion(_ place: RecordMealPlace?) async -> String? {
    guard case .decided(_, let shop?) = place, let point = shop.position,
      let accuracy = point.accuracyM,
      let location = CaptureLocation(
        latitude: point.lat, longitude: point.lon, accuracy: accuracy,
        measuredAt: point.measuredAt ?? shop.createdAt, reduced: point.reduced)
    else { return nil }
    return await BundledRecordRegions.shared.region(location)?.label
  }

  static func place(_ value: RecordMealPlace) -> (String, DaysMeal.PlaceKind) {
    place(reviewPlace(value))
  }

  private static func reviewPlace(_ value: RecordMealPlace) -> RecordDaysPlace {
    switch value {
    case .locating, .unknown: return .unknown
    case .decided(let decision, let shop):
      switch decision.kind {
      case .home: return .home
      case .none: return .noPlace
      case .region: return decision.region.map { .region($0.label) } ?? .noPlace
      case .shop: return shop.map { .shop($0.name) } ?? .noPlace
      }
    }
  }

  private static func place(_ value: RecordDaysPlace) -> (String, DaysMeal.PlaceKind) {
    switch value {
    case .unknown, .noPlace: (String(localized: .placeNone), .none)
    case .home: (String(localized: .placeHome), .home)
    case .region(let title): (title, .area)
    case .shop(let title): (title, .shop)
    }
  }

  static func photo(
    id: UUID?, attributes: RecordPhotoAttributes? = nil, version: Int? = nil,
    wait: DaysPhoto.State? = nil
  ) -> DaysPhoto {
    guard let id else { return .init(id: "", state: .none, aspectRatio: 1) }
    let ratio = RecordPhotoAttributes.displayAspectRatio(
      pixelWidth: attributes?.pixelWidth, pixelHeight: attributes?.pixelHeight,
      orientation: attributes?.orientation)
    return .init(
      id: id.uuidString,
      state: attributes?.originalAvailable == true
        ? .ready : (wait ?? (version == nil ? .waiting : .ready)),
      aspectRatio: ratio, originalRevision: attributes?.publicationVersion,
      originalAvailable: attributes?.originalAvailable, previewVersion: version)
  }

  private static func clock(_ value: RecordDayClock?) -> String {
    guard let value else { return "" }
    return "\(value.hour):" + String(format: "%02d", value.minute)
  }

  private static func key(_ value: DayKey) -> String {
    String(format: "%04d-%02d-%02d", value.y, value.m, value.d)
  }

  private static func title(_ value: DayKey, today: DayKey?) -> String {
    if value == today { return String(localized: .mealToday) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    func date(_ key: DayKey) -> Date? {
      calendar.date(from: DateComponents(year: key.y, month: key.m, day: key.d))
    }
    guard let dateValue = date(value) else { return "" }
    if let today, let current = date(today),
      calendar.date(byAdding: .day, value: -1, to: current) == dateValue
    {
      return String(localized: .mealYesterday)
    }
    let format = DateFormatter()
    format.calendar = calendar
    format.timeZone = .gmt
    format.locale = Locale(identifier: "ja_JP")
    format.setLocalizedDateFormatFromTemplate(value.y == today?.y ? "MdEEEE" : "yMdEEEE")
    return format.string(from: dateValue)
  }
}

extension RecordBandModel {
  func photoWait(_ photo: UUID?) -> DaysPhoto.State? {
    guard let photo else { return nil }
    if firstUploadPhotos?.waitingElsewhere.contains(photo) == true { return .elsewhere }
    if firstUploadPhotos?.lostHere.contains(photo) == true { return .lost }
    switch photoDelay {
    case .offline: return .offline
    case .down: return .down
    case nil: return nil
    }
  }

}
