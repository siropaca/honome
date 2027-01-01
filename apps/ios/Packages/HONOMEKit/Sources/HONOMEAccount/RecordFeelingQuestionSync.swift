import Foundation
import HONOMEAPI
import HONOMEDomain
import HONOMEStore

struct RecordQuestionLookup {
  let epoch: String
  let mealIDs: [String]
  let foreground: UInt64
  var checked: Set<String> = []

  func matches(epoch: String, meals: [String], foreground: UInt64) -> Bool {
    self.epoch == epoch && mealIDs == meals && self.foreground == foreground
  }
}

struct RecordQuestionWait {
  let until: Int64
  let window: Int64
  let serverDirected: Bool
}

extension RecordSync {
  /// Delivers the local decision immediately and observes any changes from reconciliation.
  public func observeFeelingQuestion(_ context: RecordFeelingQuestionContext) async throws
    -> AsyncThrowingStream<FeelingQuestionResult, Error>
  {
    let isCurrent = registerQuestionForeground(context)
    let clock = self.clock
    let values = try await storage.observeFeelingQuestion(
      isCurrent ? context : context.withVisibility(false)
    ) {
      Int64((clock.now().timeIntervalSince1970 * 1000).rounded())
    }
    if isCurrent { startScreenQuestionExchange(context) }
    return values
  }

  /// Gives reconciliation a brief chance only before the first display of a question.
  public func showFeelingQuestion(
    _ context: RecordFeelingQuestionContext, canShow: @MainActor @Sendable () -> Bool = { true }
  ) async -> FeelingQuestionResult? {
    guard registerQuestionForeground(context) else { return nil }
    let local = try? await storage.feelingQuestionDecision(context, atMs: nowMs)
    if local?.display == .start {
      startScreenQuestionExchange(context)
      let deadline = ContinuousClock.now + .milliseconds(1_200)
      while questionFlight != nil && ContinuousClock.now < deadline {
        do { try await Task.sleep(for: .milliseconds(25)) } catch { return nil }
      }
    }
    let consent = await usage?.editUsageConsent()
    guard context.foregroundID == questionForegroundID,
      let decision = try? await storage.showFeelingQuestion(
        context, atMs: nowMs, usage: consent, canShow: canShow)
    else { return nil }
    if decision.display == .start {
      startScreenQuestionExchange(context)
    }
    return decision
  }

  /// A stale decision opens the ordinary sheet without a question origin.
  public func openFeelingQuestion(
    _ context: RecordFeelingQuestionContext, canOpen: @MainActor @Sendable () -> Bool = { true }
  ) async -> RecordFeelingQuestionOpening? {
    guard registerQuestionForeground(context) else { return nil }
    let consent = await usage?.editUsageConsent()
    guard context.foregroundID == questionForegroundID,
      let opening = try? await storage.openFeelingQuestion(
        context, atMs: nowMs, usage: consent, canOpen: canOpen)
    else { return nil }
    startScreenQuestionExchange(context)
    return opening
  }

  public func completeItemEdit(
    _ payload: RecordEditDraftPayload, expectedRevision: Int64, unnamedLabel: String, atMs: Int64,
    offsetMinutes: Int, question: RecordFeelingQuestionOpening?
  ) async throws -> RecordEditCompletion {
    let consent = await usage?.editUsageConsent()
    let result = try await storage.completeItemEdit(
      payload, expectedRevision: expectedRevision, unnamedLabel: unnamedLabel, atMs: atMs,
      offsetMinutes: offsetMinutes, usage: consent, question: question)
    if result == .saved { wake(.committed) }
    return result
  }

