import HONOMEDesign
import SwiftUI
import UIKit

final class DishCardTextView: UITextView {
  weak var sharedUndo: UndoManager?
  var emptyBackspace: () -> Bool = { false }
  private(set) var pasting = false
  let fixtureCaret = UIView()
  private var lastSelection: NSRange?
  private(set) var followedOffset: Int?
  override var undoManager: UndoManager? { sharedUndo }

  /// Centers the caret within the line without changing the text layout.
  override func caretRect(for position: UITextPosition) -> CGRect {
    let rect = super.caretRect(for: position)
    guard let font, rect.height > font.pointSize else { return rect }
    return rect.insetBy(dx: 0, dy: (rect.height - font.pointSize) / 2)
  }

  /// Tracks which edge of the selection the editor needs to follow.
  func trackSelection() {
    let ranges = selectedRanges.filter { $0.location != NSNotFound }
    guard let first = ranges.min(by: { $0.location < $1.location }),
      let last = ranges.max(by: { NSMaxRange($0) < NSMaxRange($1) })
    else { return }
    let current = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
    defer { lastSelection = current }
    if current.length == 0 {
      followedOffset = current.location
    } else if let lastSelection, current != lastSelection {
      let movedStart = current.location != lastSelection.location
      let movedEnd = NSMaxRange(current) != NSMaxRange(lastSelection)
      if movedStart != movedEnd {
        followedOffset = movedStart ? current.location : NSMaxRange(current)
      } else if followedOffset == NSMaxRange(lastSelection),
        lastSelection.location == NSMaxRange(current)
      {
        followedOffset = current.location
      } else if followedOffset == lastSelection.location,
        NSMaxRange(lastSelection) == current.location
      {
        followedOffset = NSMaxRange(current)
      } else {
        followedOffset = nil
      }
    }
  }

  /// Distinguishes a paste from a Return key press during the delegate callback.
  override func paste(_ sender: Any?) {
    pasting = true
    defer { pasting = false }
    super.paste(sender)
  }

  /// Lets Backspace in an empty memo return to the name field.
  override func deleteBackward() {
    guard !emptyBackspace() else { return }
    super.deleteBackward()
  }
}

