import HONOMEAccount
import HONOMEDomain
import HONOMELocation
import HONOMEShell
import HONOMEStore
import SwiftUI

/// Owns the account’s writing draft while it is presented in this window.
@MainActor @Observable
final class RecordWriteFlow {
  private let band: RecordBandModel
  private let windows: RecordWindowFlows
  private weak var owner: RecordFlow?
  private var session: RecordWriteSession?
  private var opening = false
  private var operation: Task<Void, Never>?
  private var meal: RecordWriteMealContext?
  private(set) var mealObservationGeneration = 0
  private var selectionName: String?
  private var status: LocationStatus?
  private var measuredArea: RecordPlace?
  private var focusName = true
  private let placeSelection = RecordPlaceSelection()

  var shopSearchRequest: RecordPlaceSelection.Search? {
    guard let input = session?.payload else { return nil }
    return placeSelection.search(locating: isLocating(input))
  }

  func loadShopCatalog(_ request: RecordPlaceSelection.Search?) async {
    guard let request, let input = session?.payload else { return }
    let search = input.measurementItemID.map(RecordShopSearch.write) ?? .camera(nil)
    await placeSelection.loadCatalog(request, from: storage, for: search)
  }

  private var alert: RecordWritePageState.Alert?
  private(set) var saving = false
  private(set) var fadingSavedPage = false
  var problem: LocalizedStringResource?
  struct Saved: Equatable {
    let completion: RecordWriteCompletion
    let landing: RecordLanding

    init(completion: RecordWriteCompletion, origin: CGRect) {
      self.completion = completion
      let destination: RecordLanding.Destination =
        switch completion.landing {
        case .source: .source
        case .band: .band(mealID: completion.mealID, placeChanged: completion.bandChanged)
        case .meal: .meal(mealID: completion.mealID, firstItemID: completion.itemID)
        }
      landing = .init(
        prints: [.init(itemID: completion.itemID, origin: origin)], mealCount: 1,
        destination: destination)
    }
  }

  private(set) var saved: Saved?
  var slipFrame = CGRect.zero
  let nameFields = RecordNameFields()
  private(set) var nameFieldKey = RecordNameFields.Key(.write, UUID())

  #if INTERNAL && targetEnvironment(simulator)
    var nameCheckpointed: Bool { session?.nameCheckpointed == true }
  #endif

  var showing: Bool { session != nil }
  var isBusy: Bool { opening || showing || operation != nil }
  private var storage: RecordStorage { band.storage }

  init(band: RecordBandModel, windows: RecordWindowFlows, owner: RecordFlow) {
    self.band = band
    self.windows = windows
    self.owner = owner
    owner.locationDidChange = { [weak self] id, state in self?.locationChanged(id, state: state) }
  }

  /// Entry point for the strip and for callers that already display a particular meal.
  func open(
    addingTo mealID: UUID? = nil, at date: Date = .now, canPresent: () -> Bool = { true }
  ) async {
    await open(addingTo: mealID, at: date, revision: nil, canPresent: canPresent)
  }

  func restore(revision: Int64, canPresent: () -> Bool) async {
    await open(addingTo: nil, at: .now, revision: revision, canPresent: canPresent)
  }

  private func open(
    addingTo mealID: UUID?, at date: Date, revision: Int64?, canPresent: () -> Bool
  ) async {
    guard !isBusy, let owner, canPresent() else { return }
    if let revision, !windows.canRestoreWrite(revision: revision, in: owner) { return }
    switch windows.claimWrite(in: owner) {
    case .acquired: break
    case .editingElsewhere:
      if revision == nil { problem = .dishEditingElsewhere }
      return
    case .unavailable:
      return
    }
    opening = true
    defer {
      opening = false
      if session == nil { windows.releaseWrite(in: owner) }
    }
    await prepareWrite(
      addingTo: mealID, at: date, revision: revision, owner: owner,
      canPresent: canPresent)
    if session == nil { await storage.closeWriteDraft() }
  }

