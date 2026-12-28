import Foundation
import GRDB
import HONOMEDomain

/// Use a strictly increasing foreground ID and reuse it when only visibility changes.
public struct RecordFeelingQuestionContext: Sendable {
  package let candidateMealID: UUID?
  package let foregroundID: UInt64
  package let online: Bool
  public let canShow: Bool
  public let offsetMinutes: Int?

  /// Takes the candidate only from a snapshot captured on foreground entry.
  public init(
    foreground snapshot: RecordSnapshot, foregroundID: UInt64, online: Bool,
    canShow: Bool, offsetMinutes: Int?
  ) {
    self.init(
      candidateMealID: snapshot.band == .previous ? snapshot.meal?.id : nil,
      foregroundID: foregroundID, online: online, canShow: canShow, offsetMinutes: offsetMinutes)
  }

  private init(
    candidateMealID: UUID?, foregroundID: UInt64, online: Bool, canShow: Bool, offsetMinutes: Int?
  ) {
    self.candidateMealID = candidateMealID
    self.foregroundID = foregroundID
    self.online = online
    self.canShow = canShow
    self.offsetMinutes = offsetMinutes
  }

  public func withVisibility(_ canShow: Bool) -> Self {
    .init(
      candidateMealID: candidateMealID, foregroundID: foregroundID, online: online,
      canShow: canShow, offsetMinutes: offsetMinutes)
  }

  fileprivate func withoutCandidate() -> Self {
    .init(
      candidateMealID: nil, foregroundID: foregroundID, online: online,
      canShow: canShow, offsetMinutes: offsetMinutes)
  }
}

/// Carries the origin through the sheet and its edit cards.
public struct RecordFeelingQuestionOpening: Equatable, Sendable {
  public let mealID: UUID
  public let itemID: UUID?
  fileprivate let ticket: SessionTicket

  func matches(meal: String, ticket: SessionTicket) -> Bool {
    self.ticket == ticket && mealID.recordKey == meal
  }
}

struct StoredMealQuestion: Sendable {
  let meal: String
  let state: MealQuestionState
  let askedHere: Bool
  let dirty: Bool
  let answeredHere: Bool

  init(_ row: Row) {
    meal = row["meal_id"]
    let reason = (row["reason"] as String?).flatMap(MealQuestionReason.init(rawValue:))
    let end = (row["ended_at"] as Int64?).flatMap { at in
      reason.map { MealQuestionEnd(endedAtMs: at, reason: $0) }
    }
    state = .init(
      askedAtMs: row["asked_at"], offsetMin: row["offset_min"],
      end: end)
    askedHere = row["asked_here"]
    dirty = row["dirty"]
    answeredHere = row["answered_here"]
  }

  var input: FeelingQuestionState {
    .init(
      mealId: meal, askedAtMs: state.askedAtMs, offsetMin: state.offsetMin,
      endedAtMs: state.end?.endedAtMs)
  }
}

extension RecordStorage {
  package func feelingQuestionBandMealID() throws -> UUID? {
    try access { store in
      try store.read { db, _ in
        try store.latestMealKey(db, through: .max).flatMap(UUID.init(uuidString:))
      }
    }
  }

  /// Reading starts no question. The caller commits the start just before changing the band.
  package func observeFeelingQuestion(
    _ context: RecordFeelingQuestionContext,
    nowMs: @escaping @Sendable () -> Int64 = {
      Int64((Date.now.timeIntervalSince1970 * 1000).rounded())
    }
  ) throws -> AsyncThrowingStream<FeelingQuestionResult, Error> {
    let store = try access { $0 }
    let (changes, change) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let (values, value) = AsyncThrowingStream<FeelingQuestionResult, Error>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    let token = DatabaseRegionObservation(
      tracking: Table("items"), Table("memberships"), Table("removed_items"), Table("item_edits"),
      Table("meal_questions"), Table("signed_in_account"), Table("auth_state")
    ).start(in: store.database.queue) { error in
      value.finish(throwing: error)
      change.finish()
    } onChange: { _ in
      change.yield(())
    }
    change.yield(())
    let task = Task { [weak self] in
      var timer: Task<Void, Never>?
      defer { timer?.cancel() }
      var last: FeelingQuestionResult?
      var current = context
      do {
        for await _ in changes {
          guard !Task.isCancelled, let self else { break }
          timer?.cancel()
          let now = nowMs()
          let observation = try await self.readFeelingQuestion(current, atMs: now)
          if observation.bandMeal != current.candidateMealID?.recordKey {
            current = current.withoutCandidate()
          }
          if observation.result != last {
            value.yield(observation.result)
            last = observation.result
          }
          if let next = observation.refreshAt {
            timer = Task {
              do {
                try await Task.sleep(for: .milliseconds(max(1, next - nowMs())))
                change.yield(())
              } catch {}
            }
          }
        }
        value.finish()
      } catch {
        value.finish(throwing: error)
      }
    }
    value.onTermination = { _ in
      token.cancel()
      task.cancel()
      change.finish()
    }
    return values
  }