extension DishCardController {
  /// Applies the shared field colors and connects native text input to the draft.
  func setupFields() {
    for field in [name, memo] {
      field.sharedUndo = fieldUndo
      field.delegate = self
      field.backgroundColor = .clear
      field.isScrollEnabled = false
      field.contentInsetAdjustmentBehavior = .never
      field.textContainerInset = .zero
      field.textContainer.lineFragmentPadding = 0
      field.textContainer.heightTracksTextView = false
      field.textLayoutManager?.usesFontLeading = false
      field.allowsEditingTextAttributes = false
      field.tintColor = request.freezesMotion ? .clear : UIColor(resource: .gold)
      if request.freezesMotion {
        field.fixtureCaret.backgroundColor = UIColor(resource: .gold)
        field.fixtureCaret.isHidden = true
        field.fixtureCaret.isUserInteractionEnabled = false
        field.fixtureCaret.layer.zPosition = 1
        field.addSubview(field.fixtureCaret)
      }
    }
    for hint in [nameHint, memoHint] {
      hint.textColor = UIColor(resource: .inkPlaceholder)
      hint.isUserInteractionEnabled = false
    }
    name.text = draft.name
    name.writingToolsBehavior = .none
    name.returnKeyType = .next
    name.accessibilityIdentifier = "record.dish.nameInput"
    nameHint.text = String(localized: .dishNameAdd)
    memo.text = draft.memo
    memo.allowedWritingToolsResultOptions = .plainText
    memo.accessibilityIdentifier =
      request.mealMemo == nil ? "record.dish.memoInput" : "days.memo.input"
    memoHint.text = String(localized: request.mealMemo == nil ? .dishMemoAdd : .daysMemoAdd)
    memo.emptyBackspace = { [weak self] in
      guard let self, request.mealMemo == nil, !composing,
        let end = DishTextEdit.memoBackspace(memo: memo.text, name: name.text)
      else { return false }
      focus(name, at: end)
      return true
    }
    for event in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(undoChanged(_:)), name: event, object: fieldUndo)
    }
  }

  /// Uses the type token at the card's selected Dynamic Type size.
  func fieldFont(_ token: TextStyleToken) -> UIFont {
    BundledFonts.register()
    let size = token.size * token.scale(at: appearance.textSize)
    if let name = token.font.fontName, let font = UIFont(name: name, size: size) { return font }
    return .systemFont(ofSize: size)
  }

  /// Resolves the token's full line height for UIKit measurement.
  func lineHeight(_ token: TextStyleToken) -> CGFloat {
    token.lineHeight * token.scale(at: appearance.textSize)
  }

  /// Reserves whole lines of the paper and includes an empty line at the end of the memo.
  func fieldHeight(_ field: DishCardTextView, width: CGFloat, lineHeight: CGFloat) -> CGFloat {
    guard let text = field.text, !text.isEmpty, let font = field.font else { return lineHeight }
    if let layout = field.textLayoutManager {
      if field.textContainer.size.width != width {
        field.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
      }
      layout.ensureLayout(for: layout.documentRange)
      var lines = 0
      layout.enumerateTextLayoutFragments(
        from: nil,
        options: text.hasSuffix("\n")
          ? [.ensuresLayout, .ensuresExtraLineFragment] : [.ensuresLayout]
      ) {
        lines += $0.textLineFragments.count
        return true
      }
      if lines > 0 { return CGFloat(lines) * lineHeight }
    }
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    let measured = text.hasSuffix("\n") ? text + "\u{200B}" : text
    let bounds = (measured as NSString).boundingRect(
      with: CGSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin],
      attributes: [.font: font, .paragraphStyle: paragraph], context: nil)
    return max(1, (bounds.height / lineHeight).rounded()) * lineHeight
  }

  /// Updates type and line layout without disturbing an active composition.
  func updateFieldStyle() {
    guard !composing else { return }
    for (field, hint, token) in [
      (name, nameHint, Tokens.Typography.nameField), (memo, memoHint, Tokens.Typography.body),
    ] {
      let font = fieldFont(token)
      // TextKit puts the fixed line height's extra space above the glyphs.
      let leading = (lineHeight(token) - font.pointSize) / 2
      hint.font = font
      hint.isHidden = !field.text.isEmpty
      guard field.font != font || field.textColor != UIColor(resource: .ink) else { continue }
      let paragraph = NSMutableParagraphStyle()
      paragraph.minimumLineHeight = lineHeight(token)
      paragraph.maximumLineHeight = lineHeight(token)
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: UIColor(resource: .ink), .paragraphStyle: paragraph,
        .baselineOffset: leading,
      ]
      let selected = field.selectedRanges
      field.font = font
      field.textColor = UIColor(resource: .ink)
      field.textStorage.setAttributes(
        attributes, range: NSRange(location: 0, length: field.textStorage.length))
      field.typingAttributes = attributes
      field.selectedRanges = selected
    }
  }

  /// Routes name edits through the rules for Return, paste, and the next field.
  func textView(
    _ textView: UITextView, shouldChangeTextInRanges ranges: [NSValue], replacementText text: String
  ) -> Bool {
    if editingGroup { return true }
    guard acceptsCardInput else { return false }
    guard textView === name else { return true }
    if composing {
      if text == "\n" { deferredReturn = true }
      return true
    }
    switch DishTextEdit.nameChange(
      name: name.text, memo: memo.text, ranges: ranges.map(\.rangeValue), replacement: text,
      isReturn: !name.pasting)
    {
    case .system: return true
    case .focusMemo(let offset):
      focus(memo, at: offset)
    case .replaceName(let newName, let offset):
      restoreWords(
        name: newName, memo: memo.text, nameSelection: [NSRange(location: offset, length: 0)],
        memoSelection: memo.selectedRanges)
      scheduleFieldUpdate()
    case .split(let newName, let newMemo, let offset):
      applyPaste(name: newName, memo: newMemo, offset: offset)
    }
    return false
  }

  /// Starts following the active field as the keyboard opens.
  func textViewDidBeginEditing(_ textView: UITextView) {
    (textView as? DishCardTextView)?.trackSelection()
    scheduleFieldUpdate()
    layoutForInput()
  }

  /// Keeps fields inactive during a write or dismissal.
  func textViewShouldBeginEditing(_ textView: UITextView) -> Bool { acceptsCardInput }

  /// Reflows the paper after UIKit has moved or cleared the first responder.
  func textViewDidEndEditing(_ textView: UITextView) {
    // The next first responder can be the other field.
    scheduleFieldUpdate()
    layoutForInput()
  }

  /// Redraws the empty-field hints and queues draft persistence.
  func textViewDidChange(_ textView: UITextView) {
    nameHint.isHidden = !name.text.isEmpty
    memoHint.isHidden = !memo.text.isEmpty
    view.setNeedsLayout()
    scheduleFieldUpdate()
  }

  /// Follows the active selection edge and queues the new caret position.
  func textViewDidChangeSelection(_ textView: UITextView) {
    (textView as? DishCardTextView)?.trackSelection()
    scheduleFieldUpdate()
    followCaret()
  }

  /// Pauses draft normalization until Writing Tools finishes.
  func textViewWritingToolsWillBegin(_ textView: UITextView) {
    writingTools = true
    fieldUpdate?.cancel()
  }

  /// Resumes draft normalization after Writing Tools finishes.
  func textViewWritingToolsDidEnd(_ textView: UITextView) {
    writingTools = false
    scheduleFieldUpdate()
  }

  /// Coalesces text callbacks and waits for composition and undo to settle.
  private func scheduleFieldUpdate() {
    guard acceptsCardInput, !editingGroup, !followingHistory else { return }
    fieldUpdate?.cancel()
    fieldUpdate = Task { @MainActor [weak self] in
      guard let self, !Task.isCancelled else { return }
      while !writingTools, memo.isWritingToolsActive {
        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
      }
      guard acceptsCardInput, !composing, !fieldUndo.isUndoing, !fieldUndo.isRedoing else {
        return
      }
      settleHistoryAndName()
      updateFieldStyle()
      reportDraft()
    }
  }

  /// Reads both fields and the insertion state for a recoverable draft.
  func currentDraft() -> DishCardDraft {
    var current = draft
    current.name = name.text
    current.memo = memo.text
    current.focus = name.isFirstResponder ? .name : memo.isFirstResponder ? .memo : nil
    if request.mealMemo != nil {
      let selection = memo.selectedRange
      if selection.location != NSNotFound, NSMaxRange(selection) <= memo.text.utf16.count {
        current.selection = selection.location..<NSMaxRange(selection)
      }
    }
    return current
  }

  /// Refreshes the save face when the edit state changes and queues the latest draft.
  func reportDraft(force: Bool = false) {
    guard !composing, !editingGroup else { return }
    draft = currentDraft()
    guard force || draft != lastReported else { return }
    let fillChanged =
      lastReported.hasEdits(comparedTo: original) != draft.hasEdits(comparedTo: original)
    lastReported = draft
    if fillChanged { refreshButtons() }
    pendingDraft = draft
    guard draftWrite == nil else { return }
    draftWrite = Task {
      while let snapshot = pendingDraft {
        pendingDraft = nil
        await request.draftChanged(snapshot)
      }
      draftWrite = nil
    }
  }

  /// Completes a grouped undo or redo before applying the name's line rules.
  func settleHistoryAndName() {
    let direction = historyDirection
    historyDirection = nil
    if let direction {
      followingHistory = true
      DishTextEdit.continueHistory(direction, using: fieldUndo) {
        self.name.text.rangeOfCharacter(from: .newlines) != nil
      }
      followingHistory = false
    }
    reconcileName(registersUndo: direction == nil)
  }

  /// Normalizes pasted or composed newlines after UIKit commits them.
  private func reconcileName(registersUndo: Bool) {
    guard !composing, !editingGroup else { return }
    let normalized = name.text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let returnWasForConversion = deferredReturn
    deferredReturn = false
    guard normalized.rangeOfCharacter(from: .newlines) != nil else { return }
    let offset = min(name.selectedRange.location, normalized.dropLast().utf16.count)
    if returnWasForConversion, normalized.hasSuffix("\n"),
      normalized.dropLast().rangeOfCharacter(from: .newlines) == nil
    {
      restoreWords(
        name: String(normalized.dropLast()), memo: memo.text,
        nameSelection: [NSRange(location: offset, length: 0)], memoSelection: memo.selectedRanges,
        registersUndo: registersUndo)
      return
    }
    switch DishTextEdit.nameChange(
      name: name.text, memo: memo.text,
      ranges: [NSRange(location: 0, length: name.text.utf16.count)],
      replacement: normalized, isReturn: false)
    {
    case .split(let newName, let newMemo, let offset):
      applyPaste(
        name: newName, memo: newMemo, offset: offset,
        moveFocus: registersUndo && name.isFirstResponder, registersUndo: registersUndo)
    case .replaceName(let newName, _):
      restoreWords(
        name: newName, memo: memo.text, nameSelection: [NSRange(location: offset, length: 0)],
        memoSelection: memo.selectedRanges, registersUndo: registersUndo)
    case .system, .focusMemo: break
    }
  }

  /// Transfers the text after the first line to the memo with grouped undo.
  private func applyPaste(
    name newName: String, memo newMemo: String, offset: Int, moveFocus: Bool = true,
    registersUndo: Bool = true
  ) {
    if registersUndo { fieldUndo.beginUndoGrouping() }
    restoreWords(
      name: newName, memo: newMemo,
      nameSelection: [NSRange(location: newName.utf16.count, length: 0)],
      memoSelection: [NSRange(location: offset, length: 0)], registersUndo: registersUndo)
    if registersUndo { fieldUndo.endUndoGrouping() }
    if moveFocus { focus(memo, at: offset) }
    scheduleFieldUpdate()
  }

  /// Updates both fields and their selections as one coordinated edit.
  private func restoreWords(
    name newName: String, memo newMemo: String, nameSelection: [NSRange], memoSelection: [NSRange],
    registersUndo: Bool = true
  ) {
    let oldName = name.text ?? ""
    let oldMemo = memo.text ?? ""
    let oldNameSelection = name.selectedRanges
    let oldMemoSelection = memo.selectedRanges
    if registersUndo {
      fieldUndo.registerUndo(withTarget: self) { card in
        MainActor.assumeIsolated {
          card.restoreWords(
            name: oldName, memo: oldMemo, nameSelection: oldNameSelection,
            memoSelection: oldMemoSelection)
        }
      }
    }
    editingGroup = true
    fieldUndo.disableUndoRegistration()
    for (field, value, selection) in [
      (name, newName, nameSelection), (memo, newMemo, memoSelection),
    ] {
      if field.text != value,
        let range = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
      {
        field.replace(range, withText: value)
      }
      field.selectedRanges = selection.filter {
        $0.location <= value.utf16.count && $0.length <= value.utf16.count - $0.location
      }
    }
    fieldUndo.enableUndoRegistration()
    editingGroup = false
    updateFieldStyle()
    view.setNeedsLayout()
  }

  /// Records the history direction for reconciliation after UIKit's undo callback.
  @objc private func undoChanged(_ event: Notification) {
    guard acceptsCardInput, !followingHistory else { return }
    historyDirection = event.name == .NSUndoManagerDidUndoChange ? .undo : .redo
    scheduleFieldUpdate()
    followCaret()
  }

  var hasSelection: Bool {
    [name, memo].contains { $0.isFirstResponder && $0.selectedRanges.contains { $0.length > 0 } }
  }

  /// Moves the first responder and caret only when the card still accepts edits.
  func focus(_ field: DishCardTextView, at offset: Int? = nil) {
    guard acceptsCardInput, !composing else { return }
    guard field.becomeFirstResponder() else { return }
    field.selectedRanges = [NSRange(location: offset ?? field.text.utf16.count, length: 0)]
    layoutForInput()
  }

  /// Requests a fresh keyboard-aware layout and follows the active caret.
  private func layoutForInput() {
    view.setNeedsLayout()
    followCaret()
  }

  /// Schedules a caret reveal after the current layout pass.
  func followCaret() {
    caretUpdate?.cancel()
    caretUpdate = Task { @MainActor [weak self] in
      guard let self, !Task.isCancelled else { return }
      view.layoutIfNeeded()
      keepCaretInPaper()
    }
  }

  /// Scrolls only far enough to keep the caret or selection edge visible.
  func keepCaretInPaper() {
    if request.freezesMotion {
      for field in [name, memo] {
        field.fixtureCaret.isHidden = true
        if field.isFirstResponder, let selection = field.selectedTextRange, selection.isEmpty {
          field.fixtureCaret.frame = field.caretRect(for: selection.start)
          field.fixtureCaret.isHidden = false
        }
      }
    }
    guard let field = [name, memo].first(where: \.isFirstResponder),
      let selection = field.selectedTextRange, paper.bounds.height > 0
    else { return }
    let position: UITextPosition
    if selection.isEmpty {
      position = selection.start
    } else if let offset = field.followedOffset,
      let edge = field.position(from: field.beginningOfDocument, offset: offset)
    {
      position = edge
    } else {
      return
    }
    let target = field.convert(field.caretRect(for: position), to: paper).insetBy(
      dx: 0, dy: -Tokens.Space.space2)
    let viewport = caretViewport
    var offset = paper.contentOffset.y
    if target.minY < viewport.minY { offset += target.minY - viewport.minY }
    if target.maxY > viewport.maxY { offset += target.maxY - viewport.maxY }
    let limit = max(0, paper.contentSize.height - paper.bounds.height)
    paper.setContentOffset(CGPoint(x: 0, y: min(max(0, offset), limit)), animated: false)
  }
}
