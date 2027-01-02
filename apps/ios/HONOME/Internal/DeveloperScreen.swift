import SwiftUI

extension View {
  /// Lets the development build show its screen over the window. The app of every day has no
  /// such screen.
  /// - Parameter shownAtLaunch: Whether to show it at once (`-route /developer`).
  /// - Returns: The view.
  func developerScreen(shownAtLaunch: Bool, model: AppModel) -> some View {
    #if INTERNAL
      modifier(DeveloperScreenPresenter(shownAtLaunch: shownAtLaunch, model: model))
    #else
      self
    #endif
  }
}

#if INTERNAL
  import HONOMEDesign
  import HONOMEDiagnostics

  /// Shows the development screen when it is asked for.
  struct DeveloperScreenPresenter: ViewModifier {
    let shownAtLaunch: Bool
    let model: AppModel
    /// The app's one request, owned by the app and only watched here.
    @Bindable private var request = DeveloperScreenRequest.shared

    func body(content: Content) -> some View {
      content
        .sheet(isPresented: $request.isShown) {
          DeveloperScreen(model: model)
        }
        .onAppear {
          if shownAtLaunch { request.isShown = true }
        }
    }
  }

  /// The development screen: the build that is running, the builds opened on this phone, the
  /// reports MetricKit delivered, and a way to end the app on purpose to see that a report comes
  /// (docs/tech/ios.md "落ちたときの報告").
  struct DeveloperScreen: View {
    @Environment(\.dismiss) private var dismiss
    var model: AppModel?
    @State private var crashAsked = false
    @State private var cameraShown = false
    @State private var cameraAutoOpened = false
    private let build = BuildRecorder.current

    var body: some View {
      NavigationStack {
        List {
          Section {
            LabeledContent {
              Text(verbatim: build.number)
            } label: {
              Text(.Development.buildNumber)
            }
            LabeledContent {
              Text(verbatim: build.commit)
                .monospaced()
                .textSelection(.enabled)
            } label: {
              Text(.Development.commit)
            }
          } header: {
            Text(.Development.build)
          }
          Section {
            Button {
              cameraShown = true
            } label: {
              Text(.recordShoot)
            }
            NavigationLink {
              PickedPhotoTrial { await model?.photoTrialStorage() }
            } label: {
              Text(.Development.photoTrial)
            }
            .accessibilityIdentifier("photo-trial-entry")
            NavigationLink {
              BuildHistoryList()
            } label: {
              Text(.Development.history)
            }
            NavigationLink {
              ReportList()
            } label: {
              Text(.Development.reports)
            }
          }
          if let model, let service = model.developerServices, let developer = service.developer {
            DeveloperAccountSection(model: model, service: service, developer: developer)
          }
          Section {
            Button(role: .destructive) {
              crashAsked = true
            } label: {
              Text(.Development.crash)
            }
          }
        }
        .fullScreenCover(isPresented: $cameraShown) { DeveloperCamera() }
        .onAppear {
          guard !cameraAutoOpened else { return }
          cameraAutoOpened = true
          cameraShown = ProcessInfo.processInfo.arguments.contains("-s2-camera")
        }
        .navigationTitle(Text(.Development.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarTrailing) {
            Button(role: .close) { dismiss() }
          }
        }
        .confirmationDialog(
          Text(.Development.crashQuestion), isPresented: $crashAsked, titleVisibility: .visible
        ) {
          Button(role: .destructive) {
            fatalError("Ended on purpose from the development screen")
          } label: {
            Text(.Development.crashConfirm)
          }
        }
      }
    }
  }

  /// The builds opened on this phone, newest first, and when the app was first opened.
  struct BuildHistoryList: View {
    @State private var history: Result<BuildHistory?, any Error>?

    var body: some View {
      List {
        switch history {
        case .success(let history?):
          LabeledContent {
            Text(history.firstOpened, format: .dateTime)
          } label: {
            Text(.Development.firstOpened)
          }
          ForEach(Array(history.entries.reversed().enumerated()), id: \.offset) { _, entry in
            VStack(alignment: .leading, spacing: Tokens.Space.space1) {
              HStack {
                Text(verbatim: entry.build.number)
                  .font(.headline)
                Text(verbatim: entry.build.commit)
                  .monospaced()
                  .foregroundStyle(.inkSecondary)
              }
              Text(entry.firstOpened, format: .dateTime)
                .font(.footnote)
                .foregroundStyle(.inkSecondary)
            }
          }
        case .failure(let error):
          UnreadableRow(error: error)
        case .success(nil), nil:
          EmptyView()
        }
      }
      .navigationTitle(Text(.Development.history))
      .task {
        history = Result { try AppFiles.buildHistory.read() }
      }
    }
  }

  /// The reports MetricKit delivered, newest first.
  struct ReportList: View {
    @State private var reports: Result<[DiagnosticStore.Report], any Error>?

    var body: some View {
      List {
        switch reports {
        case .success(let reports) where reports.isEmpty:
          Text(.Development.noReports)
            .foregroundStyle(.inkSecondary)
        case .success(let reports):
          ForEach(reports) { report in
            NavigationLink {
              ReportText(report: report)
            } label: {
              VStack(alignment: .leading, spacing: Tokens.Space.space1) {
                Text(verbatim: report.kind)
                  .font(.headline)
                Text(report.occurred, format: .dateTime)
                  .font(.footnote)
                  .foregroundStyle(.inkSecondary)
              }
            }
          }
        case .failure(let error):
          UnreadableRow(error: error)
        case nil:
          EmptyView()
        }
      }
      .navigationTitle(Text(.Development.reports))
      .task {
        reports = Result { try AppFiles.diagnostics.reports() }
      }
    }
  }

  /// A report as it was written.
  struct ReportText: View {
    let report: DiagnosticStore.Report
    @State private var text: Result<String, any Error>?

    var body: some View {
      ScrollView([.vertical, .horizontal]) {
        switch text {
        case .success(let text):
          Text(verbatim: text)
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .padding()
        case .failure(let error):
          UnreadableRow(error: error)
            .padding()
        case nil:
          EmptyView()
        }
      }
      .navigationTitle(Text(verbatim: report.kind))
      .navigationBarTitleDisplayMode(.inline)
      .task {
        text = Result { try String(contentsOf: report.file, encoding: .utf8) }
      }
    }
  }

  /// Says that a file could not be read, and why, so that it can be looked into.
  struct UnreadableRow: View {
    let error: any Error

    var body: some View {
      VStack(alignment: .leading, spacing: Tokens.Space.space1) {
        Text(.Development.unreadable)
        Text(verbatim: String(describing: error))
          .font(.footnote.monospaced())
          .foregroundStyle(.inkSecondary)
          .textSelection(.enabled)
      }
    }
  }

  #Preview("The developer screen") {
    DeveloperScreen()
  }

  #Preview("A row that could not be read") {
    List {
      UnreadableRow(error: CocoaError(.fileReadCorruptFile))
    }
  }
#endif
