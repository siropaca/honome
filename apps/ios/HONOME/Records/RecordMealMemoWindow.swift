import Foundation
import HONOMEAccount
import HONOMEShell
import HONOMEStore
import Observation

@MainActor @Observable
final class RecordMealMemoWindow {
  private let band: RecordBandModel
  private let windows: RecordWindowFlows
  private weak var owner: RecordFlow?
  private(set) var card: DishCardRequest?
  private(set) var opening = false
  var worker: RecordSync?
  var problem: DishFeelingFailure?

  @ObservationIgnored private var session: Session?
  @ObservationIgnored private var retained: (Session, MealMemoCardContent)?
  @ObservationIgnored private var observation: Task<Void, Never>?
  @ObservationIgnored private var recovery = false
  @ObservationIgnored private var restoringLease = false
  @ObservationIgnored private var waitingToRestore: Task<Void, Never>?

  var presenting: Bool { card != nil || opening }
  var isBusy: Bool { presenting || retained != nil }

  init(band: RecordBandModel, windows: RecordWindowFlows, owner: RecordFlow) {
    self.band = band
    self.windows = windows
    self.owner = owner
  }

  deinit {
    observation?.cancel()
    waitingToRestore?.cancel()
  }

  func open(_ id: UUID, content: MealMemoCardContent) async {
    await open(id, content: content, canRestore: nil)
  }

  private func open(
    _ id: UUID, content: MealMemoCardContent, canRestore: (() -> Bool)?
  ) async {
    let restoring = canRestore != nil
    guard !isBusy, let owner, windows.admitsEditing(in: owner),
      canRestore.map({ allowsRecovery(owner, alongside: $0) }) != false
    else { return }
    opening = true
    defer {
      opening = false
      windows.didChange?()
    }
    guard await windows.claimCard(id, for: owner, handOff: !restoring) else {
      if !restoring, windows.admitsEditing(in: owner) { problem = .busy }
      return
    }
    defer { if card == nil { windows.releaseCard(id, from: owner) } }
    do {
      let storage = band.storage
      var read = try await storage.openMealMemo(id)
      var notice: DishCardProblem?
      if case .unreadable = read.draft {
        guard !restoring else { return }
        try await storage.discardMealMemoDraft(
          id, expectedRevision: read.revision, atMs: RecordClock.milliseconds())
        read = try await storage.openMealMemo(id)
        notice = .draftUnreadable
      }
      let saved: RecordMealMemoDraft?
      if case .read(let draft) = read.draft { saved = draft } else { saved = nil }
      if restoring, saved == nil { return }
      let presence = try await storage.mealMemoPresence(id)
      guard !Task.isCancelled, windows.admitsEditing(in: owner),
        canRestore.map({ allowsRecovery(owner, alongside: $0) }) != false
      else { return }
      if restoring, presence == .waitingForSync { return }
      guard
        let initial = saved?.payload ?? read.context.map(RecordMealMemoDraftPayload.init(start:))
      else {
        if !restoring { problem = presence == .waitingForSync ? .busy : .gone }
        return
      }
      let session = Session(
        storage: storage, payload: initial, revision: read.revision, persisted: saved?.payload)
      windows.deferDraft(id, revision: nil)
      present(
        session, content: content, presence: presence,
        reopen: saved != nil || !restoring, notice: notice)
    } catch {
      if !restoring { problem = .failed }
    }
  }

  private func allowsRecovery(_ owner: RecordFlow, alongside canRestore: () -> Bool) -> Bool {
    !Task.isCancelled && owner.active && windows.admitsEditing(in: owner)
      && windows.canRestoreEditing(in: owner)
      && windows.cameraPresenter(for: owner)?.showingCamera != true
      && canRestore()
  }

  /// The window's item editor supplies its overlay check and may request a particular ranked card.
  func restore(
    load: DaysPhotoLoader?, only mealID: UUID? = nil, canRestore: @escaping () -> Bool = { true }
  ) async {
    guard !recovery, card == nil, !opening, let owner, allowsRecovery(owner, alongside: canRestore)
    else { return }
    recovery = true
    defer { recovery = false }
    if let (session, content) = retained {
      let id = session.payload.start.mealID
      if session.finished {
        retained = nil
        windows.releaseCard(id, from: owner)
      } else {
        guard mealID == nil || mealID == id,
          let presence = try? await band.storage.mealMemoPresence(id),
          allowsRecovery(owner, alongside: canRestore)
        else { return }
        if presence == .waitingForSync {
          waitForRecovery(id, load: load, only: mealID, canRestore: canRestore)
          return
        }
        guard windows.claimDraftRecovery(in: owner) else { return }
        restoringLease = true
        retained = nil
        present(session, content: content, presence: presence, reopen: true)
        return
      }
    }
    guard let drafts = try? await band.storage.mealMemoDrafts() else { return }
    for entry in drafts {
      guard !isBusy, allowsRecovery(owner, alongside: canRestore) else { return }
      guard case .read(let draft) = entry.draft else { continue }
      let id = draft.payload.start.mealID
      guard mealID == nil || mealID == id, !windows.cardOwns(id),
        !windows.defersDraft(id, revision: draft.revision),
        let presence = try? await band.storage.mealMemoPresence(id)
      else { continue }
      if presence == .waitingForSync {
        waitForRecovery(id, load: load, only: mealID, canRestore: canRestore)
        continue
      }
      let content: MealMemoCardContent
      if presence == .available {
        guard let source = try? await band.storage.mealSnapshot(id: id) else { continue }
        content = Self.content(source, load: load)
      } else {
        content = .init(title: "", place: "", placeKind: .none, photos: [], load: load)
      }
      guard allowsRecovery(owner, alongside: canRestore), windows.claimDraftRecovery(in: owner)
      else { return }
      restoringLease = true
      await open(id, content: content, canRestore: canRestore)
      if card != nil { return }
      restoringLease = false
      windows.releaseDraftRecovery(in: owner)
      if let state = try? await band.storage.mealMemoPresence(id), state == .waitingForSync {
        waitForRecovery(id, load: load, only: mealID, canRestore: canRestore)
      }
    }
  }

