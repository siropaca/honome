import HONOMEDesign
import SwiftUI

/// TextKit lays out and activates the two inline links, even when
/// they wrap with the consent text at the larger Dynamic Type sizes.
struct ConsentText: UIViewRepresentable {
  let open: (LegalDocument) -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  /// Creates the TextKit view used to lay out and tap the inline links.
  func makeUIView(context: Context) -> ConsentTextView {
    let view = ConsentTextView(usingTextLayoutManager: false)
    view.backgroundColor = .clear
    view.isScrollEnabled = false
    view.isEditable = false
    view.isSelectable = true
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.delegate = view
    return view
  }

  /// Keeps the copy and its line height in the footnote type step.
  func updateUIView(_ view: ConsentTextView, context: Context) {
    view.open = open
    let token = Tokens.Typography.footnote
    let scale = token.scale(at: textSize)
    view.setCopy(
      font: token.font.uiFont(size: token.size * scale), lineHeight: token.lineHeight * scale)
  }

  /// Measures the wrapped consent text at the width offered by the page.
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

  var open: ((LegalDocument) -> Void)?
  private var copyFont: UIFont?
  private var lineHeight: CGFloat = 0
  /// Rebuilds the attributed text when the typeface or line metrics change.
  func setCopy(font: UIFont, lineHeight: CGFloat) {
    guard font != copyFont || self.lineHeight != lineHeight else {
      return
    }
    copyFont = font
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
    let paragraph = NSMutableParagraphStyle()
    paragraph.minimumLineHeight = lineHeight
    paragraph.maximumLineHeight = lineHeight
    paragraph.lineBreakMode = .byWordWrapping
    let copy = NSMutableAttributedString()
    for part in parts {
      var attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: ink, .paragraphStyle: paragraph,
      ]
      if let doc = part.document {
        attributes[.link] = URL(string: "honome-legal://\(doc.rawValue)")
      }
      copy.append(NSAttributedString(string: part.text, attributes: attributes))
    }
    linkTextAttributes = [
      .foregroundColor: gold, .underlineStyle: NSUnderlineStyle.single.rawValue,
    ]
    attributedText = copy
  }

  /// Keeps the system's link context menu out of the consent text.
  func textView(
    _ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu
  ) -> UITextItem.MenuConfiguration? {
    nil
  }

  /// Opens the selected document in the app's legal card.
  func textView(
    _ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction
  ) -> UIAction? {
    guard case .link(let url) = textItem.content, url.scheme == "honome-legal",
      let host = url.host, let document = LegalDocument(rawValue: host)
    else { return nil }
    return UIAction { [weak self] _ in self?.open?(document) }
  }
}