  public func beginUnderPhotoFeeling(
    itemID: UUID, surface: RecordFeelingSurface = .underPhoto,
    question: RecordFeelingQuestionOpening?
  ) async throws -> RecordUnderPhotoFeelingRound {
    try await storage.beginUnderPhotoFeeling(itemID: itemID, surface: surface, question: question)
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

  private func registerQuestionForeground(_ context: RecordFeelingQuestionContext) -> Bool {
    if let current = questionForegroundID, context.foregroundID <= current {
      return context.foregroundID == current
    }
    questionForegroundID = context.foregroundID
    if !foreground { questionContextBeforeResume = true }
    advanceQuestionForeground()
    return true
  }

  func advanceQuestionForeground() {
    questionForegroundCycle &+= 1
    releaseQuestionRetry()
    cancelQuestionExchange()
  }

  func releaseQuestionRetry() {
    if questionWait?.serverDirected != true {
      questionWait = nil
      questionFailures = .init()
    }
  }

  /// Wall clock changes cannot extend a wait beyond its original duration.
  func questionRetryDeadline() -> Int64? {
    guard let wait = questionWait else { return nil }
    let until = min(wait.until, nowMs + wait.window)
    questionWait = .init(until: until, window: wait.window, serverDirected: wait.serverDirected)
    return until > nowMs ? until : nil
  }

  private func startScreenQuestionExchange(_ context: RecordFeelingQuestionContext) {
    if sessionObserver == nil ? context.online : online { startQuestionExchange() }
  }

  /// The record pass never waits for the independent question request.
  func startQuestionExchange() {
    guard !stopped, questionResetEpoch == nil, questionRetryDeadline() == nil,
      let questionRemote = remote as? any RecordQuestionAPI
    else { return }
    if questionFlight != nil {
      questionNeedsAnotherBatch = true
      return
    }
    let id = UUID()
    questionFlightID = id
    questionFlight = Task { [weak self] in
      await self?.exchangeFeelingQuestions(questionRemote, id: id)
    }
  }

  func cancelQuestionExchange() {
    questionFlight?.cancel()
    questionFlight = nil
    questionFlightID = nil
    questionNeedsAnotherBatch = false
  }

  private func exchangeFeelingQuestions(_ questionRemote: any RecordQuestionAPI, id: UUID) async {
    defer {
      if questionFlightID == id {
        questionFlight = nil
        questionFlightID = nil
      }
    }
    while !Task.isCancelled, questionFlightID == id, questionResetEpoch == nil {
      questionNeedsAnotherBatch = false
      do {
        let more = try await exchangeQuestionBatch(questionRemote, id: id)
        guard more || questionNeedsAnotherBatch else { return }
      } catch {
        guard !Task.isCancelled, questionFlightID == id else { return }
        if let failure = error as? HTTPFailure {
          if failure.problem?.code == .ownerMismatch {
            stop()
            return
          }
        }
        if let failure = error as? RecordStoreError,
          failure == .wrongSession || failure == .databaseQuarantined
        {
          stop()
          return
        }
        guard !(error is AccountOperationError) else { return }
        let wait = RecordSyncRetry.schedule(
          attempt: questionFailures.advance(error), error: error, now: clock.now(), jitter: 0)
        let window = syncInterval(wait.seconds)
        questionWait = .init(
          until: nowMs + window, window: window, serverDirected: wait.serverDirected)
        return
      }
    }
  }

  private func exchangeQuestionBatch(_ questionRemote: any RecordQuestionAPI, id: UUID) async throws
    -> Bool
  {
    guard let epoch = try await storage.syncPosition().epoch else { return false }
    let meals = try await storage.feelingQuestionBandMealIDs()
    var lookup = RecordQuestionLookup(
      epoch: epoch, mealIDs: meals, foreground: questionForegroundCycle)
    if let previous = lastQuestionLookup,
      previous.matches(epoch: epoch, meals: meals, foreground: lookup.foreground)
    {
      lookup.checked = previous.checked
    }
    let needsLookup = lookup.checked.count < meals.count
    guard
      let request = try await storage.prepareFeelingQuestionSync(
        epoch: epoch, bandMealID: meals.first.flatMap(UUID.init(uuidString:)),
        lookupBand: needsLookup, atMs: nowMs, checkedMealIDs: lookup.checked)
    else { return false }
    let reply: RecordsQuestionsResponse
    do {
      reply = try await authorized(tracksActivity: false) { token in
        try await questionRemote.exchangeRecordQuestions(request, accessToken: token)
      }
    } catch let failure as HTTPFailure where failure.syncReset != nil {
      if !Task.isCancelled, let reset = failure.syncReset, questionFlightID == id {
        questionResetEpoch = (epoch, reset.epoch)
        wake(.committed)
      }
      return false
    }
    guard questionFlightID == id else { return false }
    let acknowledged = try await storage.acceptFeelingQuestionSync(
      reply, request: request, atMs: nowMs)
    guard questionFlightID == id else { return false }
    lookup.checked.formUnion(Set(request.meals.map(\.mealId)).intersection(meals))
    lastQuestionLookup = lookup
    questionWait = nil
    questionFailures = .init()
    return lookup.checked.count < meals.count
      || (request.meals.count == RecordsQuestionsRequest.mealLimit
        && (needsLookup || acknowledged > 0))
  }
}
