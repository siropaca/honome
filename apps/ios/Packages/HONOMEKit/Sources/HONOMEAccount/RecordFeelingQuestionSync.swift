import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

struct RecordQuestionLookup: Equatable {
  let epoch: String
  let mealID: UUID?
  let foreground: UInt64
}

extension RecordSync {
  /// Pass the previous meal captured at foreground entry and keep the context for display and opening.
  public func observeFeelingQuestion(_ context: RecordFeelingQuestionContext) async throws
    -> AsyncThrowingStream<FeelingQuestionResult, Error>
  {
    if online, context.canShow, context.candidateMealID != nil {
      try? await synchronizeFeelingQuestions()
    }
    let clock = self.clock
    return try await storage.observeFeelingQuestion(context) {
      Int64((clock.now().timeIntervalSince1970 * 1000).rounded())
    }
  }

  /// A failed start leaves the ordinary band visible.
  public func showFeelingQuestion(_ context: RecordFeelingQuestionContext) async
    -> FeelingQuestionResult?
  {
    if online { try? await synchronizeFeelingQuestions() }
    let consent = await usage?.editUsageConsent()
    guard
      let decision = try? await storage.showFeelingQuestion(context, atMs: nowMs, usage: consent)
    else { return nil }
    if decision.display == .start { wake(.committed) }
    return decision
  }

  /// A stale decision opens the ordinary sheet without a question origin.
  public func openFeelingQuestion(
    _ context: RecordFeelingQuestionContext
  ) async -> RecordFeelingQuestionOpening? {
    let consent = await usage?.editUsageConsent()
    guard let opening = try? await storage.openFeelingQuestion(context, atMs: nowMs, usage: consent)
    else { return nil }
    wake(.committed)
    return opening
  }

  /// Preserves usage consent at the first successful press, even if the round is later undone.
  public func saveUnderPhotoFeelingAnswer(
    _ answer: FeelingAnswer?, in round: RecordUnderPhotoFeelingRound, atMs: Int64,
    offsetMinutes: Int
  ) async throws {
    let consent = await usage?.editUsageConsent()
    try await storage.saveUnderPhotoFeelingAnswer(
      answer, in: round, atMs: atMs, offsetMinutes: offsetMinutes, usage: consent)
  }

  /// Shares the exchange between screen preparation and the regular session pass.
  func synchronizeFeelingQuestions() async throws {
    guard !stopped, let questionRemote = remote as? any RecordQuestionAPI else { return }
    if let questionFlight { return try await questionFlight.value }
    let flight = Task<Void, any Error> { [weak self] in
      guard let self else { return }
      try await self.exchangeFeelingQuestions(questionRemote)
    }
    questionFlight = flight
    defer { questionFlight = nil }
    try await flight.value
  }

  private func exchangeFeelingQuestions(_ questionRemote: any RecordQuestionAPI) async throws {
    guard questionWaitUntil.map({ nowMs >= $0 }) != false,
      readWaitUntil.map({ nowMs >= $0 }) != false,
      let epoch = try await storage.syncPosition().epoch
    else { return }
    let band = try await storage.feelingQuestionBandMealID()
    let lookup = RecordQuestionLookup(
      epoch: epoch, mealID: band, foreground: questionForegroundCycle)
    guard
      let request = try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: band, lookupBand: lastQuestionLookup != lookup, atMs: nowMs)
    else { return }
    do {
      let reply = try await authorized { token in
        try await questionRemote.exchangeRecordQuestions(request, accessToken: token)
      }
      let acknowledged = try await storage.acceptFeelingQuestionSync(
        reply, request: request, atMs: nowMs)
      lastQuestionLookup = lookup
      questionWaitUntil = nil
      questionFailures = .init()
      if request.meals.count == RecordsQuestionsRequest.mealLimit, acknowledged > 0 {
        wake(.committed)
      }
    } catch {
      try propagateSyncStop(error)
      let wait = RecordSyncRetry.schedule(
        attempt: questionFailures.advance(error), error: error, now: clock.now(), jitter: 0)
      questionWaitUntil = syncDeadline(after: wait.seconds)
    }
  }
}
