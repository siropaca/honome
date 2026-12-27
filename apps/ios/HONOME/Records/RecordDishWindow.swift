import Foundation
import HONOMEAccount
import HONOMEDomain
import HONOMELocation
import HONOMEStore
import SwiftUI

/// Connects a window's live card and under-photo panel to the authenticated record session.
@MainActor @Observable
final class RecordDishWindow {
  let band: RecordBandModel
  let resolver: any RegionResolving
  var worker: RecordSync?
  let windows: RecordWindowFlows
  weak var owner: RecordFlow?
  let feelings = DishFeelingPanelModel()
  private(set) var card: DishCardRequest?
  private(set) var visiblePhoto: UUID?
  private var session: RecordDishSession?
  private var retained: RecordDishSession?
  private var observation: Task<Void, Never>?
  private var placeDeadline: Task<Void, Never>?
  private var opening = false
  private var parking = false
  private var restoringLease = false
  private var deferredItems: Set<UUID> = []
  var problem: DishFeelingFailure?
  private let failSave: Bool

  init(
    band: RecordBandModel, resolver: any RegionResolving, worker: RecordSync?,
    windows: RecordWindowFlows, owner: RecordFlow, failSave: Bool = false
  ) {
    self.band = band
    self.resolver = resolver
    self.worker = worker
    self.windows = windows
    self.owner = owner
    self.failSave = failSave
    feelings.activityChanged = { [weak windows] in windows?.didChange?() }
  }

  var storage: RecordStorage { band.storage }
  var isBusy: Bool { presentingEdit || retained != nil }
  var presentingEdit: Bool { card != nil || feelings.hasWork || opening }
  private var online: Bool { owner?.online ?? true }
  var admitsEditing: Bool {
    guard let owner else { return false }
    return windows.admitsEditing(in: owner)
  }

  var sheetActions: DishSheetActions {
    DishSheetActions(
      edit: { [weak self] item in Task { await self?.open(item) } },
      beginFeeling: { [weak self] item in
        guard let self else { return .failure(.busy) }
        return await beginFeeling(item)
      },
      writeFeeling: { [weak self] round, value, at in
        guard let self, case .record(let handle) = round else { return .failed }
        do {
          try await storage.saveUnderPhotoFeeling(
            value.flatMap { Feeling(rawValue: $0.rawValue) }, in: handle, atMs: at,
            offsetMinutes: Self.offset(at: at))
          return .saved
        } catch RecordEditError.itemGone {
          return .gone
        } catch {
          return .failed
        }
      },
      endFeeling: { [weak self] round in
        guard let self, case .record(let handle) = round else { return }
        let usage = await band.usage?.editUsageConsent()
        if let worker {
          await worker.finishUnderPhotoFeeling(handle, usage: usage)
        } else {
          await storage.finishUnderPhotoFeeling(handle, usage: usage)
        }
      })
  }

  private func beginFeeling(_ item: UUID) async -> Result<DishSheetFeelingRound, DishFeelingFailure>
  {
    do {
      return .success(
        .record(
          try await waitForFeeling {
            guard self.admitsEditing, !self.windows.cardOwns(item) else {
              throw RecordEditError.feelingInProgress
            }
            return try await self.storage.beginUnderPhotoFeeling(itemID: item)
          }))
    } catch RecordEditError.itemGone {
      return .failure(.gone)
    } catch RecordEditError.feelingInProgress {
      return .failure(.busy)
    } catch {
      return .failure(.failed)
    }
  }

  var canRestore: Bool {
    guard let owner, !presentingEdit, windows.canRestoreEditing(in: owner),
      windows.cameraPresenter(for: owner)?.showingCamera != true
    else { return false }
    return admitsEditing || retained != nil
  }

  func restore() async {
    guard canRestore else { return }
    if let retained {
      do {
        let snapshot = try await storage.editedItemSnapshot(
          retained.item, online: online, nowMs: RecordClock.milliseconds())
        guard canRestore, self.retained === retained else { return }
        self.retained = nil
        present(retained, snapshot: snapshot)
      } catch {
        // Keep the live copy until the window can read its authenticated store again.
      }
      return
    }
    await windows.retryDetachedEdits()
    guard canRestore, let owner, let drafts = try? await storage.itemEditDrafts() else { return }
    for row in drafts {
      guard case .read(let draft) = row else { continue }
      let item = draft.payload.start.itemID
      guard !windows.cardOwns(item), !deferredItems.contains(item) else { continue }
      guard windows.claimDraftRecovery(in: owner) else { return }
      restoringLease = true
      await open(item, restoring: true)
      if card != nil { return }
      deferredItems.insert(item)
      restoringLease = false
      windows.releaseDraftRecovery(in: owner)
      if isBusy || Task.isCancelled { return }
    }
  }

