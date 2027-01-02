#if INTERNAL && targetEnvironment(simulator)
  import HONOMEDesign
  import SwiftUI
  import UIKit
  import UniformTypeIdentifiers

  /// Drives the real UIKit editor when XCUI cannot send a marked-text update.
  struct WriteInputTestControls: View {
    let fields: RecordNameFields
    let surface: RecordNameFields.Surface

    var body: some View {
      HStack {
        inputButton("paste") { withField(paste) }
        inputButton("mark") { mark("mark") }
        inputButton("extend") { mark("extend") }
        inputButton("commit") { withField { $0.unmarkText() } }
      }
      // The outer screen of a Duo has no safe area on top, and iOS keeps the touches on its very edge.
      .padding(.top, Tokens.Space.space6)
    }

    private func paste(_ field: UITextView) {
      guard let encoded = UserDefaults.standard.string(forKey: "write-test-paste"),
        let bytes = Data(base64Encoded: encoded), let words = String(data: bytes, encoding: .utf8)
      else { return }
      UIPasteboard.general.setItems(
        [[UTType.utf8PlainText.identifier: words]], options: [.localOnly: true])
      field.paste(nil)
    }

    private func inputButton(_ name: String, action: @escaping () -> Void) -> some View {
      Button(action: action) { Text(verbatim: name) }
        .accessibilityIdentifier("write.test.\(name)")
    }

    private func mark(_ step: String) {
      guard let words = UserDefaults.standard.string(forKey: "write-test-\(step)") else { return }
      withField {
        $0.setMarkedText(words, selectedRange: NSRange(location: words.utf16.count, length: 0))
      }
    }

    private func withField(_ action: (UITextView) -> Void) {
      if let field = fields.activeField(on: surface) { action(field) }
    }
  }
#endif
