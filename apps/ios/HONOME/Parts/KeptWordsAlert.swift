import HONOMEShell
import UIKit
import UniformTypeIdentifiers

/// Native alerts for leaving or recovering text the person has entered.
@MainActor
enum KeptWordsAlert {
  static func discard(
    title: LocalizedStringResource = .dishDiscardAsk,
    message: LocalizedStringResource? = .dishDiscardNote,
    continueTitle: LocalizedStringResource = .dishDiscardNo,
    resume: @escaping () -> Void, discard: @escaping () -> Void
  ) -> UIAlertController {
    let alert = make(title, message)
    addAction(to: alert, continueTitle, style: .cancel, resume)
    addAction(to: alert, .dishDiscardYes, style: .destructive, id: "record.words.discard", discard)
    return alert
  }

  static func failed(
    words: String, message: LocalizedStringResource, retry: @escaping () -> Void,
    copyFailed: @escaping () -> Void, close: @escaping () -> Void
  ) -> UIAlertController {
    let alert = make(.dishFailed, message)
    addAction(to: alert, .dishFailedAgain, preferred: true, retry)
    if !words.isEmpty {
      addCopy(to: alert, .dishFailedCopy, words: words, failed: copyFailed, copied: close)
    }
    addAction(to: alert, .dishFailedClose, style: .destructive, close)
    return alert
  }

  static func make(
    _ title: LocalizedStringResource, _ message: LocalizedStringResource? = nil
  ) -> UIAlertController {
    UIAlertController(
      title: String(localized: title), message: message.map { String(localized: $0) },
      preferredStyle: .alert)
  }

  static func addAction(
    to alert: UIAlertController, _ title: LocalizedStringResource,
    style: UIAlertAction.Style = .default, preferred: Bool = false, id: String? = nil,
    _ run: @escaping () -> Void
  ) {
    let action = UIAlertAction(title: String(localized: title), style: style) { [weak alert] _ in
      // UIKit dismisses the alert on selection. Wait before presenting anything else.
      if let transition = alert?.transitionCoordinator,
        transition.animate(alongsideTransition: nil, completion: { _ in run() })
      {
        return
      }
      Task { @MainActor in run() }
    }
    action.accessibilityIdentifier = id
    alert.addAction(action)
    if preferred { alert.preferredAction = action }
  }

  static func addCopy(
    to alert: UIAlertController, _ title: LocalizedStringResource, words: String,
    preferred: Bool = false, failed: @escaping () -> Void, copied: @escaping () -> Void
  ) {
    addAction(to: alert, title, preferred: preferred) {
      if copy(words) { copied() } else { failed() }
    }
  }

  private static func copy(_ words: String) -> Bool {
    let pasteboard = UIPasteboard.general
    let before = pasteboard.changeCount
    pasteboard.setItems([[UTType.utf8PlainText.identifier: words]], options: [.localOnly: true])
    let readBack = pasteboard.string
    return PasteboardWrite.succeeded(
      before: before, after: pasteboard.changeCount, expected: words, readBack: readBack)
  }
}
