import HONOMEDesign
import HONOMEStore
import SwiftUI

enum DishSheetFeelingRound {
  case record(RecordUnderPhotoFeelingRound)
  case fixture(item: UUID, initial: DishFeeling?)

  var item: UUID {
    switch self {
    case .record(let round): round.itemID
    case .fixture(let item, _): item
    }
  }

  var initial: DishFeeling? {
    switch self {
    case .record(let round): round.start.answer
    case .fixture(_, let initial): initial
    }
  }
}

enum DishFeelingFailure: Error {
  case gone, failed, busy, inactive
}

enum DishFeelingWrite {
  case saved, gone, failed
}

/// The caller supplies and releases the same round handle for every press.
struct DishSheetActions {
  var edit: (UUID) -> Void
  var beginFeeling: (UUID) async -> Result<DishSheetFeelingRound, DishFeelingFailure>
  var writeFeeling:
    (DishSheetFeelingRound, DishFeeling?, _ answeredAt: Int64) async -> DishFeelingWrite
  var endFeeling: (DishSheetFeelingRound) async -> Void
  var editName: ((UUID) -> Void)?
}

struct DishFeelingSurface: Equatable {
  enum Entry: Equatable { case sheet, review }
  let entry: Entry
  let id: UUID
}

@MainActor @Observable
final class DishFeelingPanelModel {
  struct Notice: Identifiable {
    let id = UUID()
    let failure: DishFeelingFailure
    let entry: DishFeelingSurface.Entry

    var title: LocalizedStringResource {
      switch failure {
      case .busy: .dishEditingElsewhere
      case .gone: .dishGone
      case .failed, .inactive: .dishFailed
      }
    }

    var note: LocalizedStringResource? {
      switch failure {
      case .busy: nil
      case .gone: .dishGoneNoteFeeling
      case .failed, .inactive: .dishFailedNoteFeeling
      }
    }

    var alert: Alert {
      Alert(
        title: Text(title), message: note.map { Text($0) }, dismissButton: .cancel(Text(.mealOk)))
    }
  }

  @MainActor @Observable
  final class Session {
    let handle: DishSheetFeelingRound
    let question: FeelingStamps.Question?
    var round: FeelingRound<DishFeeling>
    var began: (value: DishFeeling?, time: Duration, answeredAt: Int64)?
    var draining = false
    var finishing = false
    var timer: Task<Void, Never>?
    let actions: DishSheetActions
    let surface: DishFeelingSurface?

    var item: UUID { handle.item }

    /// Captures the shared round handle and the question for the current dish.
    init(
      handle: DishSheetFeelingRound, name: String, at now: Duration, actions: DishSheetActions,
      surface: DishFeelingSurface?
    ) {
      self.handle = handle
      self.actions = actions
      self.surface = surface
      self.round = FeelingRound(initial: handle.initial, openedAt: now)
      question =
        handle.initial == nil
        ? .init(
          about: name.isEmpty ? String(localized: .dishFeelingAskThis) : name,
          phrase: .dishFeelingAskAfter)
        : nil
    }
  }

  private let clock = ContinuousClock()
  private let epoch = ContinuousClock.now
  private let sleepUntil: (ContinuousClock.Instant) async throws -> Void
  private var desired: (item: UUID, token: UUID, surface: DishFeelingSurface?)?
  private var editPending = false
  private var occupied: Set<UUID> = []
  private var waiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
  private var notices: [Notice] = []
  private(set) var active: Session?
  var hasWork: Bool { desired != nil || !occupied.isEmpty }
  var activityChanged: (() -> Void)?
  /// Finds the pending message for the surface that owns it.
  func notice(for entry: DishFeelingSurface.Entry) -> Notice? {
    notices.first { $0.entry == entry }
  }
  private var now: Duration { epoch.duration(to: clock.now) }
  private var wallTime: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  /// Accepts a clock wait so the choice deadline can be controlled by a fixture.
  init(
    sleepUntil: @escaping (ContinuousClock.Instant) async throws -> Void = {
      try await ContinuousClock().sleep(until: $0)
    }
  ) {
    self.sleepUntil = sleepUntil
  }

