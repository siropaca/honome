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
        (.legalPrivacySectionsConsentHeading, .legalPrivacySectionsConsentBody),
        (.legalPrivacySectionsCrashesHeading, .legalPrivacySectionsCrashesBody),
        (.legalPrivacySectionsServerHeading, .legalPrivacySectionsServerBody),
        (.legalPrivacySectionsLaterPart, nil),
        (.legalPrivacySectionsRecordsHeading, .legalPrivacySectionsRecordsBody),
        (.legalPrivacySectionsUsageHeading, .legalPrivacySectionsUsageBody),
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
  let close: () -> Void

  var body: some View {
    GeometryReader { geometry in
      let top = max(22, geometry.size.height * 0.12)
      ZStack(alignment: .bottom) {
        Color.black.opacity(0.46).ignoresSafeArea()
        ScrollView {
          VStack(alignment: .leading, spacing: 17) {
            Text(.legalDraft)
              .textStyle(Tokens.Typography.footnote)
              .foregroundStyle(.inkSecondary)
            Text(document.title)
              .textStyle(Tokens.Typography.titleLarge)
              .accessibilityAddTraits(.isHeader)
            Text(document.lead).textStyle(Tokens.Typography.body)
            ForEach(Array(document.sections.enumerated()), id: \.offset) { _, section in
              VStack(alignment: .leading, spacing: 7) {
                Text(section.0).font(.headline).accessibilityAddTraits(.isHeader)
                if let body = section.1 { Text(body).textStyle(Tokens.Typography.body) }
              }
            }
          }
          .foregroundStyle(.ink)
          .frame(maxWidth: 580, alignment: .leading)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, 49)
          .padding(.bottom, 24)
          .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(.paper)
        .overlay(alignment: .topTrailing) {
          Button(role: .close, action: close)
            .buttonStyle(.glass)
            .accessibilityLabel(Text(document.close))
            .padding(12)
        }
        .clipShape(.rect(topLeadingRadius: 28, topTrailingRadius: 28))
        .frame(maxWidth: 650)
        .padding(.top, top)
      }
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
    }
  }
}
