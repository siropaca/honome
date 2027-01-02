import HONOMEDesign
import HONOMEDomain
import SwiftUI
import UIKit

/// Hosts the shared editor without assigning text or attributes during Japanese conversion.
struct RecordWriteNameInput: UIViewRepresentable {
  let id: String
  let fields: RecordNameFields
  let fieldKey: RecordNameFields.Key
  let name: String
  let focused: Bool
  let editable: Bool
  let freezesMotion: Bool
  let maximumHeight: CGFloat
  let change: (String) -> Void
  let focusChanged: (Bool) -> Void
  let markedNameChanged: (String?) -> Void
  /// Goes to the next name. Return ends the writing without it.
  var next: (() -> Void)?
  @Environment(\.dynamicTypeSize) private var textSize

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> DishNameField {
    let field = DishNameField()
    field.configure(
      placeholder: .dishNameAdd, returnKey: returnKey, freezesCaret: freezesMotion,
      wrapsPlaceholder: true)
    field.showsFixtureEndCaret = freezesMotion
    field.text = name
    field.updateStyle(at: textSize)
    field.sharedUndo = context.coordinator.undo
    field.delegate = context.coordinator
    field.pasteDelegate = context.coordinator
    field.isScrollEnabled = true
    field.enablesReturnKeyAutomatically = false
    field.accessibilityIdentifier = id
    context.coordinator.register(field)
    return field
  }

  func updateUIView(_ field: DishNameField, context: Context) {
    let coordinator = context.coordinator
    coordinator.update(self, field: field)
    field.updateStyle(at: textSize)
    if field.returnKeyType != returnKey {
      field.returnKeyType = returnKey
      field.reloadInputViews()
    }
    if field.isEditable != editable { field.isEditable = editable }
    coordinator.requestFocus(field, focused: focused && editable)
  }

  private var returnKey: UIReturnKeyType { next == nil ? .done : .next }

  static func dismantleUIView(_ field: DishNameField, coordinator: Coordinator) {
    field.delegate = nil
    field.pasteDelegate = nil
    coordinator.input.fields.unregister(field, for: coordinator.input.fieldKey)
    coordinator.cancel()
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView field: DishNameField, context: Context)
    -> CGSize?
  {
    guard let width = proposal.width, width > 0 else { return nil }
    let line = field.lineHeight(at: textSize)
    let ideal = field.measuredHeight(width: width, lineHeight: line)
    // Keep a wrapped one-line name readable on the space beside its photo frame.
    let visibleLines = max(2, (maximumHeight / line).rounded(.down))
    return CGSize(width: width, height: min(ideal, line * visibleLines))
  }

  @MainActor
  final class Coordinator: NSObject, UITextViewDelegate, UITextPasteDelegate {
    var input: RecordWriteNameInput
    let undo = UndoManager()
    private var pendingFocus: Task<Void, Never>?
    private var requestedFocus: Bool?
    private var pendingReport: Task<Void, Never>?
    private var reportedNames: [String] = []
    private var lastMarkedName: String?

    init(_ input: RecordWriteNameInput) { self.input = input }

    func register(_ field: DishNameField) {
      input.fields.register(field, for: input.fieldKey) { [weak self, weak field] in
        guard let self, let field else { return }
        if field.markedTextRange != nil { field.unmarkText() }
        reportName(field)
      }
    }

    /// A delayed SwiftUI echo can arrive after TextKit has already accepted more typing.
    func update(_ next: RecordWriteNameInput, field: DishNameField) {
      let replaced = !input.name.utf8.elementsEqual(next.name.utf8)
      let registrationChanged = input.fields !== next.fields || input.fieldKey != next.fieldKey
      if registrationChanged { input.fields.unregister(field, for: input.fieldKey) }
      input = next
      if registrationChanged { register(field) }
      if let echo = reportedNames.lastIndex(where: { $0.utf8.elementsEqual(next.name.utf8) }) {
        reportedNames.removeFirst(echo + 1)
      } else if replaced, field.markedTextRange == nil {
        reportedNames.removeAll()
        if !field.text.utf8.elementsEqual(next.name.utf8) { field.text = next.name }
      }
    }

