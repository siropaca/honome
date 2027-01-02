import UIKit
import UniformTypeIdentifiers

enum RecordDraftClipboard {
  @MainActor
  static func copy(_ words: String) -> Bool {
    let pasteboard = UIPasteboard.general
    let previous = pasteboard.changeCount
    pasteboard.setItems(
      [[UTType.utf8PlainText.identifier: words]], options: [.localOnly: true])
    return pasteboard.changeCount > previous
      && pasteboard.string?.utf8.elementsEqual(words.utf8) == true
  }
}
