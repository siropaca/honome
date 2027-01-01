import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite struct RecordFeelingQuestionTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()

  @Test func coverageBeforeWritingLeavesTheQuestionAvailable() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let at = fixtureTime + 14_400_000
    let context = RecordFeelingQuestionContext(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 0)
    #expect(try await storage.showFeelingQuestion(context, atMs: at, canShow: { false }) == nil)
    #expect(try await storage.feelingQuestionDecision(context, atMs: at).display == .start)
    #expect(try await storage.showFeelingQuestion(context, atMs: at)?.display == .start)
    #expect(try await storage.openFeelingQuestion(context, atMs: at, canOpen: { false }) == nil)
    #expect(try await storage.feelingQuestionDecision(context, atMs: at).display == .continue)
    let opening = try #require(try await storage.openFeelingQuestion(context, atMs: at))
    #expect(opening.mealID == saved.mealID)
    #expect(opening.itemID == capture.itemID)
    #expect(try await storage.openFeelingQuestion(context, atMs: at) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func observationOnlyProposesAStartAndStopsAtFiveEvenOffBand() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let at = fixtureTime + 14_400_000
    let context = RecordFeelingQuestionContext(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 0)
    let values = try await storage.observeFeelingQuestion(context, nowMs: { at })
    var sequence = values.makeAsyncIterator()
    #expect(try await sequence.next()?.display == .start)
    #expect(
      try await storage.read { db, owner in
        try Int.fetchOne(
          db, sql: "SELECT count(*) FROM meal_questions WHERE account_id = ?",
          arguments: [owner])
      } == 0)
    #expect(try await storage.showFeelingQuestion(context, atMs: at)?.display == .start)
    #expect(try await sequence.next()?.display == .continue)
    _ = try await take(storage, cap(at + 1))
    #expect(try await sequence.next()?.display == FeelingQuestionResult.Display.none)
    let cutoff = try #require(
      feelingQuestionDayEnd(
        .init(mealId: saved.mealID.recordKey, askedAtMs: at, offsetMin: 0)))
    _ = try await storage.readFeelingQuestion(context, atMs: cutoff + 1)
    let end = try await storage.access { store in
      try store.read { db, _ in
        try store.mealQuestion(db, meal: saved.mealID.recordKey)?.state.end
      }
    }
    #expect(end == .init(endedAtMs: cutoff, reason: .dayChanged))
  }

  @Test(arguments: [true, false])
  func countsEachQuestionActionOnceAndUsesTheOpenedSurfaces(consentGranted: Bool) async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1000)
    let saved = try await take(storage, first)
    let joined = try await take(storage, second)
    #expect(joined.mealID == saved.mealID)
    let at = fixtureTime + 14_400_000
    try await storage.updateUsageConsent(
      recorder: "fixture-recorder", revision: 1, granted: consentGranted, discard: false)
    let consent = RecordEditUsageConsent(
      recorder: "fixture-recorder", revision: 1, wall: at, uptimeMs: nil)
    let context = RecordFeelingQuestionContext(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 0)
    #expect(
      try await storage.showFeelingQuestion(context, atMs: at, usage: consent)?.display == .start)
    #expect(
      try await storage.showFeelingQuestion(context, atMs: at, usage: consent)?.display == .continue
    )
    let opened = try #require(
      try await storage.openFeelingQuestion(context, atMs: at + 1, usage: consent))
    #expect(opened.itemID == nil)
    #expect(try await storage.openFeelingQuestion(context, atMs: at + 1, usage: consent) == nil)

    let round = try await storage.beginUnderPhotoFeeling(itemID: first.itemID, question: opened)
    try await storage.saveUnderPhotoFeelingAnswer(
      .declined, in: round, atMs: at + 2, offsetMinutes: 0, usage: consent)
    await storage.finishUnderPhotoFeeling(round, usage: consent)
    var card = RecordEditDraftPayload(start: try await storage.itemEditContext(second.itemID))
    card.setFeelingAnswer(.declined, answeredAt: at - 1)
    let revision = try await storage.updateItemEditDraft(card, expectedRevision: 0, updatedAt: at)
    #expect(try await storage.itemEditDraft(second.itemID)?.payload.feelingAnswer == .declined)
    _ = try await storage.completeItemEdit(
      card, expectedRevision: revision, unnamedLabel: "fixture", atMs: at + 3, offsetMinutes: 0,
      usage: consent, question: opened)
    let events = try await storage.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT name || coalesce(':' || detail, '') FROM usage_events
          WHERE account_id = ? AND answer IS NULL ORDER BY rowid
          """, arguments: [owner])
    }
    #expect(
      events
        == (consentGranted
          ? [
            "askShown", "askOpened", "askAnswered", "feelingSet:askedPhoto", "feelingSet:askedCard",
          ] : []))
    let end = try await storage.access { store in
      try store.read { db, _ in
        try store.mealQuestion(db, meal: saved.mealID.recordKey)?.state.end
      }
    }
    #expect(end == .init(endedAtMs: at + 1, reason: .opened))
  }

  @Test(arguments: [false, true])
  func questionAnswersFollowTheDisplayedMeal(merge: Bool) async throws {
    let storage = try openStorage()
    let first = try cap()
    let second = try cap(fixtureTime + 1_000)
    let third = try cap(fixtureTime + 2_000)
    let original = try await take(storage, first).mealID
    let later = try await take(storage, second, merge ? .init(mode: .new) : .init()).mealID
    _ = try await take(storage, third)
    let source = try #require(try await storage.mealSnapshot(id: original))
    let action: RecordArrangementAction
    if merge {
      let other = try #require(try await storage.mealSnapshot(id: later))
      action = .merge(with: .init(other), selectedPlace: nil)
    } else {
      action = .split(selected: [second.itemID, third.itemID])
    }
    let result = try await storage.commitArrangement(
      from: .init(source), action: action, atMs: fixtureTime + 3_000)
    guard case .saved(let arranged) = result else {
      Issue.record("Expected a saved arrangement")
      return
    }

    let at = fixtureTime + 14_400_000
    let context = RecordFeelingQuestionContext(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 0)
    _ = try #require(try await storage.showFeelingQuestion(context, atMs: at))
    let question = try #require(try await storage.openFeelingQuestion(context, atMs: at + 1))
    #expect(question.mealID == arranged.mealID)
    let round = try await storage.beginUnderPhotoFeeling(itemID: second.itemID, question: question)
    try await storage.saveUnderPhotoFeelingAnswer(.like, in: round, atMs: at + 2, offsetMinutes: 0)
    await storage.finishUnderPhotoFeeling(round)

    var card = RecordEditDraftPayload(start: try await storage.itemEditContext(third.itemID))
    card.setFeelingAnswer(.like, answeredAt: at + 3)
    let unnamed = "fixture"  // check-literals: allow test input
    _ = try await storage.completeItemEdit(
      card, expectedRevision: 0, unnamedLabel: unnamed, atMs: at + 3, offsetMinutes: 0,
      question: question)
    let surfaces = try await storage.read { db, owner in
      try String.fetchAll(
        db,
        sql: """
          SELECT json_extract(CAST(body AS TEXT), '$.feeling.surface')
          FROM outbox WHERE account_id = ? AND kind = 'edit' ORDER BY rowid
          """, arguments: [owner])
    }
    #expect(surfaces == ["askedPhoto", "askedCard"])
  }

  @Test func replyForAnEarlierSnapshotDoesNotAcknowledgeAConcurrentEnd() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let at = fixtureTime + 14_400_000
    let context = RecordFeelingQuestionContext(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 0)
    let epoch = UUID().recordKey
    try await storage.resetSync(epoch: epoch)
    _ = try await storage.showFeelingQuestion(context, atMs: at)
    let first = try #require(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: saved.mealID, lookupBand: false, atMs: at))
    _ = try #require(try await storage.openFeelingQuestion(context, atMs: at + 1))
    let earlier = RecordsQuestionsResponseMealsItemState(
      askedAt: recordDate(at - 200), offsetMin: -60, endedAt: nil, reason: nil)
    try await storage.acceptFeelingQuestionSync(
      .init(
        owner: first.owner, epoch: epoch,
        meals: [.init(mealId: saved.mealID.recordKey, state: earlier)]),
      request: first, atMs: at + 1)
    let retry = try #require(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: saved.mealID, lookupBand: false, atMs: at + 1))
    let sent = try #require(retry.meals.first?.state)
    #expect(sent.askedAt == earlier.askedAt)
    #expect(sent.offsetMin == earlier.offsetMin)
    #expect(sent.endedAt == recordDate(at + 1))
    #expect(sent.reason == .opened)
    let current = RecordsQuestionsResponseMealsItemState(
      askedAt: sent.askedAt, offsetMin: sent.offsetMin, endedAt: sent.endedAt, reason: .opened)
    let reply = RecordsQuestionsResponse(
      owner: retry.owner, epoch: epoch,
      meals: [.init(mealId: saved.mealID.recordKey, state: current)])
    try await storage.acceptFeelingQuestionSync(reply, request: retry, atMs: at + 1)
    #expect(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: saved.mealID, lookupBand: false, atMs: at + 1) == nil)
    let newerEpoch = UUID().recordKey
    try await storage.resetSync(epoch: newerEpoch)
    try await storage.acceptFeelingQuestionSync(reply, request: retry, atMs: at + 1)
    #expect(
      try await storage.prepareFeelingQuestionSync(
        epoch: newerEpoch, bandMealID: nil, lookupBand: false, atMs: at + 1)?.meals.first?.state
        == sent)
  }

  @Test func matchingRatedNameAndQuestionFromAnotherDeviceBothSuppressTheBand() async throws {
    let storage = try openStorage()
    let earlier = try cap()
    let later = try cap(fixtureTime + 14_400_000)
    _ = try await take(storage, earlier)
    let saved = try await take(storage, later)
    let at = later.atMs + 14_400_000
    for capture in [earlier, later] {
      var card = RecordEditDraftPayload(start: try await storage.itemEditContext(capture.itemID))
      card.name = "  fixture  "
      if capture.itemID == earlier.itemID { card.setFeelingAnswer(.like, answeredAt: fixtureTime) }
      _ = try await storage.completeItemEdit(
        card, expectedRevision: 0, unnamedLabel: "fixture unnamed", atMs: capture.atMs,
        offsetMinutes: 0)
    }
    let context = RecordFeelingQuestionContext(
      foreground: try await storage.recordSnapshot(req(at)), foregroundID: 1, online: false,
      canShow: true, offsetMinutes: 0)
    #expect(try await storage.showFeelingQuestion(context, atMs: at) == nil)
    var card = RecordEditDraftPayload(start: try await storage.itemEditContext(earlier.itemID))
    card.setFeelingAnswer(.declined, answeredAt: at)
    let revision = try await storage.itemEditDraftRevision(earlier.itemID)
    _ = try await storage.completeItemEdit(
      card, expectedRevision: revision, unnamedLabel: "fixture unnamed", atMs: at, offsetMinutes: 0)
    #expect(try await storage.readFeelingQuestion(context, atMs: at).result.display == .start)

    let epoch = UUID().recordKey
    try await storage.resetSync(epoch: epoch)
    let lookup = try #require(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: saved.mealID, lookupBand: true, atMs: at))
    #expect(lookup.meals.first?.state == nil)
    try await storage.acceptFeelingQuestionSync(
      .init(
        owner: lookup.owner, epoch: epoch,
        meals: [
          .init(
            mealId: saved.mealID.recordKey,
            state: .init(
              askedAt: recordDate(at - 1), offsetMin: 0, endedAt: nil, reason: nil))
        ]), request: lookup, atMs: at)
    #expect(try await storage.showFeelingQuestion(context, atMs: at) == nil)
    #expect(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: nil, lookupBand: false, atMs: at) == nil)
    let tomorrow = at + 86_400_000
    _ = try await storage.readFeelingQuestion(context, atMs: tomorrow)
    let remoteEnd = try await storage.read { db, owner in
      try Int64.fetchOne(
        db, sql: "SELECT ended_at FROM meal_questions WHERE account_id = ?",
        arguments: [owner])
    }
    #expect(remoteEnd == nil)
    #expect(
      try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: nil, lookupBand: false, atMs: tomorrow) == nil)
  }

  @Test func newEpochMarksOnlyTheCurrentAccountsQuestionsDirty() async throws {
    let storage = try openStorage()
    let meal = try rid().recordKey
    try await storage.write { db, owner in
      for account in [owner, "other"] {
        try db.execute(
          sql: """
            INSERT INTO meal_questions (account_id, meal_id, asked_at, offset_min, asked_here, dirty)
            VALUES (?, ?, ?, 0, 1, 0)
            """, arguments: [account, meal, fixtureTime])
      }
    }
    try await storage.resetSync(epoch: UUID().recordKey)
    let dirty = try await storage.read { db, _ in
      try Int.fetchAll(db, sql: "SELECT dirty FROM meal_questions ORDER BY account_id")
    }
    #expect(dirty == [1, 0])
  }

  @Test func firstPhotoAnswerEndsQuestionEvenIfThePressIsUndone() async throws {
    let storage = try openStorage()
    let capture = try cap()
    let saved = try await take(storage, capture)
    let askedAt = fixtureTime + 14_400_000
    try await storage.write { db, owner in
      try db.execute(
        sql: """
          INSERT INTO meal_questions (account_id, meal_id, asked_at, offset_min, asked_here, dirty)
          VALUES (?, ?, ?, 0, 1, 0)
          """, arguments: [owner, saved.mealID.recordKey, askedAt])
    }
    let round = try await storage.beginUnderPhotoFeeling(itemID: capture.itemID)
    try await storage.saveUnderPhotoFeelingAnswer(
      .declined, in: round, atMs: askedAt - 1, offsetMinutes: 0)
    let item = try #require(
      try await storage.recordSnapshot(req(askedAt, sheet: saved.mealID)).sheet?.items.first)
    #expect(item.feelingAnswer == .declined)
    try await storage.saveUnderPhotoFeelingAnswer(
      nil, in: round, atMs: askedAt, offsetMinutes: 0)
    await storage.finishUnderPhotoFeeling(round)
    #expect(try await storage.itemEditContext(capture.itemID).fields.feeling.answer == nil)
    let result = try await storage.read { db, owner in
      let row = try #require(
        try Row.fetchOne(
          db, sql: "SELECT ended_at, reason, dirty FROM meal_questions WHERE account_id = ?",
          arguments: [owner]))
      return (row["ended_at"] as Int64?, row["reason"] as String?, row["dirty"] as Bool)
    }
    #expect(result.0 == askedAt)
    #expect(result.1 == "answered")
    #expect(result.2)
  }
}
