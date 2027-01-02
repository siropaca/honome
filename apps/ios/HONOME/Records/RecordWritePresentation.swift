import SwiftUI

/// Connects the cover to its window and exposes a synchronous read of the live input.
struct RecordWritePresentation: View {
  let flow: RecordWriteFlow
  @Environment(\.accountWindow) private var accountWindow

  var body: some View {
    if let state = flow.state {
      RecordWritePage(state: state, actions: flow.actions, slipFrame: { flow.slipFrame = $0 })
        .onAppear {
          flow.captureInput = { [accountWindow] commit in
            guard let window = accountWindow?.window, let field = Self.nameField(in: window)
            else { return nil }
            if commit, field.markedTextRange != nil { field.unmarkText() }
            return (field.text, field.markedTextRange != nil)
          }
          flow.presented()
        }
        .task(id: flow.mealObservationGeneration) {
          await flow.observeMeal()
        }
        .task(id: flow.shopSearchRequest) {
          await flow.loadShopCatalog(flow.shopSearchRequest)
        }
        #if INTERNAL && targetEnvironment(simulator)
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

  private static func nameField(in view: UIView) -> DishNameField? {
    if let field = view as? DishNameField, field.accessibilityIdentifier == "write.name" {
      return field
    }
    for child in view.subviews {
      if let field = nameField(in: child) { return field }
    }
    return nil
  }
}