  func open(_ item: UUID, restoring: Bool = false) async {
    guard admitsEditing, card == nil, !opening, let owner else { return }
    opening = true
    defer {
      opening = false
      windows.didChange?()
    }
    guard await windows.claimCard(item, for: owner, handOff: !restoring) else {
      if !restoring { problem = .busy }
      return
    }
    var opened = false
    defer {
      if !opened { windows.releaseCard(item, from: owner) }
    }
    do {
      var gone = false
      let live: RecordItemEditContext?
      do {
        live = try await waitForFeeling { try await self.storage.itemEditContext(item) }
      } catch RecordEditError.itemGone {
        live = nil
        gone = true
      }
      let saved = try await storage.itemEditDraft(item)
      if restoring, saved == nil { return }
      guard let payload = saved?.payload ?? live.map(RecordEditDraftPayload.init(start:)) else {
        if !restoring { problem = .gone }
        return
      }
      let snapshot = try await storage.editedItemSnapshot(
        item, online: online, nowMs: RecordClock.milliseconds())
      let revision: Int64
      if let saved {
        revision = saved.revision
      } else {
        revision = try await storage.itemEditDraftRevision(item)
      }
      guard admitsEditing, !Task.isCancelled else { return }
      let shop: String?
      if case .shop(let id) = payload.placeSelection?.place {
        shop = try await storage.editedShopName(id)
      } else {
        shop = nil
      }
      guard admitsEditing, !Task.isCancelled else { return }
      if restoring, windows.cameraPresenter(for: owner)?.showingCamera == true { return }
      let current = RecordDishSession(
        storage: storage, payload: payload, revision: revision, shop: shop)
      present(current, snapshot: gone ? nil : snapshot)
      opened = true
    } catch RecordEditError.feelingInProgress {
      if !restoring { problem = .busy }
    } catch {
      if !restoring { problem = .failed }
    }
  }

  private func present(_ current: RecordDishSession, snapshot: RecordSnapshot?) {
    session = current
    let item = current.item
    let liveItem = snapshot?.sheet?.items.first { $0.id == item }
    visiblePhoto = liveItem?.photoID
    let print =
      liveItem.map { RecordMealPrint(item: $0, band: band) }
      ?? RecordMealPrint(id: item, time: "")
    let place = snapshot?.sheet?.place ?? .unknown
    var request = DishCardRequest(
      photo: print, when: liveItem.map(RecordWords.dishTakenAt) ?? "",
      initial: current.latest,
      observedPlace: DishCardPlace(label: RecordWords.place(place), muted: place == .unknown),
      original: current.original, problem: snapshot == nil ? .gone : nil,
      itemGone: snapshot == nil, handle: DishCardHandle(),
      draftChanged: { draft in _ = await current.persist(draft) },
      park: { draft in await current.persist(draft) },
      save: { [weak self] draft, pressedAt in
        guard let self else { return .failed }
        return await save(current, draft, at: pressedAt)
      },
      discard: { try await current.discard() },
      closed: { [weak self] id in self?.closed(id) })
    request.placePicker = picker(for: snapshot)
    card = request
    watchPlaceBoundary(snapshot, item: item, requestID: request.id)
    observe(current, requestID: request.id)
  }

