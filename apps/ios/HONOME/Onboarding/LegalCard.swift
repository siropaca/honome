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
  let book: Bool
  let close: () -> Void

  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .topTrailing) {
        Color.black.opacity(0.22).ignoresSafeArea()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
              Text(.legalDraft)
                .textStyle(Tokens.Typography.caption)
                .foregroundStyle(.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.rule, lineWidth: 1) }
              Text(document.title)
                .textStyle(Tokens.Typography.title)
                .accessibilityAddTraits(.isHeader)
              Text(document.lead)
                .textStyle(Tokens.Typography.subhead)
                .foregroundStyle(.inkSecondary)
            }
            ForEach(Array(document.sections.enumerated()), id: \.offset) { _, section in
              VStack(alignment: .leading, spacing: 7) {
                Text(section.0)
                  .textStyle(section.1 == nil ? Tokens.Typography.name : Tokens.Typography.heading)
                  .accessibilityAddTraits(.isHeader)
                if let body = section.1 {
                  Text(body).textStyle(Tokens.Typography.body)
                } else {
                  Rectangle().fill(.ink).frame(height: 1).accessibilityHidden(true)
                }
              }
            }
          }
          .foregroundStyle(.ink)
          .frame(maxWidth: 580, alignment: .leading)
          .padding(.horizontal, Tokens.Layout.screenMargin)
          .padding(.top, 56)
          .padding(.bottom, 24)
          .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollIndicators(.hidden)
        .background { PaperBackground() }
        .overlay(alignment: .topTrailing) {
          Button(action: close) {
            Image(systemName: "xmark")
              .font(.system(size: 14, weight: .semibold))
              .frame(width: 32, height: 32)
          }
          .buttonStyle(.glass)
          .accessibilityLabel(Text(document.close))
          .padding(.trailing, 14)
          .padding(.top, 8)
        }
        .clipShape(.rect(topLeadingRadius: book ? 0 : 34, topTrailingRadius: book ? 0 : 34))
        .frame(width: book ? geometry.size.width / 2 : geometry.size.width)
        .ignoresSafeArea(edges: .bottom)
        .padding(.top, book ? 0 : 10)
      }
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
    }
  }
}
