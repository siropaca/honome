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
    cancelTitle: Text = Text(.mealRemoveNo), cancelID: String? = nil,
    confirmTitle: Text, confirmID: String? = nil, destructive: Bool = false,
    canConfirm: Bool = true,
    cancel: @escaping () -> Void = {}, confirm: @escaping () -> Void
  ) -> some View {
    alert(title, isPresented: isPresented) {
      confirmationButtons(
        cancelTitle: cancelTitle, cancelID: cancelID, confirmTitle: confirmTitle,
        confirmID: confirmID, destructive: destructive, canConfirm: canConfirm,
        cancel: cancel, confirm: confirm)
    } message: {
      message
    }
  }

  /// Keeps the value shown in the confirmation available after the presentation binding clears.
  func confirmAlert<Value>(
    _ title: Text, isPresented: Binding<Bool>, presenting value: Value?,
    message: @escaping (Value) -> Text? = { _ in nil },
    cancelTitle: Text = Text(.mealRemoveNo), cancelID: String? = nil,
    confirmTitle: @escaping (Value) -> Text, confirmID: String? = nil, destructive: Bool = false,
    defaultAction: Bool = false, confirm: @escaping (Value) -> Void
  ) -> some View {
    alert(title, isPresented: isPresented, presenting: value) { value in
      confirmationButtons(
        cancelTitle: cancelTitle, cancelID: cancelID, confirmTitle: confirmTitle(value),
        confirmID: confirmID, destructive: destructive, defaultAction: defaultAction,
        confirm: { confirm(value) })
    } message: { value in
      message(value)
    }
  }

  /// Gives both kinds of confirmation the same native button roles and identifiers.
  @ViewBuilder
  private func confirmationButtons(
    cancelTitle: Text, cancelID: String?, confirmTitle: Text, confirmID: String?,
    destructive: Bool, canConfirm: Bool = true, defaultAction: Bool = false,
    cancel: @escaping () -> Void = {}, confirm: @escaping () -> Void
  ) -> some View {
    Button(role: .cancel, action: cancel) { cancelTitle }
      .accessibilityIdentifier(cancelID ?? "", isEnabled: cancelID != nil)
    Button(role: destructive ? .destructive : nil, action: confirm) { confirmTitle }
      .keyboardShortcut(defaultAction ? .defaultAction : nil)
      .accessibilityIdentifier(confirmID ?? "", isEnabled: confirmID != nil)
      .disabled(!canConfirm)
  }

  /// Reports a failure with an OK button and, when supplied, a retry action.
  func noticeAlert(
    _ title: Text, isPresented: Binding<Bool>, message: Text? = nil,
    dismissID: String? = nil, dismissRole: ButtonRole? = .cancel,
    retry: AlertRetry? = nil, defaultAction: Bool = false, dismiss: @escaping () -> Void = {}
  ) -> some View {
    alert(title, isPresented: isPresented) {
      if let retry {
        Button(action: retry.action) { retry.title }
          .accessibilityIdentifier(retry.id)
      }
      Button(role: dismissRole, action: dismiss) { Text(.mealOk) }
        .keyboardShortcut(defaultAction ? .defaultAction : nil)
        .accessibilityIdentifier(dismissID ?? "", isEnabled: dismissID != nil)
    } message: {
      message
    }
  }

  /// Acknowledges each item separately when another notice can be queued during dismissal.
  func noticeAlert<Item: Identifiable>(
    item: Binding<Item?>, title: @escaping (Item) -> Text,
    message: @escaping (Item) -> Text?
  ) -> some View {
    alert(item: item) { notice in
      Alert(title: title(notice), message: message(notice), dismissButton: .cancel(Text(.mealOk)))
    }
  }
}
