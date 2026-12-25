import HONOMEDesign
import SwiftUI

/// The four shared confirmation messages for the account about to sign out.
struct RecordSignOutPrompt {
  var unsentCount = 0
  var hasDraft = false

  var hasLocalWork: Bool { unsentCount > 0 || hasDraft }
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
  func recordSignOutAlert(_ model: AppModel, isPresented: Binding<Bool>) -> some View {
    alert(Text(model.signOutPrompt.title), isPresented: isPresented) {
      Button(role: .cancel) {
      } label: {
        Text(.settingsCancel)
      }
      Button(role: .destructive) {
        Task { await model.signOut() }
      } label: {
        Text(.settingsSignOut)
      }
    } message: {
      Text(verbatim: model.signOutPrompt.message)
    }
  }
}