  /// Finishes the panel's accepted presses before retiring the window's card.
  func prepare(forRescue: Bool = false) async -> Bool {
    parking = true
    defer { parking = false }
    await feelings.finishAll()
    while opening && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)) }
    guard !Task.isCancelled else { return false }
    if let retained, !forRescue {
      guard await retained.persist(retained.latest) else { return false }
      if let owner { windows.releaseCard(retained.item, from: owner) }
      self.retained = nil
    }
    guard let card, let session else { return true }
    if forRescue { retained = session }
    if let controller = card.handle?.controller {
      let parked = await controller.parkAndClose(retainUnwritten: forRescue ? {} : nil)
      if !parked, forRescue { retained = nil }
      return parked
    }
    let ready = await session.persist(session.latest)
    guard ready || forRescue else { return false }
    closed(card.id)
    return true
  }

  private func closed(_ id: UUID) {
    guard card?.id == id else { return }
    if let owner, let session {
      if restoringLease {
        restoringLease = false
        windows.releaseDraftRecovery(in: owner)
      }
      if parking { deferredItems.remove(session.item) } else { deferredItems.insert(session.item) }
      if retained !== session { windows.releaseCard(session.item, from: owner) }
    }
    observation?.cancel()
    observation = nil
    placeDeadline?.cancel()
    placeDeadline = nil
    card = nil
    visiblePhoto = nil
    session = nil
    windows.didChange?()
  }

  private func observe(_ session: RecordDishSession, requestID: UUID) {
    observation = Task { [weak self] in
      guard let self else { return }
      do {
        for try await snapshot in try await storage.observeEditedItem(
          session.item, online: online, nowMs: { RecordClock.milliseconds() })
        {
          guard !Task.isCancelled, card?.id == requestID else { return }
          apply(snapshot, to: requestID)
          if snapshot == nil { return }
        }
      } catch {
        // A replaced account is handled by the window's authenticated close barrier.
      }
    }
  }

  private func apply(_ snapshot: RecordSnapshot?, to requestID: UUID) {
    guard var request = card, request.id == requestID else { return }
    let place = snapshot?.sheet?.place ?? .unknown
    request.observedPlace = .init(label: RecordWords.place(place), muted: place == .unknown)
    request.placePicker = picker(for: snapshot)
    request.itemGone = snapshot == nil
    let photo = snapshot?.sheet?.items.first { $0.id == request.photo.id }
    request.photo.originalRevision = photo?.originalRevision
    visiblePhoto = photo?.photoID
    card = request
    watchPlaceBoundary(snapshot, item: request.photo.id, requestID: requestID)
    if let controller = request.handle?.controller, !controller.isClosing {
      controller.update(request, environment: controller.appearance)
    }
  }

  private func watchPlaceBoundary(_ snapshot: RecordSnapshot?, item: UUID, requestID: UUID) {
    placeDeadline?.cancel()
    guard snapshot?.band == .current, let at = snapshot?.refreshAtMs else { return }
    placeDeadline = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(max(1, at - RecordClock.milliseconds())))
        guard let self, card?.id == requestID else { return }
        let fresh = try await storage.editedItemSnapshot(
          item, online: online, nowMs: RecordClock.milliseconds())
        if !Task.isCancelled { apply(fresh, to: requestID) }
      } catch {
        // A database change or the account close barrier will refresh the card.
      }
    }
  }

  private func picker(for snapshot: RecordSnapshot?) -> DishCardRequest.PlacePicker? {
    guard let snapshot, let meal = snapshot.sheet,
      snapshot.band == .current, snapshot.meal?.id == meal.id
    else { return nil }
    let pickerModel = RecordMealFlow(meal: meal, snapshot: snapshot, band: band, resolver: resolver)
    let parent: UUID?
    let confirmed: RecordPlace?
    if case .decided(let decision, _) = meal.place {
      parent = UUID(uuidString: decision.decisionId)
      confirmed = decision.origin == .user ? meal.place.joiningSelection : nil
    } else {
      parent = nil
      confirmed = nil
    }
    return { selection, select, close in
      AnyView(
        RecordMealPlacePage(
          model: pickerModel, travel: SheetTravel(), close: close,
          selection: selection.selection?.place,
          choose: { place, shop in
            if place == confirmed {
              select(nil)
              return
            }
            let label = shop ?? RecordDishSession.placeName(place)
            select(
              DishCardPlace(
                label: label, muted: place == .noPlace,
                selection: .init(mealID: meal.id, place: place, parentDecisionID: parent)))
          }))
    }
  }

  private func save(_ session: RecordDishSession, _ draft: DishCardDraft, at pressedAt: Int64) async
    -> DishCardSave
  {
    do {
      if failSave { throw RecordStoreError.insufficientSpace }
      let usage = await band.usage?.editUsageConsent()
      let result = try await waitForFeeling {
        try await session.complete(
          draft, at: pressedAt, offset: Self.offset(at: pressedAt), usage: usage)
      }
      switch result {
      case .saved:
        await worker?.wake(.committed)
        return .saved
      case .unchanged: return .saved
      case .itemGone: return .gone
      }
    } catch RecordEditError.operationTooLarge {
      return .tooLong
    } catch RecordEditError.itemGone {
      return .gone
    } catch RecordEditError.placeSelectionRequired {
      if let request = card {
        do {
          let fresh = try await storage.editedItemSnapshot(
            session.item, online: online, nowMs: RecordClock.milliseconds())
          apply(fresh, to: request.id)
          if fresh == nil { return .gone }
        } catch {
          return .failed
        }
      }
      return .placeSelectionRequired
    } catch RecordEditError.feelingInProgress {
      return .busy
    } catch {
      return .failed
    }
  }

  private func waitForFeeling<Value>(_ operation: () async throws -> Value) async throws -> Value {
    let clock = ContinuousClock()
    let until = clock.now.advanced(by: .seconds(3))
    while true {
      try Task.checkCancellation()
      do { return try await operation() } catch RecordEditError.feelingInProgress {
        guard clock.now < until else { throw RecordEditError.feelingInProgress }
        try await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  private static func offset(at ms: Int64) -> Int {
    TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ms) / 1000)) / 60
  }
}
