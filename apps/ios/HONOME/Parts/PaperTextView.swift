import HONOMEDesign
import SwiftUI
import UIKit

/// TextKit geometry shared by the name and memo fields on paper.
class PaperTextView: UITextView {
  private let hint = UILabel()
  private var hintHeight: CGFloat = 0
  weak var sharedUndo: UndoManager?
  var emptyBackspace: () -> Bool = { false }
  private(set) var pasting = false
  let fixtureCaret = UIView()
  var showsFixtureEndCaret = false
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

  func configure(
    placeholder: LocalizedStringResource, freezesCaret: Bool, wrapsPlaceholder: Bool = false
  ) {
    backgroundColor = .clear
    isScrollEnabled = false
    contentInsetAdjustmentBehavior = .never
    textContainerInset = .zero
    textContainer.lineFragmentPadding = 0
    textContainer.heightTracksTextView = false
    textLayoutManager?.usesFontLeading = false
    allowsEditingTextAttributes = false
    tintColor = freezesCaret ? .clear : UIColor(resource: .gold)
    hint.text = String(localized: placeholder)
    hint.numberOfLines = wrapsPlaceholder ? 0 : 1
    hint.textColor = UIColor(resource: .inkPlaceholder)
    hint.isUserInteractionEnabled = false
    if freezesCaret {
      fixtureCaret.backgroundColor = UIColor(resource: .gold)
      fixtureCaret.isHidden = true
      fixtureCaret.isUserInteractionEnabled = false
      fixtureCaret.layer.zPosition = 1
      addSubview(fixtureCaret)
    }
    // The placeholder also sits above the caret in the frozen fixtures.
    hint.layer.zPosition = fixtureCaret.layer.zPosition
    addSubview(hint)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    hint.frame = CGRect(x: 0, y: 0, width: bounds.width, height: placeholderHeight(bounds.width))
    if showsFixtureEndCaret { layoutFixtureEndCaret() }
  }

  /// Measures the frozen cursor after TextKit has the displayed width, not a sizing proposal.
  private func layoutFixtureEndCaret() {
    fixtureCaret.isHidden = !isFirstResponder || bounds.width <= 0
    guard !fixtureCaret.isHidden else { return }
    if textContainer.size.width != bounds.width {
      textContainer.size.width = bounds.width
    }
    if let layout = textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
    fixtureCaret.frame = caretRect(for: endOfDocument)
  }

  private func placeholderHeight(_ width: CGFloat) -> CGFloat {
    guard hint.numberOfLines == 0, let font = hint.font, width > 0 else { return hintHeight }
    let height = hint.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    return max(hintHeight, (height / font.lineHeight).rounded() * hintHeight)
  }

  func refreshHint() {
    hint.isHidden = !(text ?? "").isEmpty
  }

  /// Updates TextKit's fixed line height without disturbing a marked range or selection.
  func updateStyle(_ token: TextStyleToken, lineHeight: CGFloat, at textSize: DynamicTypeSize) {
    guard markedTextRange == nil else { return }
    let font = token.uiFont(at: textSize)
    hint.font = font
    hintHeight = lineHeight
    refreshHint()
    setNeedsLayout()
    guard self.font != font || textColor != UIColor(resource: .ink) else { return }
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: UIColor(resource: .ink), .paragraphStyle: paragraph,
      // TextKit puts the fixed line height's extra space above the glyphs.
      .baselineOffset: (lineHeight - font.pointSize) / 2,
    ]
    let selected = selectedRanges
    self.font = font
    textColor = UIColor(resource: .ink)
    textStorage.setAttributes(attributes, range: NSRange(location: 0, length: textStorage.length))
    typingAttributes = attributes
    selectedRanges = selected
  }

  /// Reserves whole lines of the paper and includes an empty line at the end of the memo.
  func measuredHeight(width: CGFloat, lineHeight: CGFloat) -> CGFloat {
    guard let text = self.text, !text.isEmpty, let font = self.font else {
      return max(lineHeight, placeholderHeight(width))
    }
    if let layout = self.textLayoutManager {
      if self.textContainer.size.width != width {
        self.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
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

}