  func readFeelingQuestion(_ context: RecordFeelingQuestionContext, atMs: Int64) throws
    -> (result: FeelingQuestionResult, bandMeal: String?, refreshAt: Int64?)
  {
    let store = try access { $0 }
    let questions = try store.read { db, _ in try store.unendedMealQuestions(db) }
    let dayEnds = questions.compactMap { feelingQuestionDayEnd($0.input) }
    if dayEnds.contains(where: { $0 <= atMs }) {
      try access { store in
        try store.write { db, _ in try store.expireMealQuestions(db, atMs: atMs) }
      }
    }
    return try store.read { db, _ in
      let (result, bandMeal) = try store.resolveFeelingQuestion(db, context, atMs: atMs)
      let refreshAt = (dayEnds.filter { $0 > atMs } + [result.refreshAtMs].compactMap { $0 }).min()
      return (result, bandMeal, refreshAt)
    }
  }

  /// Rechecks the current band and persists a start only when it will actually be displayed.
  package func feelingQuestionDecision(
    _ context: RecordFeelingQuestionContext, atMs: Int64
  ) throws -> FeelingQuestionResult {
    try readFeelingQuestion(context, atMs: atMs).result
  }

  package func showFeelingQuestion(
    _ context: RecordFeelingQuestionContext, atMs: Int64, usage: RecordEditUsageConsent? = nil,
    canShow: @MainActor @Sendable () -> Bool = { true }
  ) async throws -> FeelingQuestionResult? {
    guard await canShow() else { return nil }
    try Task.checkCancellation()
    return try access { store in
      try store.writeWithEditUsage(usage) { db, usage in
        try store.expireMealQuestions(db, atMs: atMs)
        let (result, _) = try store.resolveFeelingQuestion(db, context, atMs: atMs)
        guard result.display != .none else { return nil }
        if result.display == .start, let meal = result.mealId, let offset = context.offsetMinutes {
          try store.saveMealQuestion(
            db, meal: meal, state: .init(askedAtMs: atMs, offsetMin: offset),
            askedHere: true, dirty: true)
          try store.recordEditUsage(db, events: [.askShown], atMs: atMs, consent: usage)
        }
        return result
      }
    }
  }

  /// Rechecks the displayed question before granting the sheet its question origin.
  package func openFeelingQuestion(
    _ context: RecordFeelingQuestionContext, atMs: Int64, usage: RecordEditUsageConsent? = nil,
    canOpen: @MainActor @Sendable () -> Bool = { true }
  ) async throws -> RecordFeelingQuestionOpening? {
    guard await canOpen() else { return nil }
    try Task.checkCancellation()
    return try access { store in
      try store.writeWithEditUsage(usage) { db, usage in
        try store.expireMealQuestions(db, atMs: atMs)
        let (result, _) = try store.resolveFeelingQuestion(db, context, atMs: atMs)
        guard result.display == .continue, let meal = result.mealId,
          let mealID = UUID(uuidString: meal), let question = try store.mealQuestion(db, meal: meal)
        else { return nil }
        try store.endMealQuestion(
          db, question, end: .init(endedAtMs: max(atMs, question.state.askedAtMs), reason: .opened))
        try store.recordEditUsage(db, events: [.askOpened], atMs: atMs, consent: usage)
        return .init(
          mealID: mealID, itemID: result.itemId.flatMap(UUID.init(uuidString:)),
          ticket: store.ticket)
      }
    }
  }
}

extension RecordStore {
  func mealQuestion(_ db: Database, meal: String) throws -> StoredMealQuestion? {
    try Row.fetchOne(
      db, sql: "SELECT * FROM meal_questions WHERE account_id = ? AND meal_id = ?",
      arguments: [owner, meal]
    ).map(StoredMealQuestion.init)
  }

  fileprivate func unendedMealQuestions(_ db: Database) throws -> [StoredMealQuestion] {
    try Row.fetchAll(
      db,
      sql:
        "SELECT * FROM meal_questions WHERE account_id = ? AND asked_here = 1 AND ended_at IS NULL",
      arguments: [owner]
    ).map(StoredMealQuestion.init)
  }

  func saveMealQuestion(
    _ db: Database, meal: String, state: MealQuestionState, askedHere: Bool, dirty: Bool
  ) throws {
    try db.execute(
      sql: """
        INSERT INTO meal_questions
          (account_id, meal_id, asked_at, offset_min, ended_at, reason, asked_here, dirty)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id, meal_id) DO UPDATE SET asked_at = excluded.asked_at,
          offset_min = excluded.offset_min, ended_at = excluded.ended_at, reason = excluded.reason,
          dirty = excluded.dirty
        """,
      arguments: [
        owner, meal, state.askedAtMs, state.offsetMin, state.end?.endedAtMs,
        state.end?.reason.rawValue, askedHere, dirty,
      ])
  }