  private func prepareWrite(
    addingTo mealID: UUID?, at date: Date, revision: Int64?, owner: RecordFlow,
    canPresent: () -> Bool
  ) async {
    do {
      let opened = try await storage.openWriteDraft(expectedRevision: revision)
      guard canPresent(), !Task.isCancelled, windows.admitsEditing(in: owner) else { return }
      if revision != nil, opened.draft == nil, !opened.discardedUnreadable { return }
      if let mealID, let draft = opened.draft {
        guard case .add(to: let target) = draft.payload.entry, target.mealID == mealID else {
          problem = .writeDraftPending
          return
        }
      }
      let now = RecordClock.milliseconds(date)
      let offset = TimeZone.current.secondsFromGMT(for: date) / 60
      let target = opened.draft?.payload.entry.meal?.mealID ?? mealID
      let context: RecordWriteMealContext?
      if let draft = opened.draft, draft.payload.entry.meal == nil {
        context = nil
      } else {
        context = try await storage.writeMealContext(
          atMs: now, offsetMinutes: offset, mealID: target)
      }
      if let mealID, opened.draft == nil {
        guard context != nil else {
          problem = .dishGone
          return
        }
        guard try await storage.canAddToMeal(mealID) else {
          problem = .writeMealLoading
          return
        }
      }
      guard canPresent(), !Task.isCancelled, windows.admitsEditing(in: owner) else { return }

      let input: RecordWriteDraftPayload
      let newMeasurement: UUID?
      if let draft = opened.draft {
        input = draft.payload
        newMeasurement = nil
      } else {
        let entry: RecordWriteDraftPayload.Entry
        if mealID != nil, let context {
          entry = .add(to: context.snapshot)
          newMeasurement = nil
        } else {
          entry = .plus(currentMeal: context?.snapshot)
          newMeasurement = try await storage.beginWriteDraftLocation(
            openedAt: now, expectedRevision: opened.revision)
        }
        input = .init(
          openedAt: now, offsetMinutes: offset, entry: entry,
          mealChoice: context == nil ? .new : .current, field: .name(itemIndex: 0),
          measurementItemID: newMeasurement)
      }
      let job: RecordLocationJob?
      if let id = opened.draft?.payload.measurementItemID, input.locationFix == nil {
        job = try await storage.locationJobs(atMs: now, itemID: id).first
      } else {
        job = nil
      }
      let shopName: String?
      if case .shop(let id) = input.selectedPlace {
        shopName = try? await storage.recordShopLabel(id: id)
      } else {
        shopName = nil
      }
      guard canPresent(), !Task.isCancelled, windows.admitsEditing(in: owner),
        windows.cameraPresenter(for: owner)?.showingCamera != true
      else {
        if newMeasurement != nil {
          try await storage.discardWriteDraft(expectedRevision: opened.revision, atMs: now)
        }
        return
      }
      meal = context
      selectionName = shopName
      focusName = input.field == .name(itemIndex: 0)
      if input.field == .shopName { placeSelection.open(restoringShopFocus: true) }
      measuredArea = input.locationFix?.region?.selectablePlace
      status = nil
      band.clearNotice()
      nameFieldKey = .init(.write, UUID())
      session = .init(storage: storage, payload: input, revision: opened.revision)
      if opened.discardedUnreadable { problem = .dishDraftUnreadable }
      if let job {
        owner.tracker?.restore(id: job.itemID, window: job.window)
      } else if let newMeasurement {
        owner.tracker?.shutter(id: newMeasurement, at: date)
      }
    } catch RecordStoreError.wrongSession {
      return
    } catch {
      if let revision {
        if !Task.isCancelled { windows.deferWriteRecovery(revision: revision) }
      } else {
        problem = .dishFailed
      }
    }
  }

  /// Restarts the clock-sensitive observation after the cover returns to the foreground.
  func refreshMeal() {
    mealObservationGeneration += 1
  }

  func observeMeal() async {
    guard let session, let id = session.payload.entry.meal?.mealID else { return }
    let offset = TimeZone.current.secondsFromGMT() / 60
    await RecordObservationRetry.run {
      for try await context in try await storage.observeWriteMealContext(
        mealID: id, offsetMinutes: offset)
      {
        guard !Task.isCancelled, self.session === session else { return }
        meal = context
      }
    }
  }

  /// Requests system permission only once this editor has a window to receive it.
  func presented() {
    if let id = session?.payload.measurementItemID { owner?.tracker?.preview(id: id) }
  }

  var state: RecordWritePageState? {
    guard let input = session?.payload else { return nil }
    let inherited = input.inheritedPlace(live: meal)
    let joins = input.joins(inherited)
    let place = selectedLocation(input)
    let displayed: RecordWords.Place
    if case .add = input.entry {
      displayed = RecordWords.place(inherited)
    } else if case .newShop(let name) = input.selectedPlace {
      displayed = RecordWords.place(.shop(name))
    } else if joins, input.selectedPlace == nil, meal == nil || inherited.joiningSelection != nil {
      displayed = RecordWords.place(inherited)
    } else {
      let shown = place ?? measuredArea
      displayed = RecordWords.previewPlace(
        shown, locating: shown == nil && isLocating(input), shopName: selectionName)
    }
    let note = placeNote(input)
    let picker: RecordPlacePanel.State? =
      placeSelection.isOpen
      ? .init(
        current: pickerSelection(input, inherited: inherited, joins: joins),
        area: measuredArea, locating: isLocating(input),
        note: note, showsSettings: owner?.locationIsDenied == true || status == .denied,
        effect: joins ? meal.map { .init(join: $0.join, place: inherited) } : nil,
        startsTyping: placeSelection.restoresShopFocus,
        offers: { [catalog = placeSelection.catalog] query in
          catalog.map { .init($0.offers(query: query)) }
        })
      : nil
    return .init(
      name: input.items[0].name, meal: mealState(input, joins: joins), place: displayed,
      placeNote: displayed.kind == .none ? note : nil, picker: picker, alert: alert,
      focusName: focusName, saving: saving)
  }

