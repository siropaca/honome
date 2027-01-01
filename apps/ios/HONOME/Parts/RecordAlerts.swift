import SwiftUI

/// The optional second action on an alert that reports a failure.
struct AlertRetry {
  var title = Text(.cameraRetry)
  let id: String
  let action: () -> Void
}

extension View {
  /// Confirms an action using the native cancel and confirm positions and the OS red when needed.
  func confirmAlert(
    _ title: Text, isPresented: Binding<Bool>, message: Text? = nil,
    cancelTitle: Text = Text(.mealRemoveNo), cancelID: String,
    confirmTitle: Text, confirmID: String, destructive: Bool = false, canConfirm: Bool = true,
    cancel: @escaping () -> Void = {}, confirm: @escaping () -> Void
  ) -> some View {
    alert(title, isPresented: isPresented) {
      Button(role: .cancel, action: cancel) { cancelTitle }
        .accessibilityIdentifier(cancelID)
      Button(role: destructive ? .destructive : nil, action: confirm) { confirmTitle }
        .accessibilityIdentifier(confirmID)
        .disabled(!canConfirm)
    } message: {
      message
    }
  }

  /// Reports a failure with an OK button and, when supplied, a retry action.
  func noticeAlert(
    _ title: Text, isPresented: Binding<Bool>, message: Text? = nil,
    dismissID: String, retry: AlertRetry? = nil, dismiss: @escaping () -> Void = {}
  ) -> some View {
    alert(title, isPresented: isPresented) {
      if let retry {
        Button(action: retry.action) { retry.title }
          .accessibilityIdentifier(retry.id)
      }
      Button(role: .cancel, action: dismiss) { Text(.mealOk) }
        .accessibilityIdentifier(dismissID)
    } message: {
      message
    }
  }
}