  fileprivate func endMealQuestion(
    _ db: Database, _ question: StoredMealQuestion, end: MealQuestionEnd
  )
    throws
  {
    let new = MealQuestionState(
      askedAtMs: question.state.askedAtMs, offsetMin: question.state.offsetMin, end: end)
    if let merged = mergeMealQuestion(question.state, new), merged != question.state {
      try saveMealQuestion(
        db, meal: question.meal, state: merged, askedHere: question.askedHere, dirty: true)
    }
  }

  func expireMealQuestions(_ db: Database, atMs: Int64) throws {
    for question in try unendedMealQuestions(db) {
      if let dayEnd = feelingQuestionDayEnd(question.input), dayEnd <= atMs {
        try endMealQuestion(db, question, end: .init(endedAtMs: dayEnd, reason: .dayChanged))
      }
    }
  }

  func hasExpiredMealQuestions(_ db: Database, atMs: Int64) throws -> Bool {
    try unendedMealQuestions(db).contains {
      feelingQuestionDayEnd($0.input).map { $0 <= atMs } ?? false
    }
  }

  func answerMealQuestion(
    _ db: Database, item: String, answeredAt: Int64, local: Bool
  ) throws {
    guard let meal = try liveItemMeal(db, item: item),
      let question = try mealQuestion(db, meal: meal)
    else { return }
    if local, question.state.end?.reason == .opened { return }
    let answer = max(answeredAt, question.state.askedAtMs)
    let end: MealQuestionEnd
    if question.askedHere, let dayEnd = feelingQuestionDayEnd(question.input), dayEnd < answer {
      end = .init(endedAtMs: dayEnd, reason: .dayChanged)
    } else {
      end = .init(endedAtMs: answer, reason: .answered)
    }
    try endMealQuestion(db, question, end: end)
  }

  /// Claims the first local answer even if consent is absent or the photo press is later undone.
  func claimMealQuestionAnswer(
    _ db: Database, meal: String, atMs: Int64, fromOpenedQuestion: Bool
  ) throws -> Bool {
    guard let question = try mealQuestion(db, meal: meal), question.askedHere,
      !question.answeredHere
    else { return false }
    let stillAsking =
      question.state.end == nil
      && (feelingQuestionDayEnd(question.input).map { atMs < $0 } ?? false)
    guard stillAsking || fromOpenedQuestion else { return false }
    try db.execute(
      sql: "UPDATE meal_questions SET answered_here = 1 WHERE account_id = ? AND meal_id = ?",
      arguments: [owner, meal])
    return true
  }

  fileprivate func resolveFeelingQuestion(
    _ db: Database, _ context: RecordFeelingQuestionContext, atMs: Int64
  ) throws -> (FeelingQuestionResult, String?) {
    let bandMeal = try latestMealKey(db, through: .max)
    let current = try currentBandMeal(
      db, displayed: bandMeal, nowMs: atMs, offset: context.offsetMinutes)
    let band: FeelingQuestionInput.Band =
      bandMeal == nil ? .empty : (current == nil ? .previous : .current)
    let candidate = context.candidateMealID?.recordKey
    let meal = bandMeal == candidate ? bandMeal : nil
    let items = try meal.map { try recordItems(db, meal: $0) } ?? []
    let question = try meal.flatMap { try mealQuestion(db, meal: $0) }
    let rated =
      try meal.flatMap { meal in
        try items.last.map { try ratedQuestionNames(db, meal: meal, before: $0.atMs) }
      } ?? []
    let nextDay = context.offsetMinutes.flatMap { offset in
      (-840...840).contains(offset)
        ? feelingQuestionDayEnd(.init(mealId: "", askedAtMs: atMs, offsetMin: offset)) : nil
    }
    let refreshAt = items.first.map { $0.atMs + 10_800_001 }
    let result = feelingQuestion(
      .init(
        nowMs: atMs, candidateMealId: candidate, band: band, mealId: bandMeal,
        canShow: context.canShow && nextDay != nil,
        items: items.map {
          .init(id: $0.id.recordKey, atMs: $0.atMs, name: $0.name, answer: $0.feelingAnswer)
        },
        ratedNames: rated, question: question?.input, startedHere: question?.askedHere == true,
        nextDayAtMs: nextDay ?? atMs, refreshAtMs: refreshAt))
    return (result, bandMeal)
  }

  private func ratedQuestionNames(_ db: Database, meal: String, before: Int64) throws -> [String] {
    try String.fetchAll(
      db,
      sql: """
        WITH wanted AS (
          SELECT e.value FROM memberships m JOIN item_edits e USING (account_id, item_id)
          WHERE m.account_id = ? AND m.meal_id = ? AND e.field = 'name' AND e.value IS NOT NULL
        )
        SELECT DISTINCT edit_name.value
        FROM memberships m JOIN items i USING (account_id, item_id)
        \(Self.itemEditJoins)
        WHERE i.account_id = ? AND m.meal_id <> ? AND i.at < ?
          AND edit_feeling.value IN ('love', 'like', 'okay', 'notForMe')
          AND edit_name.value IN (SELECT value FROM wanted)
          AND NOT EXISTS (
            SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id
          )
        """, arguments: [owner, meal, owner, meal, before])
  }
}