  var actions: RecordWritePageActions {
    .init(
      changeName: changeName, focusName: updateNameFocus, focusShop: updateShopFocus,
      selectNewMeal: selectNewMeal,
      changePlace: openPicker, closePlace: closePicker, selectPlace: selectPlace,
      openLocationSettings: CLLocationPermission.openSettings, close: close, save: save,
      resume: { [weak self] in self?.alert = nil }, discard: discard, retry: retry,
      copyFailed: copyFailed, keepDraftAndClose: keepDraftAndClose)
  }

  private var acceptsInput: Bool { session != nil && operation == nil && alert == nil }

  private func changeName(_ name: String) {
    guard acceptsInput else { return }
    session?.change { $0.items[0].name = name }
  }

  private func updateNameFocus(_ focused: Bool) {
    guard acceptsInput, !placeSelection.isOpen else { return }
    focusName = focused
    session?.change { $0.field = focused ? .name(itemIndex: 0) : nil }
  }

  private func selectNewMeal(_ new: Bool) {
    guard acceptsInput, let session, case .plus = session.payload.entry else { return }
    let place = session.payload.inheritedPlace(live: meal)
    session.change { $0.switchMeal(new: new, joiningPlace: place) }
    if session.payload.selectedPlace == nil { selectionName = nil }
  }

  private func openPicker() {
    guard acceptsInput, let session, case .plus = session.payload.entry else { return }
    nameFields.commit(nameFieldKey)
    placeSelection.open()
  }

  private func closePicker() {
    guard acceptsInput, placeSelection.isOpen else { return }
    placeSelection.dismiss()
    restoreNameFocus()
  }

  private func updateShopFocus(_ focused: Bool) {
    guard acceptsInput, placeSelection.isOpen else { return }
    session?.change { $0.field = focused ? .shopName : nil }
  }

  private func selectPlace(_ choice: RecordPlacePanel.Selection) {
    guard acceptsInput, placeSelection.isOpen, let session else { return }
    placeSelection.receive(choice) { applyPlace($0, to: session) }
    restoreNameFocus()
  }

  private func restoreNameFocus() {
    session?.change { $0.field = focusName ? .name(itemIndex: 0) : nil }
  }

  private func applyPlace(_ choice: RecordPlacePanel.Selection, to session: RecordWriteSession) {
    selectionName = nil
    switch choice {
    case .newShop(let name):
      session.change { $0.selectedPlace = .newShop(name: name) }
    case .place(let place):
      session.change { $0.selectedPlace = .init(place) }
      if case .shop(let id) = place {
        selectionName = placeSelection.catalog?.name(of: id)
        if selectionName == nil {
          Task {
            let words = await band.placeWords(for: place, locating: false)
            guard self.session === session, session.payload.selectedPlace == .shop(id) else {
              return
            }
            selectionName = words.name
          }
        }
      }
    }
  }

  private func pickerSelection(
    _ input: RecordWriteDraftPayload, inherited: RecordMealPlace, joins: Bool
  ) -> RecordPlacePanel.Selection {
    if case .newShop(let name) = input.selectedPlace { return .newShop(name) }
    let inheritedSelection =
      joins ? inherited.joiningSelection ?? (meal == nil ? RecordPlace.noPlace : nil) : nil
    return .place(selectedLocation(input) ?? inheritedSelection ?? measuredArea ?? .noPlace)
  }

  private func selectedLocation(_ input: RecordWriteDraftPayload) -> RecordPlace? {
    switch input.selectedPlace {
    case .shop(let id): .shop(id)
    case .home: .home
    case .region(let region): .region(region)
    case .noPlace: RecordPlace.noPlace
    case .newShop, nil: nil
    }
  }

  private func mealState(_ input: RecordWriteDraftPayload, joins: Bool) -> RecordWritePageState.Meal
  {
    switch input.entry {
    case .plus:
      let join = input.entry.meal.map {
        RecordWritePageState.Meal.Join(
          count: meal?.join.count ?? 1, earlier: meal?.join.earlier ?? !$0.wasCurrent)
      }
      return .choose(join, joins: joins)
    case .add(let copy):
      if copy.wasCurrent, meal?.join.earlier == false { return .addToCurrent }
      let day = recordDayClock(
        atMs: copy.startedAt, offsetMinutes: copy.startedOffsetMinutes,
        wallTime: copy.startedWallTime)?.day
      let today = RecordWords.today()
      let title =
        day.map { RecordWords.dayTitle($0, today: today) } ?? String(localized: .mealEarlier)
      return .addToEarlier(day: title)
    }
  }

