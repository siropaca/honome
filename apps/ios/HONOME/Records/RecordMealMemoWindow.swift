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

  var presenting: Bool { card != nil || opening }
  var isBusy: Bool { presenting || retained != nil }

  init(band: RecordBandModel, windows: RecordWindowFlows, owner: RecordFlow) {
    self.band = band
    self.windows = windows
    self.owner = owner
  }

  func open(_ id: UUID, content: MealMemoCardContent, restoring: Bool = false) async {
    guard !isBusy, let owner, windows.admitsEditing(in: owner) else { return }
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
      guard let baseline = read.context else {
        if !restoring { problem = .gone }
        return
      }
      var notice: DishCardProblem?
      if case .unreadable = read.draft {
        guard !restoring else { return }
        try await storage.discardMealMemoDraft(
          id, expectedRevision: read.revision, atMs: RecordClock.milliseconds())
        read = try await storage.openMealMemo(id)
        notice = .draftUnreadable
      }
      guard !Task.isCancelled, windows.admitsEditing(in: owner) else { return }
      let initial: RecordMealMemoDraftPayload
      let reopen: Bool
      if case .read(let draft) = read.draft {
        initial = draft.payload
        reopen = true
      } else {
        initial = .init(start: baseline)
        reopen = false
      }
      let session = Session(storage: storage, payload: initial, revision: read.revision)
      present(session, content: content, reopen: reopen || !restoring, notice: notice)
    } catch {
      if !restoring { problem = .failed }
    }
  }

  func restore(load: DaysPhotoLoader?) async {
    guard !recovery, card == nil, !opening, let owner, windows.canRestoreEditing(in: owner),
      windows.admitsEditing(in: owner)
    else { return }
    recovery = true
    defer { recovery = false }
    if let (session, content) = retained {
      retained = nil
      present(session, content: content, reopen: true)
      return
    }
    guard let drafts = try? await band.storage.mealMemoDrafts() else { return }
    for entry in drafts {
      guard !isBusy, !Task.isCancelled, windows.canRestoreEditing(in: owner) else { return }
      guard entry.isMealAvailable, case .read(let draft) = entry.draft else { continue }
      let id = draft.payload.start.mealID
      guard !windows.cardOwns(id), !windows.defersDraft(id, revision: draft.revision),
        let source = try? await band.storage.mealSnapshot(id: id)
      else { continue }
      let meal = DaysRecordProjection.review(source, current: false, versions: [:], unsent: [])
      let date = source.items.first.map {
        Date(timeIntervalSince1970: Double($0.atMs) / 1000)
          .formatted(.dateTime.locale(Locale(identifier: "ja_JP")).month().day())
      }
      await open(
        id,
        content: .init(
          title: [date, meal.time].compactMap { $0 }.joined(separator: " · "),
          place: meal.place, placeKind: meal.placeKind, photos: meal.dishes, load: load),
        restoring: true)
    }
  }

  private func present(
    _ session: Session, content: MealMemoCardContent, reopen: Bool, notice: DishCardProblem? = nil
  ) {
    self.session = session
    let initial = session.payload
    let request = DishCardRequest(
      mealMemo: content, when: content.title,
      initial: .init(
        memo: initial.text, focus: reopen ? .memo : nil, selection: initial.selection),
      original: .init(memo: initial.start.value ?? ""), problem: notice, handle: .init(),
      draftChanged: { words in _ = await session.persist(words) },
      park: { words in await session.persist(words) },
      save: { [weak self] words, time in
        guard let self else { return .failed }
        let usage = await band.usage?.editUsageConsent()
        return await session.save(words, at: time, usage: usage) {
          await self.worker?.wake(.committed)
        }
      },
      discard: { try await session.discard() },
      closed: { [weak self] id, keepsDraft in self?.close(id, keepsDraft: keepsDraft) })
    card = request
    let meal = session.payload.start.mealID
    observation = Task { [weak self, storage = band.storage] in
      await RecordObservationRetry.run { [weak self] in
        for try await source in try await storage.observeMeal(id: meal) {
          guard let self, var request = card, !Task.isCancelled else { return }
          guard source == nil else { continue }
          session.gone = true
          request.itemGone = true
          card = request
          if let controller = request.handle?.controller {
            controller.update(request, environment: controller.appearance)
          }
          return
        }
      }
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
    if let controller = card.handle?.controller {
      let ready = await controller.parkAndClose(retainUnwritten: forRescue ? {} : nil)
      if !ready, forRescue { retained = nil }
      return ready
    }
    close(card.id)
    return true
  }

  private func close(_ id: UUID, keepsDraft: Bool = false) {
    guard card?.id == id else { return }
    if let owner, let session, retained == nil {
      let meal = session.payload.start.mealID
      if keepsDraft { windows.deferDraft(meal, revision: session.revision) }
      windows.releaseCard(meal, from: owner)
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
    var gone = false
    private var finished = false

    init(storage: RecordStorage, payload: RecordMealMemoDraftPayload, revision: Int64) {
      self.storage = storage
      self.payload = payload
      self.revision = revision
    }

    func persist(_ words: DishCardDraft) async -> Bool {
      guard !finished, !gone else { return true }
      payload.text = words.memo
      payload.selection = words.selection
      do {
        revision = try await atRevision { revision in
          try await self.storage.writeMealMemoDraft(
            self.payload, expectedRevision: revision, updatedAt: RecordClock.milliseconds())
        }
        return true
      } catch RecordMemoError.mealGone {
        gone = true
        return true
      } catch { return false }
    }

    func save(
      _ words: DishCardDraft, at: Int64, usage: RecordEditUsageConsent?,
      onCommit: () async -> Void
    ) async -> DishCardSave {
      payload.text = words.memo
      payload.selection = words.selection
      do {
        let offset =
          TimeZone.current.secondsFromGMT(
            for: Date(timeIntervalSince1970: Double(at) / 1000)) / 60
        let result = try await atRevision { revision in
          try await self.storage.completeMealMemo(
            self.payload, expectedRevision: revision, atMs: at, offsetMinutes: offset, usage: usage)
        }
        if result == .mealGone {
          gone = true
          return .gone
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

    func discard() async throws {
      guard !finished else { return }
      try await atRevision { revision in
        try await self.storage.discardMealMemoDraft(
          self.payload.start.mealID, expectedRevision: revision, atMs: RecordClock.milliseconds())
      }
      finished = true
    }

    private func atRevision<T>(_ action: (Int64) async throws -> T) async throws -> T {
      do { return try await action(revision) } catch RecordEditError.staleDraftRevision {
        revision = try await storage.openMealMemo(payload.start.mealID).revision
        return try await action(revision)
      }
    }
  }
}
