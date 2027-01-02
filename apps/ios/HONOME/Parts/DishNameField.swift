import HONOMEDesign
import SwiftUI
import UIKit

/// The name field's paper typography and Japanese keyboard behavior.
final class DishNameField: PaperTextView {
  enum CommittedLineBreak {
    case conversionReturn(text: String, caret: Int)
    case multiline(text: String, caret: Int)
  }

  private var deferredReturn = false
  private let style = Tokens.Typography.nameField

  func configure(
    placeholder: LocalizedStringResource, returnKey: UIReturnKeyType, freezesCaret: Bool = false,
    wrapsPlaceholder: Bool = false
  ) {
    configure(
      placeholder: placeholder, freezesCaret: freezesCaret, wrapsPlaceholder: wrapsPlaceholder)
    writingToolsBehavior = .none
    returnKeyType = returnKey
  }

  func lineHeight(at textSize: DynamicTypeSize) -> CGFloat {
    style.lineHeight * style.scale(at: textSize)
  }

  func updateStyle(at textSize: DynamicTypeSize) {
    updateStyle(style, lineHeight: lineHeight(at: textSize), at: textSize)
  }

  /// Lets the input method finish conversion before routing Return or pasted lines.
  func handleReplacement(
    _ replacement: String, in ranges: [NSRange], waiting: Bool = false, done: () -> Void,
    multiline: (String, [NSRange]) -> Bool
  ) -> Bool {
    let hasLineBreak = replacement.rangeOfCharacter(from: .newlines) != nil
    let isReturn = !pasting && DishTextEdit.isSingleLineBreak(replacement)
    if markedTextRange != nil || waiting {
      if hasLineBreak { deferredReturn = isReturn }
      return true
    }
    if isReturn {
      done()
      return false
    }
    guard hasLineBreak else { return true }
    return multiline(replacement, ranges)
  }

  /// Removes only the Return used to commit conversion; the caller decides how to keep other lines.
  func takeCommittedLineBreak() -> CommittedLineBreak? {
    guard markedTextRange == nil else { return nil }
    let returnWasForConversion = deferredReturn
    deferredReturn = false
    let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    guard normalized.rangeOfCharacter(from: .newlines) != nil else { return nil }
    let beforeLast = normalized.dropLast()
    let offset = min(selectedRange.location, beforeLast.utf16.count)
    if returnWasForConversion, normalized.hasSuffix("\n"),
      beforeLast.rangeOfCharacter(from: .newlines) == nil
    {
      return .conversionReturn(text: String(beforeLast), caret: offset)
    }
    return .multiline(text: normalized, caret: offset)
  }
}