    func cancel() {
      pendingFocus?.cancel()
      pendingReport?.cancel()
    }

    /// Waits for the represented view to enter its window before showing the keyboard.
    func requestFocus(_ field: DishNameField, focused: Bool) {
      guard focused != requestedFocus else { return }
      requestedFocus = focused
      pendingFocus?.cancel()
      pendingFocus = Task { @MainActor [weak self, weak field] in
        while let field, field.window == nil {
          do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
        }
        guard let self, let field, !Task.isCancelled else { return }
        pendingFocus = nil
        guard focused != field.isFirstResponder else { return }
        if focused {
          field.selectedRange = NSRange(location: field.text.utf16.count, length: 0)
          field.becomeFirstResponder()
        } else {
          field.resignFirstResponder()
        }
        if input.freezesMotion { field.setNeedsLayout() }
      }
    }

    /// Folds pasted lines before UIKit inserts them and places the cursor after them.
    func textPasteConfigurationSupporting(
      _ textPasteConfigurationSupporting: any UITextPasteConfigurationSupporting,
      combineItemAttributedStrings itemStrings: [NSAttributedString], for textRange: UITextRange
    ) -> NSAttributedString {
      let words = itemStrings.map(\.string).joined(separator: "\n")
      return NSAttributedString(string: singleLineItemName(words))
    }

    func textView(
      _ textView: UITextView, shouldChangeTextInRanges ranges: [NSValue],
      replacementText text: String
    ) -> Bool {
      guard let field = textView as? DishNameField else { return true }
      return field.handleReplacement(
        text, in: ranges.map(\.rangeValue),
        done: {
          if let next = input.next { next() } else { field.resignFirstResponder() }
        },
        multiline: { replacement, _ in
          let singleLine = singleLineItemName(replacement)
          guard singleLine != replacement else { return true }
          field.insertText(singleLine)
          return false
        })
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
      scheduleReport(textView)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
      scheduleReport(textView)
    }

    func textViewDidChange(_ textView: UITextView) {
      (textView as? DishNameField)?.refreshHint()
      scheduleReport(textView)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      scheduleReport(textView)
    }

    /// TextKit can deliver selection and text callbacks before it has settled the marked range.
    private func scheduleReport(_ textView: UITextView) {
      pendingReport?.cancel()
      pendingReport = Task { @MainActor [weak self, weak textView] in
        guard let self, let field = textView as? DishNameField, !Task.isCancelled else { return }
        reportName(field)
        if pendingFocus == nil, input.focused != field.isFirstResponder {
          input.focusChanged(field.isFirstResponder)
        }
        if input.freezesMotion { field.setNeedsLayout() }
      }
    }

    private func reportName(_ field: DishNameField) {
      let composing = field.markedTextRange != nil
      if !composing {
        reconcile(field)
        let text = field.text ?? ""
        if !(reportedNames.last ?? input.name).utf8.elementsEqual(text.utf8) {
          reportedNames.append(text)
          input.change(text)
        }
      }
      let markedName = composing ? (field.text ?? "") : nil
      if lastMarkedName != markedName {
        lastMarkedName = markedName
        input.markedNameChanged(markedName)
      }
    }

    private func reconcile(_ field: DishNameField) {
      guard let change = field.takeCommittedLineBreak() else { return }
      let words: String
      let caret: Int
      switch change {
      case .conversionReturn(let text, let offset):
        words = text
        caret = offset
      case .multiline(let text, let offset):
        words = singleLineItemName(text)
        let index = String.Index(utf16Offset: min(offset, text.utf16.count), in: text)
        caret = singleLineItemName(String(text[..<index])).utf16.count
      }
      guard !field.text.utf8.elementsEqual(words.utf8) else { return }
      if let range = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) {
        field.replace(range, withText: words)
      }
      field.selectedRange = NSRange(location: min(caret, words.utf16.count), length: 0)
      field.refreshHint()
    }
  }
}
