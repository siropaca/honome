#if os(macOS) && DEBUG
  import Foundation
  import GRDB
  import HONOMEAPI
  import HONOMEDomain
  import HONOMEStore
  import Testing

  @testable import HONOMEAccount

  extension RecordSyncLocalTests {
    @Test(.timeLimit(.minutes(1)))
    func heldQuestionDoesNotDelayTheBandOrARecordSave() async throws {
      let setup = try await questionFixture()
      defer { try? FileManager.default.removeItem(at: setup.root) }
      let (storage, sync, _, _) = setup.device
      let meal = try await saveQuestionFixtureMeal(storage, at: setup.now - 18_000_000)
      try await sync.settleFixtureUploads()
      let offline = try await questionContext(setup.device, at: setup.now, online: false)
      #expect(await sync.showFeelingQuestion(offline)?.display == .start)
      let online = try await questionContext(setup.device, at: setup.now, online: true, cycle: 2)
      let gate = ReplyGate<RecordsQuestionsResponse>()
      await setup.remote.inject(.waitForQuestion(gate))
      let visible = try await sync.observeFeelingQuestion(online)
      var reader = visible.makeAsyncIterator()
      #expect(try await reader.next()?.display == .continue)
      await gate.waitForRequest()
      let oldFlight = try #require(await sync.questionFlight)
      let hidden = try await sync.observeFeelingQuestion(online.withVisibility(false))
      var hiddenReader = hidden.makeAsyncIterator()
      #expect(try await hiddenReader.next()?.display == FeelingQuestionResult.Display.none)
      #expect(await sync.showFeelingQuestion(online)?.display == .continue)
      #expect(await setup.remote.questionExchanges == 1)
      #expect(online.candidateMealID == meal)

      await sync.start(online: true, localRecoveryComplete: true)
      _ = try await saveQuestionFixtureMeal(storage, at: setup.now - 1_000)
      await sync.wake(.saved)
      for _ in 0..<200 {
        if try await storage.syncStatus().unsentCount == 0 { break }
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(try await storage.syncStatus().unsentCount == 0)
      #expect(!oldFlight.isCancelled)
      await sync.cancelTransfers([UUID()])
      #expect(oldFlight.isCancelled)
      await gate.reply(.failure(CancellationError()))
      await oldFlight.value
      await sync.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func firstDisplayWaitsBrieflyThenStartsAndExpiryCancelsTheRequest() async throws {
      let setup = try await questionFixture()
      defer { try? FileManager.default.removeItem(at: setup.root) }
      let (storage, sync, _, _) = setup.device
      _ = try await saveQuestionFixtureMeal(storage, at: setup.now - 18_000_000)
      try await sync.settleFixtureUploads()
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionExchanges == 1)
      let previous = try await questionContext(setup.device, at: setup.now, online: true)
      let gate = ReplyGate<RecordsQuestionsResponse>()
      await setup.remote.inject(.waitForQuestion(gate))
      let values = try await sync.observeFeelingQuestion(previous)
      var reader = values.makeAsyncIterator()
      #expect(try await reader.next()?.display == .start)
      await gate.waitForRequest()
      #expect(await setup.remote.questionExchanges == 2)
      let flight = try #require(await sync.questionFlight)
      let began = ContinuousClock.now
      #expect(await sync.showFeelingQuestion(previous)?.display == .start)
      let time = began.duration(to: .now)
      #expect(time >= .milliseconds(1_000))
      #expect(time < .seconds(3))
      await sync.expireQuestionFixturePass()
      #expect(flight.isCancelled)
      await gate.reply(.failure(CancellationError()))
      await flight.value
      await sync.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func questionRetryReleasesOnReconnectAndForegroundAndBoundsClockRollback() async throws {
      let setup = try await questionFixture()
      defer { try? FileManager.default.removeItem(at: setup.root) }
      let (storage, sync, _, _) = setup.device
      let meal = try await saveQuestionFixtureMeal(storage, at: setup.now - 18_000_000)
      try await sync.settleFixtureUploads()
      for delay in [61.0, 301, 0] {
        await setup.remote.inject(.questionFailure(.init(status: 400)))
        await exchangeQuestions(sync)
        setup.clock.advance(delay)
      }
      let rejected = await sync.nowMs
      #expect(await sync.questionRetryDeadline() == rejected + 900_000)
      await sync.setOnline(true)
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionExchanges == 4)
      #expect(await sync.questionRetryDeadline() == nil)
      await sync.setOnline(false)

      let at = await sync.nowMs
      let context = try await questionContext(setup.device, at: at, online: false)
      #expect(context.candidateMealID == meal)
      #expect(await sync.showFeelingQuestion(context)?.display == .start)
      await setup.remote.inject(.questionFailure(.init(status: 400)))
      await exchangeQuestions(sync)
      #expect(await sync.questionRetryDeadline() != nil)
      await sync.setForeground(true)
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionExchanges == 6)
      #expect(await sync.questionRetryDeadline() == nil)
      await sync.setForeground(false)

      let newCycle = try await questionContext(setup.device, at: at, online: false, cycle: 2)
      let opening = try #require(await sync.openFeelingQuestion(newCycle))
      #expect(opening.mealID == meal)
      await setup.remote.inject(.questionFailure(.init(status: 429, retryAfter: "120")))
      await exchangeQuestions(sync)
      setup.clock.advance(-86_400)
      let rewound = await sync.nowMs
      #expect(await sync.questionRetryDeadline() == rewound + 120_000)
      await sync.setOnline(true)
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionExchanges == 7)
      await sync.setOnline(false)
      await sync.setForeground(true)
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionExchanges == 7)
      #expect(await sync.questionRetryDeadline() == rewound + 120_000)
      setup.clock.advance(121)
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionExchanges == 8)
      #expect(await sync.questionRetryDeadline() == nil)
      await sync.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func questionBatchesDrainAndUseTheAccountRefreshAndRecordReset() async throws {
      let setup = try await questionFixture()
      defer { try? FileManager.default.removeItem(at: setup.root) }
      let (storage, sync, _, _) = setup.device
      try await sync.synchronize()
      let epoch = try #require(try await storage.syncPosition().epoch)
      let meals = try (0..<33).map { _ in try id(setup.now).uuidString.lowercased() }
      try await storage.write { db, owner in
        for meal in meals {
          try db.execute(
            sql: """
              INSERT INTO meal_questions (account_id, meal_id, asked_at, offset_min, asked_here, dirty)
              VALUES (?, ?, ?, 0, 1, 1)
              """, arguments: [owner, meal, setup.now])
        }
      }
      await setup.remote.inject(.expiredQuestionAccess)
      await exchangeQuestions(sync)
      #expect(await setup.remote.questionBatchSizes == [32, 32, 1])
      #expect(
        try await storage.prepareFeelingQuestionSync(
          epoch: epoch, bandMealID: nil, lookupBand: false, atMs: setup.now) == nil)

      let proposed = UUID().uuidString.lowercased()
      try await storage.write { db, owner in
        try db.execute(
          sql: "UPDATE meal_questions SET dirty = 1 WHERE account_id = ? AND meal_id = ?",
          arguments: [owner, meals[0]])
      }
      await setup.remote.inject(
        .questionFailure(.init(status: 409, syncReset: .init(epoch: proposed))))
      await exchangeQuestions(sync)
      #expect(await sync.questionResetEpoch?.to == proposed)
      #expect(try await storage.syncPosition().epoch == epoch)
      try await sync.synchronize()
      #expect(await sync.questionResetEpoch == nil)
      #expect(try await storage.syncPosition().epoch == epoch)
      await exchangeQuestions(sync)
      #expect(
        try await storage.prepareFeelingQuestionSync(
          epoch: epoch, bandMealID: nil, lookupBand: false, atMs: setup.now) == nil)
      await sync.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func heldQuestionReplyCannotCrossAnAccountSwitch() async throws {
      let setup = try await questionFixture()
      defer { try? FileManager.default.removeItem(at: setup.root) }
      let (storage, sync, ticket, manager) = setup.device
      let meal = try await saveQuestionFixtureMeal(storage, at: setup.now - 18_000_000)
      try await sync.settleFixtureUploads()
      let epoch = try #require(try await storage.syncPosition().epoch)
      let context = try await questionContext(setup.device, at: setup.now, online: false)
      #expect(await sync.showFeelingQuestion(context)?.display == .start)
      let gate = ReplyGate<RecordsQuestionsResponse>()
      await setup.remote.inject(.waitForQuestion(gate))
      await sync.startQuestionExchange()
      await gate.waitForRequest()
      let flight = try #require(await sync.questionFlight)
      try await manager.signOut()
      let next = try await device(
        root: setup.root, subject: "question-switch-" + UUID().uuidString, api: setup.remote.client)
      await gate.reply(
        .success(
          .init(
            owner: ticket.accountId, epoch: epoch,
            meals: [
              .init(
                mealId: meal.uuidString.lowercased(),
                state: .init(
                  askedAt: Date(timeIntervalSince1970: Double(setup.now) / 1_000), offsetMin: 0,
                  endedAt: Date(timeIntervalSince1970: Double(setup.now + 1) / 1_000),
                  reason: .opened))
            ])))
      await flight.value
      let open = try await next.storage.read { db, owner in
        let own = try Int.fetchOne(
          db, sql: "SELECT count(*) FROM meal_questions WHERE account_id = ?",
          arguments: [owner])
        let ended = try Int.fetchOne(
          db, sql: "SELECT count(*) FROM meal_questions WHERE ended_at IS NOT NULL")
        return (own, ended)
      }
      #expect(open.0 == 0)
      #expect(open.1 == 0)
      #expect(await sync.openFeelingQuestion(context) == nil)
      await sync.stop()
      await next.sync.stop()
    }

    private func questionFixture() async throws -> (
      root: URL, device: FixtureDevice, remote: SeedFaults, clock: SeedClock, now: Int64
    ) {
      let client = try #require(HTTPClient(testLoopback: Self.fixtureEndpoint, build: 478))
      var root = URL(fileURLWithPath: #filePath)
      for _ in 0..<7 { root.deleteLastPathComponent() }
      root = root.appending(path: "scratchpad").appending(path: "question-" + UUID().uuidString)
      let remote = SeedFaults(client)
      let clock = SeedClock(.now)
      let device = try await device(
        root: root, subject: "question-review-" + UUID().uuidString, api: client,
        syncClock: clock, transport: remote)
      return (
        root, device, remote, clock, Int64((clock.now().timeIntervalSince1970 * 1_000).rounded())
      )
    }

    private func questionContext(
      _ device: FixtureDevice, at: Int64, online: Bool, cycle: UInt64 = 1
    ) async throws -> RecordFeelingQuestionContext {
      .init(
        foreground: try await device.storage.recordSnapshot(
          .init(nowMs: at, offsetMinutes: 0, online: online)),
        foregroundID: cycle, online: online, canShow: true, offsetMinutes: 0)
    }

    private func saveQuestionFixtureMeal(_ storage: RecordStorage, at: Int64) async throws -> UUID {
      let capture = try CaptureContext(
        itemID: id(at), photoID: id(at), atMs: at, offsetMinutes: 0,
        timeZone: nil, position: nil, appVersion: "1", build: 478, installID: UUID())
      let meal = try id(at)
      _ = try await storage.protect(jpeg(), capture: capture)
      let input = RecordReadRequest(
        nowMs: at, offsetMinutes: 0, online: false,
        preview: .init(capture: capture, newMealID: meal))
      let preview = try #require(try await storage.recordSnapshot(input).preview)
      _ = try await storage.save(capture: capture, shown: preview, atMs: at)
      return meal
    }
  }

  extension RecordSync {
    fileprivate func expireQuestionFixturePass() {
      let fixturePass = UUID()
      runID = fixturePass
      expirePass(fixturePass)
      runID = nil
    }
  }
#endif