  private func isLocating(_ input: RecordWriteDraftPayload) -> Bool {
    guard input.measurementItemID != nil, owner?.locationIsDenied != true else { return false }
    return status == .pending || (status == nil && input.locationFix == nil)
  }

  private func placeNote(_ input: RecordWriteDraftPayload) -> LocalizedStringResource? {
    guard input.measurementItemID != nil else { return nil }
    if owner?.locationIsDenied == true || status == .denied { return .placeNotAllowed }
    if status == .unavailable || input.locationFix?.state == .unavailable { return .placeNotFound }
    if case .located(_, nil)? = status { return .placeUnnamed }
    if input.locationFix?.state == .fixed, measuredArea == nil { return .placeUnnamed }
    return nil
  }

  private func locationChanged(_ id: UUID, state: LocationStatus) {
    guard session?.payload.measurementItemID == id else { return }
    status = state
    if case .located(_, let region) = state { measuredArea = region?.selectablePlace }
  }

  private func close() {
    guard acceptsInput else { return }
    nameFields.commit(nameFieldKey)
    if session?.payload.hasName == true {
      alert = .discard
    } else {
      discard()
    }
  }

  private func save() {
    guard acceptsInput, !placeSelection.isOpen, let session else { return }
    nameFields.commit(nameFieldKey)
    guard RecordWritePageState.previewName(session.payload.items[0].name) != nil else { return }
    let origin = slipFrame
    saving = true
    let pressed = RecordClock.milliseconds()
    operation = Task {
      let execution = RecordSyncExecution {}
      var handedOff = false
      defer {
        if !handedOff { execution.end() }
        saving = false
        operation = nil
      }
      do {
        let usage = await band.usage?.editUsageConsent()
        let result = try await session.complete(atMs: pressed, usage: usage)
        handedOff = band.wakeAfterSave(result.itemID, execution: execution)
        fadingSavedPage = true
        saved = .init(completion: result, origin: origin)
        try? await Task.sleep(for: .seconds(RecordMotionView.fade))
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { finish() }
      } catch RecordEditError.operationTooLarge {
        alert = .tooLong
      } catch RecordStoreError.mealStillLoading {
        problem = .writeMealLoading
      } catch RecordStoreError.wrongSession {
        finish()
      } catch {
        alert = .saveFailed
      }
    }
  }

  /// Hands a committed save to this window exactly once.
  func takeSaved() -> Saved? {
    defer { saved = nil }
    return saved
  }

  private func discard() {
    guard operation == nil, let session else { return }
    alert = nil
    operation = Task {
      defer { operation = nil }
      await discard(session)
    }
  }

  private func discard(_ session: RecordWriteSession) async {
    do {
      try await session.discard()
      finish()
    } catch RecordStoreError.wrongSession {
      finish()
    } catch {
      if session.payload.hasName {
        alert = .discardFailed
      } else {
        await finishKeepingDraft(session)
      }
    }
  }

  private func keepDraftAndClose() {
    guard operation == nil, let session else { return }
    operation = Task {
      defer { operation = nil }
      await finishKeepingDraft(session)
    }
  }

  private func finishKeepingDraft(_ session: RecordWriteSession) async {
    await storage.closeWriteDraft()
    // Releasing the writing slot asks the window to recover the next draft immediately.
    windows.deferWriteRecovery(revision: session.revision)
    finish()
  }

  private func retry() {
    alert = nil
    save()
  }

  private func copyFailed() {
    alert = nil
    problem = .dishFailedNote
  }

  func commitName() {
    if acceptsInput, !placeSelection.isOpen { nameFields.commit(nameFieldKey) }
  }

  func checkpoint() async {
    commitName()
    try? await session?.checkpoint()
  }

  /// Keeps the current input for the same account while its window is being retired.
  func park() async -> Bool {
    while opening, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)) }
    guard !Task.isCancelled else { return false }
    await operation?.value
    guard let session else { return true }
    commitName()
    let task = Task {
      if session.payload.hasName {
        do {
          try await session.checkpoint()
          await storage.closeWriteDraft()
          finish()
        } catch RecordStoreError.wrongSession {
          finish()
        } catch {
          alert = .saveFailed
        }
      } else {
        await discard(session)
      }
    }
    operation = task
    await task.value
    operation = nil
    return self.session == nil
  }

  private func finish() {
    if let id = session?.payload.measurementItemID { owner?.tracker?.dismissPreview(id: id) }
    session = nil
    alert = nil
    placeSelection.dismiss()
    slipFrame = .zero
    fadingSavedPage = false
    if let owner { windows.releaseWrite(in: owner) }
  }
}