  /// Claims a feeling round for the requested dish before showing its choices.
  func open(item: UUID, name: String, actions: DishSheetActions, surface: DishFeelingSurface? = nil)
  {
    guard !editPending,
      !(desired?.item == item && desired?.surface == surface),
      !(active?.item == item && active?.surface == surface)
    else { return }
    leave()
    let token = UUID()
    desired = (item, token, surface)
    activityChanged?()
    Task {
      guard await reserve(item, token: token) else { return }
      switch await actions.beginFeeling(item) {
      case .success(let handle):
        if desired?.token == token {
          desired = nil
          active = Session(handle: handle, name: name, at: now, actions: actions, surface: surface)
        } else {
          await actions.endFeeling(handle)
          release(item)
        }
      case .failure(let failure):
        if desired?.token == token { desired = nil }
        if failure != .inactive {
          notices.append(Notice(failure: failure, entry: surface?.entry ?? .sheet))
        }
        release(item)
      }
    }
  }

  /// Waits for the current feeling round to finish before opening the editor.
  func edit(_ item: UUID, actions: DishSheetActions, startingName: Bool = false) {
    guard !editPending else { return }
    editPending = true
    leave()
    Task {
      while occupied.contains(item) { await waitForEnd(item) }
      editPending = false
      let open = startingName ? actions.editName ?? actions.edit : actions.edit
      open(item)
    }
  }

  /// Drops a pending or active panel if its dish is gone from the surface.
  func retainItems(_ items: Set<UUID>, on surface: DishFeelingSurface? = nil) {
    if let pending = desired, pending.surface == surface, !items.contains(pending.item) {
      desired = nil
    }
    if let session = active, session.surface == surface, !items.contains(session.item) {
      leave()
    }
  }

  /// Closes the panel owned by the departing surface.
  func leave(on surface: DishFeelingSurface) {
    retainItems([], on: surface)
  }

  /// Removes the acknowledged error for a surface.
  func dismissFailure(on entry: DishFeelingSurface.Entry) {
    if let index = notices.firstIndex(where: { $0.entry == entry }) {
      notices.remove(at: index)
    }
  }

  /// Marks the start of a press for the active round.
  func press(_ value: DishFeeling?, in session: Session) {
    guard active === session else { return }
    session.began = (value, now, wallTime)
  }

  /// Accepts and queues a choice only while its round is active.
  func choose(_ value: DishFeeling?, in session: Session) {
    guard active === session else { return }
    let end = now
    let press = session.began.flatMap { $0.value == value ? $0 : nil }
    session.began = nil
    guard
      session.round.choose(
        value, beganAt: press?.time ?? end, endedAt: end, answeredAt: press?.answeredAt ?? wallTime
      )
    else { return }
    session.timer?.cancel()
    drain(session)
  }

  /// Dismisses the current panel and finishes its accepted work.
  func leave() {
    desired = nil
    defer { activityChanged?() }
    guard let session = active else { return }
    active = nil
    session.round.leave()
    session.timer?.cancel()
    if !session.draining { finish(session) }
  }

  /// Waits for the outstanding feeling rounds before leaving the window.
  func finishAll() async {
    leave()
    for item in Array(occupied) { while occupied.contains(item) { await waitForEnd(item) } }
  }

  /// Writes queued choices serially and reports any failure to the owning surface.
  private func drain(_ session: Session) {
    guard !session.draining else { return }
    session.draining = true
    Task {
      while let write = session.round.beginWrite() {
        let result = await session.actions.writeFeeling(
          session.handle, write.value, write.answeredAt)
        session.round.finishWrite(write.id, succeeded: result == .saved)
        switch result {
        case .saved: break
        case .gone:
          notices.append(Notice(failure: .gone, entry: session.surface?.entry ?? .sheet))
          session.round.leave()
        case .failed:
          notices.append(Notice(failure: .failed, entry: session.surface?.entry ?? .sheet))
        }
      }
      session.draining = false
      if session.round.shouldClose(at: now) {
        finish(session)
      } else if let deadline = session.round.deadline {
        waitToClose(session, deadline: deadline)
      }
    }
  }

