import HONOMEDesign
import SwiftUI

extension LegalDocument {
  var title: LocalizedStringResource { self == .terms ? .legalTermsTitle : .legalPrivacyTitle }
  var close: LocalizedStringResource { self == .terms ? .legalTermsClose : .legalPrivacyClose }
  var lead: LocalizedStringResource { self == .terms ? .legalTermsLead : .legalPrivacyLead }

  var sections: [(LocalizedStringResource, LocalizedStringResource?)] {
    switch self {
    case .terms:
      [
        (.legalTermsSectionsAppHeading, .legalTermsSectionsAppBody),
        (.legalTermsSectionsAccountHeading, .legalTermsSectionsAccountBody),
        (.legalTermsSectionsRecordsHeading, .legalTermsSectionsRecordsBody),
        (.legalTermsSectionsMannersHeading, .legalTermsSectionsMannersBody),
        (.legalTermsSectionsChangesHeading, .legalTermsSectionsChangesBody),
      ]
    case .privacy:
      [
        (.legalPrivacySectionsNowPart, nil),
        (.legalPrivacySectionsAccountHeading, .legalPrivacySectionsAccountBody),
        (.legalPrivacySectionsLoginHeading, .legalPrivacySectionsLoginBody),
        (.legalPrivacySectionsConsentHeading, .legalPrivacySectionsConsentBody),
        (.legalPrivacySectionsRecordsHeading, .legalPrivacySectionsRecordsBody),
        (.legalPrivacySectionsRemovedHeading, .legalPrivacySectionsRemovedBody),
        (.legalPrivacySectionsUsageHeading, .legalPrivacySectionsUsageBody),
        (.legalPrivacySectionsCrashesHeading, .legalPrivacySectionsCrashesBody),
        (.legalPrivacySectionsServerHeading, .legalPrivacySectionsServerBody),
        (.legalPrivacySectionsLaterPart, nil),
        (.legalPrivacySectionsPreferencesHeading, .legalPrivacySectionsPreferencesBody),
        (.legalPrivacySectionsStoragePart, nil),
        (.legalPrivacySectionsProvidersHeading, .legalPrivacySectionsProvidersBody),
        (.legalPrivacySectionsBackupsHeading, .legalPrivacySectionsBackupsBody),
        (.legalPrivacySectionsUsesPart, nil),
        (.legalPrivacySectionsAiHeading, .legalPrivacySectionsAiBody),
        (.legalPrivacySectionsImproveHeading, .legalPrivacySectionsImproveBody),
        (.legalPrivacySectionsOthersHeading, .legalPrivacySectionsOthersBody),
        (.legalPrivacySectionsDeletingHeading, .legalPrivacySectionsDeletingBody),
      ]
    }
  }
}

struct LegalCard: View {
  let document: LegalDocument
  let book: Bool
  let close: () -> Void
  @Environment(\.accountWindow) private var accountWindow
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    GeometryReader { geometry in
      let spread = AccountSpread(
        contentWidth: geometry.size.width, screenWidth: accountWindow?.window?.bounds.width)
      ZStack(alignment: .topTrailing) {
        if !book { Color.black.opacity(0.22).ignoresSafeArea() }
        ScrollView {
          VStack(
            alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space6, at: textSize)
          ) {
            VStack(
              alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space3, at: textSize)
            ) {
              Text(.legalDraft)
                .textStyle(Tokens.Typography.caption)
                .foregroundStyle(.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .overlay {
                  RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
                    .strokeBorder(.rule, lineWidth: Tokens.Line.hairline)
                }
              Text(document.title)
                .textStyle(Tokens.Typography.title)
                .accessibilityAddTraits(.isHeader)
              Text(document.lead)
                .textStyle(Tokens.Typography.subhead)
                .foregroundStyle(.inkSecondary)
            }
            ForEach(Array(document.sections.enumerated()), id: \.offset) { _, section in
              VStack(
                alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space2, at: textSize)
              ) {
                Text(section.0)
                  .fontWeight(section.1 == nil ? .regular : .semibold)
                  .textStyle(section.1 == nil ? Tokens.Typography.name : Tokens.Typography.heading)
                  .accessibilityAddTraits(.isHeader)
                if let body = section.1 {
                  Text(body).textStyle(Tokens.Typography.body)
                } else {
                  Rectangle().fill(.ink).frame(height: Tokens.Line.ruleStrong).accessibilityHidden(
                    true)
                }
              }
              .padding(
                .top, section.1 == nil ? Tokens.Space.scaled(Tokens.Space.space2, at: textSize) : 0)
            }
          }
          .foregroundStyle(.ink)
          .frame(maxWidth: 580, alignment: .leading)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, 52 + Tokens.Space.space2)
          .padding(.bottom, Tokens.Space.space6)
          .frame(maxWidth: .infinity, alignment: .center)
        }
        .accessibilityIdentifier("legal.scroll")
        .scrollIndicators(.hidden)
        .background { PaperBackground() }
        .overlay(alignment: .topTrailing) {
          Button(action: close) {
            Image(systemName: "xmark")
              .font(.system(size: 14, weight: .semibold))
              .frame(width: 44, height: 44)
          }
          .buttonStyle(.plain)
          .foregroundStyle(.ink)
          .glassEffect(in: .circle)
          .accessibilityLabel(Text(document.close))
          .padding(.trailing, Tokens.Space.space4)
          .padding(.top, Tokens.Space.space2)
        }
        .clipShape(.rect(topLeadingRadius: book ? 0 : 34, topTrailingRadius: book ? 0 : 34))
        .frame(width: book ? spread.right : geometry.size.width)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .ignoresSafeArea(edges: .bottom)
        .padding(.top, book ? 0 : 10)
      }
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
      .accessibilityAction(.escape, close)
    }
  }
}
