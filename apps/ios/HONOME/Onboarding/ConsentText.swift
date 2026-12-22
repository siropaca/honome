import HONOMEDesign
import SwiftUI

struct ConsentFocus: Equatable {
  let document: LegalDocument
  let event = UUID()
}

/// TextKit gives the two inline links their own activation and focus rectangles, even when
/// they wrap with the consent text at the larger Dynamic Type sizes.
struct ConsentText: UIViewRepresentable {
  let focus: ConsentFocus?
  var compact = true
  var onFocus: (UUID) -> Void = { _ in }
  let open: (LegalDocument) -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  func makeUIView(context: Context) -> ConsentTextView {
    let view = ConsentTextView(usingTextLayoutManager: false)
    view.backgroundColor = .clear
    view.isScrollEnabled = false
    view.isEditable = false
    view.isSelectable = true
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.delegate = view
    view.isAccessibilityElement = false
    return view
  }

  func updateUIView(_ view: ConsentTextView, context: Context) {
    view.open = open
    view.pendingFocus = focus
    view.onFocus = onFocus
    let token = Tokens.Typography.footnote
    let scale = token.scale(at: textSize)
    view.setCopy(size: token.size * scale, lineHeight: (compact ? 18 : token.lineHeight) * scale)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: ConsentTextView, context: Context)
    -> CGSize?
  {
    guard let width = proposal.width, width > 0 else { return nil }
    let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    return CGSize(width: width, height: height.rounded(.up))
  }
}

final class ConsentTextView: UITextView, UITextViewDelegate {
  private struct Part {
    let text: String
    let document: LegalDocument?
  }

  private final class Link: UIAccessibilityElement {
    var action: (() -> Void)?
    override func accessibilityActivate() -> Bool {
      guard let action else { return false }
      action()
      return true
    }
  }

  var open: ((LegalDocument) -> Void)?
  var pendingFocus: ConsentFocus? {
    didSet { if oldValue != pendingFocus { setNeedsLayout() } }
  }
  var onFocus: ((UUID) -> Void)?
  private var lastFocus: UUID?
  private var pointSize: CGFloat = 0
  private var lineHeight: CGFloat = 0
  private var elements: [(range: NSRange, document: LegalDocument?, item: UIAccessibilityElement)] =
    []

  func setCopy(size: CGFloat, lineHeight: CGFloat) {
    guard size != pointSize || self.lineHeight != lineHeight else {
      return
    }
    pointSize = size
    self.lineHeight = lineHeight
    let parts: [Part] = [
      .init(text: String(localized: .welcomeConsentBefore), document: nil),
      .init(text: String(localized: .legalTermsTitle), document: .terms),
      .init(text: String(localized: .welcomeConsentAnd), document: nil),
      .init(text: String(localized: .legalPrivacyTitle), document: .privacy),
      .init(text: String(localized: .welcomeConsentAfter), document: nil),
    ]
    let dark = UITraitCollection(userInterfaceStyle: .dark)
    let ink = UIColor(resource: .inkSecondary).resolvedColor(with: dark)
    let gold = UIColor(resource: .gold).resolvedColor(with: dark)
    let font = UIFont.systemFont(ofSize: size)
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    paragraph.lineBreakMode = .byWordWrapping
    let copy = NSMutableAttributedString()
    elements.removeAll()
    for part in parts {
      var attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: ink, .paragraphStyle: paragraph,
      ]
      let location = copy.length
      let element: UIAccessibilityElement
      if let doc = part.document {
        attributes[.link] = URL(string: "honome-legal://\(doc.rawValue)")
        let link = Link(accessibilityContainer: self)
        link.accessibilityTraits = .link
        link.action = { [weak self] in self?.open?(doc) }
        element = link
      } else {
        element = UIAccessibilityElement(accessibilityContainer: self)
        element.accessibilityTraits = .staticText
      }
      element.accessibilityLabel = part.text
      copy.append(NSAttributedString(string: part.text, attributes: attributes))
      elements.append(
        (NSRange(location: location, length: copy.length - location), part.document, element))
    }
    linkTextAttributes = [
      .foregroundColor: gold, .underlineStyle: NSUnderlineStyle.single.rawValue,
    ]
    attributedText = copy
    accessibilityElements = elements.map(\.item)
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 else { return }
    layoutManager.ensureLayout(for: textContainer)
    for element in elements {
      let glyphs = layoutManager.glyphRange(
        forCharacterRange: element.range, actualCharacterRange: nil)
      element.item.accessibilityFrameInContainerSpace = layoutManager.boundingRect(
        forGlyphRange: glyphs, in: textContainer)
    }
    if let pendingFocus, lastFocus != pendingFocus.event,
      let target = elements.first(where: { $0.document == pendingFocus.document })?.item
    {
      lastFocus = pendingFocus.event
      Task { @MainActor [weak self] in
        guard let self, self.window != nil, self.pendingFocus == pendingFocus else { return }
        if UIAccessibility.isVoiceOverRunning {
          UIAccessibility.post(notification: .layoutChanged, argument: target)
        }
        self.onFocus?(pendingFocus.event)
      }
    }
  }

  func textView(
    _ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu
  ) -> UITextItem.MenuConfiguration? {
    nil
  }

  func textView(
    _ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction
  ) -> UIAction? {
    guard case .link(let url) = textItem.content, url.scheme == "honome-legal",
      let host = url.host, let document = LegalDocument(rawValue: host)
    else { return nil }
    return UIAction { [weak self] _ in self?.open?(document) }
  }
}
