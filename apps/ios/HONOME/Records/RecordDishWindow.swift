import Foundation
import HONOMEAccount
import HONOMEDomain
import HONOMEStore
import SwiftUI

/// Connects a window's live card and under-photo panel to the authenticated record session.
@MainActor @Observable
final class RecordDishWindow {
  let band: RecordBandModel
  var worker: RecordSync? { didSet { mealMemo.worker = worker } }
  let mealMemo: RecordMealMemoWindow
  let windows: RecordWindowFlows
  weak var owner: RecordFlow?
  let feelings = DishFeelingPanelModel()
  private(set) var card: DishCardRequest?
  private(set) var visiblePhoto: UUID?
  var previewPriority: [UUID] {
    guard let visiblePhoto else { return [] }
    let gallery = card?.photo?.gallery.compactMap(\.photoID) ?? []
    return [visiblePhoto] + gallery.filter { $0 != visiblePhoto }
  }
  private var session: RecordDishSession?
  private var retained: RecordDishSession?
  private var observation: Task<Void, Never>?
  private var opening = false
  @ObservationIgnored private var scanningDrafts = false
  @ObservationIgnored private var scanRequested = false
  private var restoringLease = false
  var problem: DishFeelingFailure?
  private let failSave: Bool

  /// Connects the item and meal memo editors to the same record window.
  init(
    band: RecordBandModel, worker: RecordSync?,
    windows: RecordWindowFlows, owner: RecordFlow, failSave: Bool = false
  ) {
    self.band = band
    self.worker = worker
    mealMemo = .init(band: band, windows: windows, owner: owner)
    mealMemo.worker = worker
    self.windows = windows
    self.owner = owner
    self.failSave = failSave
    feelings.activityChanged = { [weak windows] in windows?.didChange?() }
  }

  var storage: RecordStorage { band.storage }
  var isBusy: Bool { presentingEdit || retained != nil || mealMemo.isBusy }
  var presentingEdit: Bool { card != nil || feelings.hasWork || opening }
  private var online: Bool { owner?.online ?? true }
  var admitsEditing: Bool {
    guard let owner else { return false }
    return windows.admitsEditing(in: owner)
  }

