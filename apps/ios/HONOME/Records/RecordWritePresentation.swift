import SwiftUI

/// Connects the writing cover to the live draft.
struct RecordWritePresentation: View {
  let flow: RecordWriteFlow
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    if let state = flow.state {
      RecordWritePage(
        state: state, actions: flow.actions, nameFields: flow.nameFields,
        nameFieldKey: flow.nameFieldKey, slipFrame: { flow.slipFrame = $0 }
      )
      .onAppear { flow.presented() }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background { flow.commitName() }
      }
      .task(id: flow.mealObservationGeneration) {
        await flow.observeMeal()
      }
      .task(id: flow.shopSearchRequest) {
        await flow.loadShopCatalog(flow.shopSearchRequest)
      }
      #if INTERNAL && targetEnvironment(simulator)
        .overlay(alignment: .topLeading) {
          if ProcessInfo.processInfo.arguments.contains("-write-test-input") {
            WriteInputTestControls(fields: flow.nameFields, surface: .write)
          }
        }
        .overlay {
          if RecordTestStorage.id != nil, flow.nameCheckpointed {
            UITestSignal("tests.write.nameCheckpointed", String(state.name.utf8.count))
            .allowsHitTesting(false)
          }
        }
      #endif
      .noticeAlert(
        Text(flow.problem ?? .dishFailed),
        isPresented: Binding(
          get: { flow.problem != nil },
          set: { if !$0 { flow.problem = nil } }),
        dismissRole: nil
      )
    }
  }
}