  private func waitForRecovery(
    _ id: UUID, load: DaysPhotoLoader?, only: UUID?, canRestore: @escaping () -> Bool
  ) {
    guard waitingToRestore == nil else { return }
    let storage = band.storage
    waitingToRestore = Task { [weak self] in
      do {
        for try await state in try await storage.observeMealMemoPresence(id) {
          guard !Task.isCancelled else { break }
          if state != .waitingForSync {
            self?.waitingToRestore = nil
            await self?.restore(load: load, only: only, canRestore: canRestore)
            return
          }
        }
      } catch {}
      self?.waitingToRestore = nil
    }
  }

  private static func content(_ source: RecordMealReview, load: DaysPhotoLoader?)
    -> MealMemoCardContent
  {
    let meal = DaysRecordProjection.review(source, current: false, versions: [:], unsent: [])
    let date = source.items.first.map {
      Date(timeIntervalSince1970: Double($0.atMs) / 1000)
        .formatted(.dateTime.locale(Locale(identifier: "ja_JP")).month().day())
    }
    return .init(
      title: [date, meal.time].compactMap { $0 }.joined(separator: " · "),
      place: meal.place, placeKind: meal.placeKind, photos: meal.dishes, load: load)
  }

  private func present(
    _ session: Session, content: MealMemoCardContent, presence: RecordMealMemoPresence,
    reopen: Bool, notice: DishCardProblem? = nil
  ) {
    self.session = session
    let initial = session.payload
    let gone = presence == .gone
    let request = DishCardRequest(
      mealMemo: content, when: content.title,
      initial: .init(
        memo: initial.text, focus: reopen && !gone ? .memo : nil, selection: initial.selection),
      original: .init(memo: initial.start.value ?? ""), problem: gone ? .gone : notice,
      itemGone: gone, handle: .init(),
      draftChanged: { words in _ = await session.persist(words) },
      park: { words in await session.persist(words) },
      save: { [weak self] words, time in
        guard let self else { return .failed }
        let usage = await band.usage?.editUsageConsent()
        let result = await session.save(words, at: time, usage: usage) {
          await self.worker?.wake(.committed)
        }
        if case .gone = result, self.session === session, var current = card {
          current.itemGone = true
          updateCard(current)
        }
        return result
      },
      discard: { [weak self] in try await session.discard(onlyIfGone: self?.card?.itemGone == true)
      },
      closed: { [weak self] id, keepsDraft in self?.close(id, keepsDraft: keepsDraft) })
    card = request
    let meal = session.payload.start.mealID
    let requestID = request.id
    observation = Task { [weak self, storage = band.storage] in
      await RecordObservationRetry.run { [weak self] in
        var wasWaiting = presence == .waitingForSync
        for try await presence in try await storage.observeMealMemoPresence(meal) {
          guard let self, let request = card, request.id == requestID, !Task.isCancelled
          else { return }
          switch presence {
          case .waitingForSync:
            wasWaiting = true
          case .available:
            if request.itemGone || wasWaiting {
              let source = try await storage.mealSnapshot(id: meal)
              guard !Task.isCancelled, let source, var updated = card, updated.id == requestID
              else { continue }
              updated.mealMemo = Self.content(source, load: content.load)
              updated.itemGone = false
              updateCard(updated)
              wasWaiting = false
            }
          case .gone:
            if !request.itemGone {
              var updated = request
              updated.itemGone = true
              updateCard(updated)
            }
          }
        }
      }
    }
  }

  private func updateCard(_ request: DishCardRequest) {
    card = request
    if let controller = request.handle?.controller {
      controller.update(request, environment: controller.appearance)
    }
  }

  func checkpoint() async {
    guard let controller = card?.handle?.controller else { return }
    await controller.checkpointDraft()
  }

