#if INTERNAL && targetEnvironment(simulator)
  import CoreFoundation
  import Foundation
  import HONOMEAccount
  import HONOMEStore

  /// A separately named, loopback-only installation of the real record and account flow.
  nonisolated struct RecordSyncUITestFixture: Sendable {
    let base: URL
    let installation: UUID
    let subject: String
    let offline: Bool
    let baseline: Bool
    let zeroOriginalBudget: Bool
    let earlierWrittenDish: Bool

    /// Lets the two-window fixture choose another loopback identity without relaunching the app.
    @MainActor static var alternateIdentity: UUID?

    static var current: Self? {
      let args = ProcessInfo.processInfo.arguments
      guard let start = args.firstIndex(of: "-record-sync-fixture"), start + 3 < args.count,
        let base = URL(string: args[start + 1]), base.scheme == "http", base.host == "127.0.0.1",
        let port = base.port, port >= 1024, ![8081, 8082, 4176, 8787, 8790].contains(port),
        base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
        let installation = UUID(uuidString: args[start + 2]),
        args[start + 3].hasPrefix("sync-fixture-"),
        UUID(uuidString: String(args[start + 3].dropFirst("sync-fixture-".count))) != nil
      else { return nil }
      return .init(
        base: base, installation: installation, subject: args[start + 3],
        offline: args.contains("-record-sync-offline"),
        baseline: args.contains("-record-sync-baseline"),
        zeroOriginalBudget: args.contains("-record-sync-zero-budget"),
        earlierWrittenDish: args.contains("-record-sync-earlier-written-dish"))
    }

    /// Records a real dish before the band captures its first foreground snapshot.
    func seedEarlierWrittenDish(in storage: RecordStorage) async throws {
      let now = RecordClock.milliseconds()
      let offset = TimeZone.current.secondsFromGMT() / 60
      let snapshot = try await storage.recordSnapshot(
        .init(nowMs: now, offsetMinutes: offset, online: false))
      guard snapshot.meal == nil else { return }
      let time = now - 4 * 60 * 60 * 1000
      let opened = try await storage.openWriteDraft()
      let payload = RecordWriteDraftPayload(
        openedAt: time, offsetMinutes: offset, entry: .plus(currentMeal: nil),
        items: [.init(name: "Soup")], selectedPlace: .home, mealChoice: .new)
      let revision = try await storage.updateWriteDraft(
        payload, expectedRevision: opened.revision, updatedAt: time)
      _ = try await storage.completeWriteDraft(expectedRevision: revision, atMs: time)
    }

    var folder: URL {
      URL.applicationSupportDirectory.appending(path: "RecordSyncUITests")
        .appending(path: installation.uuidString)
    }

    private final class Events: Sendable {
      let emitter: AsyncStream<String>.Continuation

      /// Retains the stream endpoint for the duration of the Darwin observation.
      init(_ emitter: AsyncStream<String>.Continuation) { self.emitter = emitter }
    }

    /// Receives commands sent only to this test installation.
    func events(_ commands: [String]) -> AsyncStream<String> {
      let (events, emitter) = AsyncStream.makeStream(
        of: String.self, bufferingPolicy: .bufferingNewest(1))
      let observer = Unmanaged.passRetained(Events(emitter)).toOpaque()
      let token = Int(bitPattern: observer)
      let center = CFNotificationCenterGetDarwinNotifyCenter()
      for event in commands {
        let name = "dev.honome.record-fixture." + installation.uuidString + "." + event
        CFNotificationCenterAddObserver(
          center, observer,
          { _, observer, name, _, _ in
            guard let observer, let name else { return }
            guard let command = (name.rawValue as String).split(separator: ".").last else { return }
            Unmanaged<Events>.fromOpaque(observer).takeUnretainedValue()
              .emitter.yield(String(command))
          }, name as CFString, nil, .deliverImmediately)
      }
      emitter.onTermination = { _ in
        DispatchQueue.main.async {
          guard let observer = UnsafeMutableRawPointer(bitPattern: token) else { return }
          CFNotificationCenterRemoveEveryObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), observer)
          Unmanaged<Events>.fromOpaque(observer).release()
        }
      }
      return events
    }
  }

  /// Substitutes the local issuer for Google's browser while keeping the real account HTTP flow.
  nonisolated struct RecordFixtureGoogle: GoogleSignIn {
    let base: URL
    let subject: String

    /// Requests an identity scoped to the nonce of this sign-in attempt.
    func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity {
      struct Reply: Decodable {
        let idToken: String
        let subject: String
        let email: String
      }
      var request = URLRequest(url: base.appending(path: "__record_ui_identity"))
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      let chosen =
        await RecordSyncUITestFixture.alternateIdentity.map {
          "sync-fixture-" + $0.uuidString.lowercased()
        } ?? subject
      request.httpBody = try JSONEncoder().encode(["nonce": nonce, "subject": chosen])
      let (data, response) = try await URLSession.shared.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw GoogleSignInError.failed
      }
      let reply = try JSONDecoder().decode(Reply.self, from: data)
      return .init(
        idToken: reply.idToken, subject: reply.subject, email: reply.email,
        expiresAt: .now.addingTimeInterval(600))
    }
  }
#endif
