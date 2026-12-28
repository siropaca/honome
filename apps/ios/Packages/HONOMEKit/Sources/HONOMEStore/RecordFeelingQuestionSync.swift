import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain

extension RecordStorage {
  /// Builds a bounded exchange using the exact state that a reply may acknowledge.
  package func prepareFeelingQuestionSync(
    epoch: String, bandMealID: UUID?, lookupBand: Bool, atMs: Int64
  ) throws -> RecordsQuestionsRequest? {
    try access { store in
      let hasExpired = try store.read { db, _ in
        try store.hasExpiredMealQuestions(db, atMs: atMs)
      }
      if hasExpired {
        try store.write { db, _ in try store.expireMealQuestions(db, atMs: atMs) }
      }
      return try store.read { db, _ in
        guard try store.syncPosition(db).epoch == epoch else { return nil }
        var entries = try Row.fetchAll(
          db,
          sql: """
            SELECT * FROM meal_questions WHERE account_id = ? AND dirty = 1 ORDER BY meal_id LIMIT ?
            """, arguments: [store.owner, RecordsQuestionsRequest.mealLimit]
        ).map(StoredMealQuestion.init).map { question in
          RecordsQuestionsRequestMealsItem(
            mealId: question.meal, state: question.state.requestState)
        }
        if let meal = bandMealID?.recordKey, lookupBand || !entries.isEmpty,
          !entries.contains(where: { $0.mealId == meal })
        {
          let question = try store.mealQuestion(db, meal: meal)
          if entries.count == RecordsQuestionsRequest.mealLimit { entries.removeLast() }
          entries.append(
            .init(mealId: meal, state: question?.dirty == true ? question?.state.requestState : nil)
          )
        }
        guard !entries.isEmpty else { return nil }
        return .init(owner: store.owner, epoch: epoch, meals: entries)
      }
    }
  }

  /// Merges a full reply atomically and acknowledges only a snapshot that still matches.
  @discardableResult
  package func acceptFeelingQuestionSync(
    _ reply: RecordsQuestionsResponse, request: RecordsQuestionsRequest, atMs: Int64
  ) throws -> Int {
    try access { store in
      try store.write { db, _ in
        let mealIDs = Set(request.meals.map(\.mealId))
        guard request.owner == store.owner, reply.owner == request.owner,
          reply.epoch == request.epoch,
          mealIDs.count == request.meals.count, reply.meals.count == request.meals.count,
          Set(reply.meals.map(\.mealId)) == mealIDs
        else { throw RecordSyncError.invalidReply }
        guard try store.syncPosition(db).epoch == request.epoch else { return 0 }
        let sent = Dictionary(uniqueKeysWithValues: request.meals.map { ($0.mealId, $0.state) })
        var acknowledgedCount = 0
        for entry in reply.meals {
          let incoming = try entry.state.map { try $0.state() }
          let local = try store.mealQuestion(db, meal: entry.mealId)
          guard let merged = mergeMealQuestion(local?.state, incoming) else { continue }
          let acknowledged =
            local?.state.requestState == sent[entry.mealId, default: nil]
            && merged == incoming
          if local?.dirty == true, acknowledged { acknowledgedCount += 1 }
          let dirty = (local?.dirty == true && !acknowledged) || merged != incoming
          if local?.state != merged || local?.dirty != dirty {
            try store.saveMealQuestion(
              db, meal: entry.mealId, state: merged, askedHere: local?.askedHere ?? false,
              dirty: dirty)
          }
        }
        try store.expireMealQuestions(db, atMs: atMs)
        return acknowledgedCount
      }
    }
  }
}

extension MealQuestionState {
  fileprivate var requestState: RecordsQuestionsRequestMealsItemState {
    .init(
      askedAt: recordDate(askedAtMs), offsetMin: offsetMin,
      endedAt: end.map { recordDate($0.endedAtMs) },
      reason: end.map { RecordsQuestionsRequestMealsItemStateReason(rawValue: $0.reason.rawValue) })
  }
}

extension RecordsQuestionsResponseMealsItemState {
  fileprivate func state() throws -> MealQuestionState {
    guard (-840...840).contains(offsetMin), (endedAt == nil) == (reason == nil),
      SyncRecordBody.safeDate(askedAt), endedAt.map(SyncRecordBody.safeDate) != false,
      reason.map({ MealQuestionReason(rawValue: $0.rawValue) != nil }) ?? true
    else { throw RecordSyncError.invalidReply }
    let end = endedAt.flatMap { at in
      reason.flatMap { MealQuestionReason(rawValue: $0.rawValue) }.map {
        MealQuestionEnd(endedAtMs: recordMilliseconds(at), reason: $0)
      }
    }
    return .init(askedAtMs: recordMilliseconds(askedAt), offsetMin: offsetMin, end: end)
  }
}