  /// Builds the edit and feeling actions for the presenting surface.
  func actions(
    surface: RecordFeelingSurface, question: RecordFeelingQuestionOpening? = nil
  ) -> DishSheetActions {
    DishSheetActions(
      edit: { [weak self] item in Task { await self?.open(item, question: question) } },
      beginFeeling: { [weak self] item in
        guard let self else { return .failure(.inactive) }
        return await beginFeeling(item, surface: surface, question: question)
      },
      writeFeeling: { [weak self] round, value, at in
        guard let self, case .record(let handle) = round else { return .failed }
        do {
          if let worker {
            try await worker.saveUnderPhotoFeelingAnswer(
              value, in: handle, atMs: at, offsetMinutes: Self.offset(at: at))
          } else {
            try await storage.saveUnderPhotoFeelingAnswer(
              value, in: handle, atMs: at, offsetMinutes: Self.offset(at: at),
              usage: await band.usage?.editUsageConsent())
          }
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
      },
      editName: { [weak self] item in
        Task { await self?.open(item, focus: .name, question: question) }
      })
  }

  /// Claims a feeling round while this window can edit the item.
  private func beginFeeling(
    _ item: UUID, surface: RecordFeelingSurface, question: RecordFeelingQuestionOpening?
  ) async -> Result<
    DishSheetFeelingRound, DishFeelingFailure
  > {
    do {
      return .success(
        .record(
          try await waitForFeeling {
            guard self.admitsEditing else { throw CancellationError() }
            guard !self.windows.cardOwns(item) else {
              throw RecordEditError.feelingInProgress
            }
            if let worker = self.worker {
              return try await worker.beginUnderPhotoFeeling(
                itemID: item, surface: surface, question: question)
            }
            return try await self.storage.beginUnderPhotoFeeling(
              itemID: item, surface: surface, question: question)
          }))
    } catch is CancellationError {
      return .failure(.inactive)
    } catch RecordEditError.itemGone {
      return .failure(.gone)
    } catch RecordEditError.feelingInProgress {
      return .failure(.busy)
    } catch {
      return .failure(.failed)
    }
  }

  var canRestore: Bool {
    guard let owner, card == nil, !mealMemo.presenting, !feelings.hasWork,
      windows.canRestoreEditing(in: owner),
      windows.cameraPresenter(for: owner)?.showingCamera != true
    else { return false }
    return admitsEditing || retained != nil
  }

  /// Coalesces overlapping recovery scans for this window.
  func restore(
    load: DaysPhotoLoader?, writer: RecordWriteFlow?, canPresent: @escaping () -> Bool
  ) async {
    guard canRestore, canPresent() else { return }
    if scanningDrafts {
      scanRequested = true
      return
    }
    scanningDrafts = true
    defer { scanningDrafts = false }
    repeat {
      scanRequested = false
      await restoreNextDraft(load: load, writer: writer, canPresent: canPresent)
    } while scanRequested && canRestore && canPresent() && !Task.isCancelled
  }

  /// Checks the live retained edit before moving through the stored recovery order.
  private func restoreNextDraft(
    load: DaysPhotoLoader?, writer: RecordWriteFlow?, canPresent: @escaping () -> Bool
  ) async {
    guard !presentingEdit else { return }
    if let retained {
      do {
        let snapshot = try await storage.editedItemSnapshot(
          retained.item, online: online, nowMs: RecordClock.milliseconds())
        let photo = await photo(of: retained.item, in: snapshot)
        guard canRestore, canPresent(), !presentingEdit, self.retained === retained else { return }
        self.retained = nil
        present(retained, snapshot: snapshot, photo: photo)
      } catch {
        // Keep the live copy until the window can read its authenticated store again.
      }
      return
    }
    let allowsMemo = { [weak self] in
      guard let self else { return false }
      return canPresent() && !presentingEdit && retained == nil
    }
    if let id = mealMemo.retainedMealID {
      await mealMemo.restore(load: load, only: id, canRestore: allowsMemo)
      if mealMemo.isBusy { return }
    }
    await windows.retryDetachedEdits()
    guard canRestore, canPresent(), let drafts = try? await storage.recordDraftRecoveryOrder()
    else { return }
    for draft in drafts {
      guard canRestore, canPresent(), !presentingEdit, !Task.isCancelled else { return }
      switch draft {
      case .card(let card):
        switch card.target {
        case .item(let item):
          await restoreItem(only: item, revision: card.revision, canPresent: canPresent)
        case .mealMemo(let meal):
          await mealMemo.restore(load: load, only: meal, canRestore: allowsMemo)
        }
      case .write(let revision):
        await writer?.restore(revision: revision) {
          canPresent() && !presentingEdit && !mealMemo.isBusy
        }
      case .pick:
        continue
      }
    }
  }

  /// Claims automatic recovery for the requested draft revision.
  private func restoreItem(only item: UUID, revision: Int64, canPresent: () -> Bool) async {
    guard let owner, !mealMemo.isBusy, !windows.cardOwns(item),
      !windows.defersDraft(item, revision: revision), windows.claimDraftRecovery(in: owner)
    else { return }
    restoringLease = true
    if await open(item, restoring: true, canPresent: canPresent) != .opened {
      restoringLease = false
      windows.releaseDraftRecovery(in: owner)
    }
  }

  enum OpenResult { case opened, missing, retry }

  /// Claims the item, loads its draft and photo, and opens the editor when the window is ready.
  @discardableResult
  func open(
    _ item: UUID, restoring: Bool = false, focus: RecordEditDraftPayload.Focus? = nil,
    question: RecordFeelingQuestionOpening? = nil, canPresent: () -> Bool = { true }
  ) async
    -> OpenResult
  {
    guard admitsEditing, card == nil, !mealMemo.isBusy, !opening, let owner else { return .retry }
    opening = true
    defer {
      opening = false
      windows.didChange?()
    }
    guard await windows.claimCard(item, for: owner, handOff: !restoring) else {
      if !restoring, admitsEditing { problem = .busy }
      return .retry
    }
    var opened = false
    defer {
      if !opened { windows.releaseCard(item, from: owner) }
    }
    do {
      var gone = false
      let live: RecordItemEditContext?
      do {
        if restoring {
          live = try await storage.itemEditContext(item)
        } else {
          live = try await waitForFeeling { try await self.storage.itemEditContext(item) }
        }
      } catch RecordEditError.itemGone {
        live = nil
        gone = true
      }
      let readRevision = try await storage.itemEditDraftRevision(item)
      let saved: RecordItemEditDraft?
      var unreadable = false
      do {
        saved = try await storage.itemEditDraft(item)
      } catch RecordEditError.unreadableDraft {
        if restoring { return .missing }
        try await storage.discardItemEditDraft(
          itemKey: item.uuidString.lowercased(), expectedRevision: readRevision)
        saved = nil
        unreadable = true
      }
      if restoring, saved == nil { return .missing }
      if saved == nil, let live, live.itemID != item { return .retry }
      guard var payload = saved?.payload ?? live.map(RecordEditDraftPayload.init(start:)) else {
        if !restoring { problem = .gone }
        return .missing
      }
      let snapshot = try await storage.editedItemSnapshot(
        item, online: online, nowMs: RecordClock.milliseconds())
      let revision: Int64
      if let saved {
        revision = saved.revision
      } else {
        revision = try await storage.itemEditDraftRevision(item)
      }
      guard admitsEditing, !Task.isCancelled else { return .retry }
      let photo = gone ? nil : await photo(of: item, in: snapshot)
      guard admitsEditing, !Task.isCancelled else { return .retry }
      if restoring, !canRestore || !canPresent() { return .retry }
      if let focus { payload.focus = focus }
      let current = RecordDishSession(
        storage: storage, payload: payload, revision: revision, question: question)
      windows.deferDraft(item, revision: nil)
      present(
        current, snapshot: gone ? nil : snapshot, photo: photo, unreadable: unreadable)
      opened = true
      return .opened
    } catch RecordEditError.feelingInProgress {
      if !restoring { problem = .busy }
      return .retry
    } catch {
      if !restoring { problem = .failed }
      return .retry
    }
  }

  /// Reads the bitmap the sheet has cached, so the card can rise with its photo in place.
  private func photo(of item: UUID, in snapshot: RecordSnapshot?) async -> RecordMealPrint? {
    guard var print = cardPrint(of: item, in: snapshot) else { return nil }
    print.image = await print.thumbnail?()
    if !print.gallery.isEmpty { print.gallery[0].image = print.image }
    return print
  }

  /// Builds the cover and gallery even when the originally opened item has changed groups.
  private func cardPrint(of item: UUID, in snapshot: RecordSnapshot?) -> RecordMealPrint? {
    guard let items = snapshot?.sheet?.items else { return nil }
    if let liveItem = items.first(where: { $0.id == item }) {
      let gallery = RecordMealPrint.gallery(for: liveItem, band: band)
      var print =
        liveItem.photos.first.map { RecordMealPrint.photoPrint(for: $0, in: liveItem, band: band) }
        ?? RecordMealPrint(item: liveItem, band: band)
      print.gallery = gallery
      return print
    }
    // The opened lead can become a member of another group. The draft still belongs to it.
    guard let group = items.first(where: { $0.members.contains { $0.id == item } }) else {
      return nil
    }
    if let source = group.photos.first(where: { $0.itemID == item }) {
      return RecordMealPrint.photoPrint(for: source, in: group, band: band)
    }
    return RecordMealPrint(item: group, band: band)
  }

  /// Creates the card request and binds its persistence and photo callbacks to the session.
  private func present(
    _ current: RecordDishSession, snapshot: RecordSnapshot?, photo: RecordMealPrint?,
    unreadable: Bool = false
  ) {
    session = current
    visiblePhoto = photo?.photoID
    let request = DishCardRequest(
      photo: photo ?? RecordMealPrint(id: current.item),
      initial: current.latest,
      original: current.original,
      problem: snapshot == nil ? .gone : unreadable ? .draftUnreadable : nil,
      itemGone: snapshot == nil, handle: DishCardHandle(),
      photoChosen: { [weak self] id in self?.visiblePhoto = id },
      draftChanged: { draft in _ = await current.persist(draft) },
      park: { draft in await current.persist(draft) },
      save: { [weak self] draft, pressedAt in
        guard let self else { return .failed }
        return await save(current, draft, at: pressedAt)
      },
      discard: { try await current.discard() },
      closed: { [weak self] id, keepsDraft in self?.closed(id, keepsDraft: keepsDraft) })
    card = request
    observe(current, requestID: request.id)
  }

  /// Keeps the card in this window while making accepted input durable.
  func checkpoint() async {
    await mealMemo.checkpoint()
    await card?.handle?.controller?.checkpointDraft()
    await feelings.finishAll()
  }

  /// Finishes the panel's accepted presses before retiring the window's card.
  func prepare(forRescue: Bool = false) async -> Bool {
    guard await mealMemo.park(forRescue: forRescue) else { return false }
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

  /// Releases the matching card's ownership and stops its observation.
  private func closed(_ id: UUID, keepsDraft: Bool = false) {
    guard card?.id == id else { return }
    if let owner, let session {
      if restoringLease {
        restoringLease = false
        windows.releaseDraftRecovery(in: owner)
      }
      if keepsDraft { windows.deferDraft(session.item, revision: session.revision) }
      if retained !== session { windows.releaseCard(session.item, from: owner) }
    }
    stopObservation()
    card = nil
    visiblePhoto = nil
    session = nil
    windows.didChange?()
  }

  /// Cancels the current item's live update stream.
  func stopObservation() {
    observation?.cancel()
    observation = nil
  }

  /// Reconnects observation to the item that still owns the card.
  func resumeObservation() {
    guard let session, let requestID = card?.id else { return }
    stopObservation()
    observe(session, requestID: requestID)
  }

  /// Applies live updates only while the same presentation is active.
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

  /// Updates the card's photo versions while keeping its existing edit request.
  private func apply(_ snapshot: RecordSnapshot?, to requestID: UUID) {
    guard var request = card, request.id == requestID else { return }
    request.itemGone = snapshot == nil
    if let session, var photo = cardPrint(of: session.item, in: snapshot) {
      if request.photo?.photoID == photo.photoID {
        photo.image = request.photo?.image
        if !photo.gallery.isEmpty { photo.gallery[0].image = photo.image }
      }
      if !photo.gallery.contains(where: { $0.photoID == visiblePhoto }) {
        visiblePhoto = photo.photoID
      }
      request.photo = photo
    } else {
      visiblePhoto = nil
    }
    card = request
    if let controller = request.handle?.controller, !controller.isClosing {
      controller.update(request, environment: controller.appearance)
    }
  }

  /// Completes the edit against the session's draft and maps storage errors to card outcomes.
  private func save(_ session: RecordDishSession, _ draft: DishCardDraft, at pressedAt: Int64) async
    -> DishCardSave
  {
    do {
      if failSave { throw RecordStoreError.insufficientSpace }
      let usage = worker == nil ? await band.usage?.editUsageConsent() : nil
      let result = try await waitForFeeling {
        try await session.complete(
          draft, at: pressedAt, offset: Self.offset(at: pressedAt), usage: usage, worker: worker)
      }
      switch result {
      case .saved: return .saved
      case .unchanged: return .saved
      case .itemGone: return .gone
      }
    } catch RecordEditError.operationTooLarge {
      return .tooLong
    } catch RecordEditError.itemGone {
      return .gone
    } catch RecordEditError.feelingInProgress {
      return .busy
    } catch {
      return .failed
    }
  }

  /// Retries briefly while an earlier feeling round still owns the item.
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

  /// Captures the local offset at the time of the accepted edit.
  private static func offset(at ms: Int64) -> Int {
    TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ms) / 1000)) / 60
  }
}