  /// Waits for the active choice deadline before attempting to finish the round.
  private func waitToClose(_ session: Session, deadline: Duration) {
    let time = epoch.advanced(by: deadline)
    session.timer = Task { [weak self, weak session, sleepUntil] in
      do { try await sleepUntil(time) } catch { return }
      guard let self, let session, session.round.shouldClose(at: now) else { return }
      finish(session)
    }
  }

  /// Ends an idle closing round and releases the item for other editing.
  private func finish(_ session: Session) {
    guard !session.finishing else { return }
    session.finishing = true
    session.timer?.cancel()
    if active === session { active = nil }
    Task {
      await session.actions.endFeeling(session.handle)
      release(session.item)
    }
  }

  /// Waits for an earlier round to release the same item before claiming it.
  private func reserve(_ item: UUID, token: UUID) async -> Bool {
    while occupied.contains(item) {
      await waitForEnd(item)
    }
    guard desired?.token == token else { return false }
    occupied.insert(item)
    return true
  }

  /// Suspends until the item no longer has an open round.
  private func waitForEnd(_ item: UUID) async {
    await withCheckedContinuation { waiter in
      if occupied.contains(item) {
        waiters[item, default: []].append(waiter)
      } else {
        waiter.resume()
      }
    }
  }

  /// Releases the item and wakes work waiting to edit it.
  private func release(_ item: UUID) {
    occupied.remove(item)
    for waiter in waiters.removeValue(forKey: item) ?? [] { waiter.resume() }
    activityChanged?()
  }
}

struct FeelingPanel: View {
  let session: DishFeelingPanelModel.Session
  let model: DishFeelingPanelModel
  let line: CGRect
  let page: CGRect
  let safeBottom: CGFloat
  var measured: ((CGRect) -> Void)?
  let outside: (CGPoint) -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  /// One fade carries the panel and everything it dims, keyed to the round that is open.
  static let fade = Animation.easeInOut(duration: SurfaceMotion.fadeSeconds)

  private let inset = Tokens.Space.space3

  private var panelFrame: CGRect {
    let width = min(
      page.width, Tokens.Layout.controlMaxWidth + 2 * inset,
      page.width - 2 * (Tokens.Layout.screenMargin - inset))
    let height = FeelingStamps.height(at: textSize) + inset
    let bottom = page.maxY - max(safeBottom, inset)
    let top = max(page.minY, min(line.minY, bottom - height))
    return CGRect(x: page.midX - width / 2, y: top, width: max(0, width), height: height)
  }

  var body: some View {
    let frame = panelFrame
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusCard)
    ZStack(alignment: .topLeading) {
      Color.clear.contentShape(.rect)
        .onTapGesture { outside($0) }
        .accessibilityIdentifier("record.feeling.backdrop")
      FeelingStamps(
        feeling: session.round.visible, question: session.question,
        pressBegan: { model.press($0, in: session) },
        choose: { model.choose($0, in: session) }
      )
      .padding(.horizontal, inset)
      .padding(.bottom, inset)
      .frame(width: frame.width)
      .background { PaperBackground().clipShape(shape) }
      .overlay {
        shape.strokeBorder(
          .ink.opacity(Tokens.Opacity.feelingPanelRule), lineWidth: Tokens.Line.hairline)
      }
      .shadow(
        color: .black.opacity(Tokens.SurfaceShadow.FeelingPanel.opacity),
        radius: Tokens.SurfaceShadow.FeelingPanel.radius, y: Tokens.SurfaceShadow.FeelingPanel.y
      )
      .offset(x: frame.minX, y: frame.minY)
    }
    .onChange(of: frame, initial: true) { _, frame in measured?(frame) }
    // While it fades out, presses belong to the sheet again.
    .allowsHitTesting(model.active === session)
  }
}
