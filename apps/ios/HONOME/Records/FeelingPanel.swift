import HONOMEDesign
import SwiftUI

/// The caller owns persistence and the lifetime of any provisional write.
struct DishSheetActions {
  var edit: (UUID) -> Void
  var writeFeeling: (_ item: UUID, _ round: UUID, _ value: DishFeeling?) async -> Bool
  var endFeeling: (_ item: UUID, _ round: UUID, _ changed: Bool) -> Void
}

@MainActor @Observable
final class DishFeelingPanelModel {
  @MainActor @Observable
  final class Session {
    let id = UUID()
    let item: UUID
    let question: FeelingStamps.Question?
    var round: FeelingRound<DishFeeling>
    var began: (value: DishFeeling?, time: Duration)?
    var draining = false
    var timer: Task<Void, Never>?
    let actions: DishSheetActions

    init(
      item: UUID, name: String, feeling: DishFeeling?, at now: Duration, actions: DishSheetActions
    ) {
      self.item = item
      self.actions = actions
      self.round = FeelingRound(initial: feeling, openedAt: now)
      question =
        feeling == nil
        ? .init(
          about: name.isEmpty ? String(localized: .dishFeelingAskThis) : name,
          phrase: .dishFeelingAskAfter)
        : nil
    }
  }

  private let clock = ContinuousClock()
  private let epoch = ContinuousClock.now
  private var finishing: Set<UUID> = []
  private var queuedOpen: (item: UUID, name: String, actions: DishSheetActions)?
  private(set) var active: Session?
  var failure: UUID?
  private var now: Duration { epoch.duration(to: clock.now) }

  func open(item: UUID, name: String, feeling: DishFeeling?, actions: DishSheetActions) {
    guard active?.item != item else { return }
    leave()
    if finishing.contains(item) {
      queuedOpen = (item, name, actions)
      return
    }
    active = Session(item: item, name: name, feeling: feeling, at: now, actions: actions)
  }

  func press(_ value: DishFeeling?, in session: Session) {
    guard active === session else { return }
    session.began = (value, now)
  }

  func choose(_ value: DishFeeling?, in session: Session) {
    guard active === session else { return }
    let end = now
    let start = session.began.flatMap { $0.value == value ? $0.time : nil } ?? end
    session.began = nil
    guard session.round.choose(value, beganAt: start, endedAt: end) else { return }
    session.timer?.cancel()
    drain(session)
  }

  func leave() {
    queuedOpen = nil
    guard let session = active else { return }
    active = nil
    failure = nil
    finishing.insert(session.item)
    session.round.leave()
    session.timer?.cancel()
    if !session.draining { finish(session) }
  }

  private func drain(_ session: Session) {
    guard !session.draining else { return }
    session.draining = true
    Task {
      while let write = session.round.beginWrite() {
        let saved = await session.actions.writeFeeling(session.item, session.id, write.value)
        session.round.finishWrite(write.id, succeeded: saved)
        if !saved, active === session { failure = session.id }
      }
      session.draining = false
      if session.round.shouldClose(at: now) {
        finish(session)
      } else if let deadline = session.round.deadline {
        waitToClose(session, deadline: deadline)
      }
    }
  }

  private func waitToClose(_ session: Session, deadline: Duration) {
    let time = epoch.advanced(by: deadline)
    session.timer = Task { [weak self, weak session, clock] in
      do { try await clock.sleep(until: time) } catch { return }
      guard let self, let session, session.round.shouldClose(at: now) else { return }
      finish(session)
    }
  }

  private func finish(_ session: Session) {
    session.timer?.cancel()
    if active === session { active = nil }
    finishing.remove(session.item)
    session.actions.endFeeling(
      session.item, session.id, session.round.saved != session.round.initial)
    if active == nil, let queuedOpen, queuedOpen.item == session.item {
      self.queuedOpen = nil
      open(
        item: queuedOpen.item, name: queuedOpen.name, feeling: session.round.saved,
        actions: queuedOpen.actions)
    }
  }
}

struct FeelingPanel: View {
  let session: DishFeelingPanelModel.Session
  let model: DishFeelingPanelModel
  let line: CGRect
  let page: CGRect
  let safeBottom: CGFloat
  let outside: (CGPoint) -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  private let inset: CGFloat = 12

  var body: some View {
    let width = min(
      page.width, Tokens.Layout.controlMaxWidth + 2 * inset,
      page.width - 2 * (Tokens.Layout.screenMargin - inset))
    let height = FeelingStamps.height(at: textSize) + inset
    let bottom = page.maxY - max(safeBottom, inset)
    let top = max(page.minY, min(line.minY, bottom - height))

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
      .frame(width: max(0, width))
      .background { PaperBackground().clipShape(.rect(cornerRadius: 14)) }
      .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.ink.opacity(0.14)) }
      .shadow(color: .black.opacity(0.22), radius: 13, y: 8)
      .offset(x: page.midX - width / 2, y: top)
    }
  }
}
