import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import SwiftUI

/// The four shared confirmation messages for the account about to sign out.
struct RecordSignOutPrompt {
  var ticket: SessionTicket?
  var summary = RecordSignOutSummary(unsentCount: 0, hasDraft: false)

  private var unsentCount: Int { summary.unsentCount }
  private var hasDraft: Bool { summary.hasDraft }
  var title: LocalizedStringResource {
    unsentCount > 0 ? .settingsUnsentQuestion : .settingsSignOutQuestion
  }
  var message: String {
    let records =
      unsentCount > 0
      ? JapaneseCounter.join(unsentCount, counter: String(localized: .mealDishes))
        + String(localized: .settingsUnsentMessage)
      : String(localized: .settingsSignOutMessage)
    guard hasDraft else { return records }
    return records
      + String(localized: unsentCount > 0 ? .settingsUnsavedMessage : .settingsUnsavedOnlyMessage)
  }
}

extension View {
  /// Uses the same system confirmation and destructive action from either sign-out button.
  func recordSignOutAlert(_ model: AppModel, prompt: Binding<RecordSignOutPrompt?>) -> some View {
    let isPresented = Binding(
      get: { prompt.wrappedValue != nil }, set: { if !$0 { prompt.wrappedValue = nil } })
    return alert(
      Text(prompt.wrappedValue?.title ?? .settingsSignOutQuestion), isPresented: isPresented,
      presenting: prompt.wrappedValue
    ) { confirmation in
      Button(role: .cancel) {
      } label: {
        Text(.settingsCancel)
      }
      .accessibilityIdentifier("signOut.cancel")
      Button(role: .destructive) {
        Task {
          if let updated = await model.signOut(confirming: confirmation) {
            prompt.wrappedValue = updated
          }
        }
      } label: {
        Text(.settingsSignOut)
      }
      .accessibilityIdentifier("signOut.confirm")
    } message: { confirmation in
      Text(verbatim: confirmation.message)
    }
  }
}
