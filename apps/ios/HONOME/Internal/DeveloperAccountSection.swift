#if INTERNAL
  import HONOMEAPI
  import HONOMEDesign
  import SwiftUI

  struct DeveloperAccountSection: View {
    @Bindable var model: AppModel
    let service: AccountServices
    let developer: DeveloperAccount
    @State private var snapshot: DeveloperAccount.Snapshot?
    @State private var offline = false
    @State private var fault: DeveloperAccount.Fault?
    @State private var feedback: LocalizedStringResource?
    @State private var responseStatus: Int?
    @State private var confirmation: Reset?

    private enum Reset: String, Identifiable {
      case restore, reinstall
      var id: Self { self }
    }

    var body: some View {
      Section {
        row(.DeveloperAccount.environment, String(localized: .DeveloperAccount.development))
        row(.DeveloperAccount.host, developer.base?.host)
        row(.DeveloperAccount.account, snapshot?.account)
        row(.DeveloperAccount.email, snapshot?.email)
        row(.DeveloperAccount.session, snapshot?.session)
        row(.DeveloperAccount.generation, snapshot?.generation.map { String($0) })
        if let expires = snapshot?.expires {
          LabeledContent {
            Text(expires, format: .dateTime)
          } label: {
            Text(.DeveloperAccount.expires)
          }
        }
        row(.DeveloperAccount.channel, developer.channel.rawValue)
        row(.DeveloperAccount.status, snapshot?.status)
        row(.DeveloperAccount.revocations, snapshot.map { String($0.revocations) })
        row(.DeveloperAccount.queued, snapshot.map { String($0.queued) })
        row(.DeveloperAccount.unowned, snapshot.map { String($0.unowned) })
        if let recovery = model.recovery { row(.DeveloperAccount.database, recovery) }
        ForEach(snapshot?.unreadable ?? [], id: \.self) { file in
          row(.DeveloperAccount.database, file)
        }
        Button {
          Task { await reload() }
        } label: {
          Text(.DeveloperAccount.reload)
        }
      } header: {
        Text(.DeveloperAccount.server)
      }
      .task { await reload() }

      Section {
        Toggle(isOn: $offline) { Text(.DeveloperAccount.offline) }
          .onChange(of: offline) { Task { await service.setDeveloperOffline(offline) } }
        Picker(selection: $fault) {
          Text(.DeveloperAccount.noFault).tag(Optional<DeveloperAccount.Fault>.none)
          ForEach(DeveloperAccount.Fault.allCases, id: \.self) {
            Text(faultLabel($0)).tag(Optional($0))
          }
        } label: {
          Text(.DeveloperAccount.nextFault)
        }
        .onChange(of: fault) { developer.nextFault(fault) }
        Picker(selection: $model.testingChannel) {
          Text(.DeveloperAccount.currentChannel).tag(Optional<Distribution>.none)
          Text(.DeveloperAccount.store).tag(Optional(Distribution.store))
          Text(.DeveloperAccount.direct).tag(Optional(Distribution.direct))
        } label: {
          Text(.DeveloperAccount.updateChannel)
        }
        action(.DeveloperAccount.blockBuild) {
          try await developer.configure(
            "min_build.ios", value: developer.build + 1, manager: service.manager)
        }
        action(.DeveloperAccount.resetBuild) {
          try await developer.configure("min_build.ios", value: NSNull(), manager: service.manager)
        }
        action(.DeveloperAccount.expire) {
          responseStatus = try await developer.changeAccount("revoke", manager: service.manager)
        }
        action(.DeveloperAccount.changeEmail) {
          responseStatus = try await developer.changeAccount("email", manager: service.manager)
        }
        action(.DeveloperAccount.closePaid) {
          try await developer.configure("paid_gate.enabled", value: true, manager: service.manager)
        }
        action(.DeveloperAccount.resetPaid) {
          try await developer.configure(
            "paid_gate.enabled", value: NSNull(), manager: service.manager)
        }
        action(.DeveloperAccount.checkPaid) {
          responseStatus = try await developer.changeAccount("gated", manager: service.manager)
        }
        Button(role: .destructive) {
          confirmation = .restore
        } label: {
          Text(.DeveloperAccount.restore)
        }
        Button(role: .destructive) {
          confirmation = .reinstall
        } label: {
          Text(.DeveloperAccount.reinstall)
        }
        if let feedback {
          Text(feedback)
        }
        if let responseStatus { Text(verbatim: String(responseStatus)) }
      } header: {
        Text(.DeveloperAccount.faults)
      }
      .confirmAlert(
        Text(.DeveloperAccount.resetQuestion),
        isPresented: Binding(
          get: { confirmation != nil },
          set: { if !$0 { confirmation = nil } }),
        presenting: confirmation,
        message: { _ in Text(.DeveloperAccount.resetMessage) },
        cancelTitle: Text(.settingsCancel), confirmTitle: { _ in Text(.DeveloperAccount.runReset) },
        destructive: true,
        confirm: { reset in
          Task {
            await perform {
              switch reset {
              case .restore: try await developer.simulateRestore()
              case .reinstall: try await developer.simulateReinstall()
              }
            }
          }
        })
    }

    private func reload() async {
      snapshot = await developer.snapshot()
      if developer.switches.withLock({ $0.fault }) == nil { fault = nil }
      offline = developer.offline
    }

    private func row(_ caption: LocalizedStringResource, _ value: String?) -> some View {
      LabeledContent {
        Text(verbatim: value ?? "—").textSelection(.enabled)
      } label: {
        Text(caption)
      }
    }

    private func action(
      _ caption: LocalizedStringResource, work: @escaping @MainActor () async throws -> Void
    ) -> some View {
      Button {
        Task { await perform(work) }
      } label: {
        Text(caption)
      }
    }

    private func perform(_ work: @MainActor () async throws -> Void) async {
      responseStatus = nil
      do {
        try await work()
        feedback = .DeveloperAccount.succeeded
      } catch {
        feedback = .DeveloperAccount.failed
        responseStatus = (error as? HTTPFailure)?.status
      }
      await reload()
    }

    private func faultLabel(_ fault: DeveloperAccount.Fault) -> LocalizedStringResource {
      switch fault {
      case .lostReply: .DeveloperAccount.lostReply
      case .beforeKeychain: .DeveloperAccount.beforeKeychain
      case .beforeDatabase: .DeveloperAccount.beforeDatabase
      case .unavailable: .DeveloperAccount.unavailable
      case .slow: .DeveloperAccount.slow
      case .googleRejected: .DeveloperAccount.googleRejected
      case .lostRefresh: .DeveloperAccount.lostRefresh
      }
    }
  }

  #if targetEnvironment(simulator)
    /// Opens the expired account page from its UI test fixture.
    struct AccountFixtureReauthenticationButton: View {
      let open: () -> Void

      var body: some View {
        Button(action: open) {
          HonomeIcon(.person, size: .row)
            .frame(width: Tokens.Touch.touchLeast, height: Tokens.Touch.touchLeast)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tests.reauthentication.open")
        .padding(.top, Tokens.Space.space2)
      }
    }
  #endif
#endif
