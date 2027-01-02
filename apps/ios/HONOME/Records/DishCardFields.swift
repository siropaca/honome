import HONOMEDesign
import SwiftUI
import UIKit

extension DishCardController {
  /// Applies the shared field colors and connects native text input to the draft.
  func setupFields() {
    name.configure(
      placeholder: .dishNameAdd, returnKey: .next, freezesCaret: request.freezesMotion)
    memo.configure(
      placeholder: request.mealMemo == nil ? .dishMemoAdd : .daysMemoAdd,
      freezesCaret: request.freezesMotion)
    for field in [name, memo] {
      field.sharedUndo = fieldUndo
      field.delegate = self
    }
    name.text = draft.name
    name.accessibilityIdentifier = "record.dish.nameInput"
    memo.text = draft.memo
    memo.allowedWritingToolsResultOptions = .plainText
    memo.accessibilityIdentifier =
      request.mealMemo == nil ? "record.dish.memoInput" : "days.memo.input"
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

  func memoLineHeight() -> CGFloat {
    Tokens.Typography.body.lineHeight * Tokens.Typography.body.scale(at: appearance.textSize)
  }

  /// Updates type and line layout without disturbing an active composition.
  func updateFieldStyle() {
    guard !composing else { return }
    name.updateStyle(at: appearance.textSize)
    memo.updateStyle(Tokens.Typography.body, lineHeight: memoLineHeight(), at: appearance.textSize)
  }

  func textView(
    _ textView: UITextView, shouldChangeTextInRanges ranges: [NSValue], replacementText text: String
  ) -> Bool {
    if editingGroup { return true }
    guard acceptsCardInput else { return false }
    guard textView === name else { return true }
    return name.handleReplacement(
      text, in: ranges.map(\.rangeValue), waiting: memoComposing,
      done: { focus(memo, at: memo.text.utf16.count) },
      multiline: { changeName($0, in: $1) })
  }

  /// Applies the card's policy for a pasted name and memo as one edit.
  @discardableResult
  private func changeName(
    _ replacement: String, in ranges: [NSRange], committedCaret: Int? = nil,
    registersUndo: Bool = true
  ) -> Bool {
    switch DishTextEdit.nameChange(
      name: name.text, memo: memo.text, ranges: ranges, replacement: replacement)
    {
    case .system, .focusMemo: return true
    case .replaceName(let newName, let offset):
      restoreWords(
        name: newName, memo: memo.text,
        nameSelection: [NSRange(location: committedCaret ?? offset, length: 0)],
        memoSelection: memo.selectedRanges, registersUndo: registersUndo)
      if committedCaret == nil { scheduleFieldUpdate() }
    case .split(let newName, let newMemo, let offset):
      applyPaste(
        name: newName, memo: newMemo, offset: offset,
        moveFocus: committedCaret == nil || (registersUndo && name.isFirstResponder),
        registersUndo: registersUndo)
    }
    return false
  }

  /// Starts following the active field as the keyboard opens.
  func textViewDidBeginEditing(_ textView: UITextView) {
    (textView as? PaperTextView)?.trackSelection()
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
    (textView as? PaperTextView)?.refreshHint()
    view.setNeedsLayout()
    scheduleFieldUpdate()
  }

  /// Follows the active selection edge and queues the new caret position.
  func textViewDidChangeSelection(_ textView: UITextView) {
    (textView as? PaperTextView)?.trackSelection()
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
    let availabilityChanged = canFinish(lastReported) != canFinish(draft)
    lastReported = draft
    if fillChanged || availabilityChanged { refreshButtons() }
    draftWrites.submit(draft, write: request.draftChanged)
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
    guard let change = name.takeCommittedLineBreak() else { return }
    switch change {
    case .conversionReturn(let text, let caret):
      restoreWords(
        name: text, memo: memo.text,
        nameSelection: [NSRange(location: caret, length: 0)], memoSelection: memo.selectedRanges,
        registersUndo: registersUndo)
    case .multiline(let text, let caret):
      changeName(
        text, in: [NSRange(location: 0, length: name.text.utf16.count)], committedCaret: caret,
        registersUndo: registersUndo)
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
  func focus(_ field: PaperTextView, at offset: Int? = nil) {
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