  func park(forRescue: Bool) async -> Bool {
    while opening && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)) }
    guard !Task.isCancelled else { return false }
    if let (session, _) = retained, !forRescue {
      guard
        await session.persist(
          .init(memo: session.payload.text, selection: session.payload.selection))
      else { return false }
      if let owner { windows.releaseCard(session.payload.start.mealID, from: owner) }
      retained = nil
    }
    guard let card, let session, let content = card.mealMemo else { return true }
    if forRescue { retained = (session, content) }
    let ready: Bool
    if let controller = card.handle?.controller {
      ready = await controller.parkAndClose(retainUnwritten: forRescue ? {} : nil)
    } else {
      let saved = await session.persist(
        .init(memo: session.payload.text, selection: session.payload.selection))
      ready = saved || forRescue
      if ready { close(card.id) }
    }
    if forRescue, retained?.0 === session, !ready || session.finished {
      retained = nil
      if card.id != self.card?.id, let owner {
        windows.releaseCard(session.payload.start.mealID, from: owner)
      }
    }
    return ready
  }

  private func close(_ id: UUID, keepsDraft: Bool = false) {
    guard card?.id == id else { return }
    if let owner, let session {
      if restoringLease {
        restoringLease = false
        windows.releaseDraftRecovery(in: owner)
      }
      let meal = session.payload.start.mealID
      if keepsDraft { windows.deferDraft(meal, revision: session.revision) }
      if retained == nil { windows.releaseCard(meal, from: owner) }
    }
    observation?.cancel()
    observation = nil
    card = nil
    session = nil
    windows.didChange?()
  }

  @MainActor private final class Session {
    let storage: RecordStorage
    var payload: RecordMealMemoDraftPayload
    var revision: Int64
    private var persisted: RecordMealMemoDraftPayload?
    private(set) var finished = false

    init(
      storage: RecordStorage, payload: RecordMealMemoDraftPayload, revision: Int64,
      persisted: RecordMealMemoDraftPayload?
    ) {
      self.storage = storage
      self.payload = payload
      self.revision = revision
      self.persisted = persisted
    }

    func persist(_ words: DishCardDraft) async -> Bool {
      guard !finished else { return true }
      payload.text = words.memo
      payload.selection = words.selection
      let draft = payload
      do {
        do {
          try await write(draft, atRevision: revision)
        } catch RecordEditError.staleDraftRevision {
          if draft.hasEdits {
            let current = try await retryRevision(for: draft.start.mealID)
            try await write(draft, atRevision: current)
          }
        }
        return true
      } catch { return false }
    }

    private func write(_ draft: RecordMealMemoDraftPayload, atRevision expected: Int64) async throws
    {
      revision = try await storage.writeMealMemoDraft(
        draft, expectedRevision: expected, updatedAt: RecordClock.milliseconds())
      persisted = draft.hasEdits ? draft : nil
    }

    func save(
      _ words: DishCardDraft, at: Int64, usage: RecordEditUsageConsent?,
      onCommit: () async -> Void
    ) async -> DishCardSave {
      guard !finished else { return .saved }
      payload.text = words.memo
      payload.selection = words.selection
      let draft = payload
      do {
        let offset =
          TimeZone.current.secondsFromGMT(
            for: Date(timeIntervalSince1970: Double(at) / 1000)) / 60
        let result: RecordMealMemoCompletion
        do {
          result = try await storage.completeMealMemo(
            draft, expectedRevision: revision, atMs: at, offsetMinutes: offset, usage: usage)
        } catch RecordEditError.staleDraftRevision {
          let current = try await retryRevision(for: draft.start.mealID)
          result = try await storage.completeMealMemo(
            draft, expectedRevision: current, atMs: at, offsetMinutes: offset, usage: usage)
        }
        if result == .mealGone {
          guard await persist(words) else { return .failed }
          let presence = try await storage.mealMemoPresence(draft.start.mealID)
          return presence == .gone ? .gone : .failed
        }
        finished = true
        if result == .saved { await onCommit() }
        return .saved
      } catch RecordEditError.operationTooLarge {
        return .tooLong
      } catch {
        return .failed
      }
    }

    func discard(onlyIfGone: Bool) async throws {
      guard !finished else { return }
      do {
        try await storage.discardMealMemoDraft(
          payload.start.mealID, expectedRevision: revision, atMs: RecordClock.milliseconds(),
          onlyIfGone: onlyIfGone)
      } catch RecordEditError.staleDraftRevision {
        // A newer revision belongs to a different write. Close the card and leave it available.
      }
      finished = true
    }

    private func retryRevision(for mealID: UUID) async throws -> Int64 {
      let latest = try await storage.openMealMemo(mealID)
      if let draft = latest.draft {
        guard case .read(let current) = draft, let persisted,
          current.payload == persisted, current.payload.text.utf8.elementsEqual(persisted.text.utf8)
        else { throw RecordEditError.staleDraftRevision }
      }
      return latest.revision
    }
  }
}
