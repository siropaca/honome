import HONOMEDesign
import SwiftUI

/// The sync section at the top of Settings. Actions are supplied by the enclosing window.
struct RecordSyncSettings: View {
  let state: RecordSyncPresentation
  let pending: [RecordMealPrint]
  var previewsSignIn = false
  var freezesMotion = false
  var signIn: (() -> Void)?
  var retry: (() -> Void)?
  var update: (() -> Void)?
  var mute: (() -> Void)?
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.colorScheme) private var scheme

  private var count: Int { state.unsyncedCount ?? pending.count }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SectionHeading(title: Text(.syncSection), identifier: "sync.settings.section")
      if state.expired != nil {
        section {
          summary(
            String(localized: .expiredTitle), note: state.expiredNote(count), icon: .person,
            caution: state.expiredLate(count))
          caution
          if signIn != nil || previewsSignIn {
            GoogleButton(title: .expiredGoogle, light: scheme == .dark) { signIn?() }
              .disabled(signIn == nil)
              .accessibilityIdentifier("sync.settings.signIn")
          }
          prints
        }
      } else if state.progress?.kind == .stuck || state.progress?.kind == .waiting
        || (state.progress?.kind == .done && count > 0)
      {
        section {
          summary(
            waitingTitle, note: waitingReason,
            icon: stuckWithPending ? .caution : .info, caution: stuckWithPending)
          caution
          if state.progress?.cause == .unknown, state.allowsRetry != false, let retry {
            WideButton(title: Text(.syncNow), action: retry)
              .accessibilityIdentifier("sync.settings.retry")
          }
          prints
        }
      } else if state.progress?.kind == .running {
        section {
          summary(runningTitle, note: String(localized: .syncSyncingNote), running: true)
        }
      } else if state.progress?.kind == .restoring {
        section {
          summary(
            String(localized: .stripRestoring), note: waitingReason,
            running: waitingReason == nil)
          if state.allowsRetry == true, let retry {
            WideButton(title: Text(.syncNow), action: retry)
              .accessibilityIdentifier("sync.settings.retry")
          }
        }
      } else if state.progress?.kind == .done
        || (state.elsewhere == nil && state.incompatible == nil)
      {
        section {
          summary(
            state.total > 0
              ? RecordWords.count(state.total, .syncDone) : String(localized: .syncDoneNone),
            note: state.canChangePhone == true && state.total > 0
              ? String(localized: .syncDoneNote) : nil,
            icon: .check
          )
          .accessibilityIdentifier("sync.settings.done")
        }
      }
      if let elsewhere = state.elsewhere, elsewhere.count > 0 {
        separator(if: hasProgress)
        section {
          summary(
            RecordWords.count(elsewhere.count, .syncElsewhere),
            note: String(localized: .syncElsewhereNote), icon: .iphone,
            titleID: "sync.settings.elsewhere")
          if elsewhere.muted != true, let mute {
            OpeningRow(compact: true, identifier: "sync.settings.mute", action: mute) {
              Text(.syncElsewhereGone).textStyle(Tokens.Typography.body)
            }
          }
        }
      }
      if let incompatible = state.incompatible, incompatible > 0 {
        separator(if: hasProgress || state.elsewhere != nil)
        section {
          summary(
            String(localized: .syncUpdateTitle),
            note: RecordWords.count(incompatible, .syncUpdateNote), icon: .info)
          if let update {
            WideButton(title: Text(.updateAppStore), action: update)
              .accessibilityIdentifier("sync.settings.update")
          }
        }
      }
    }
  }

  private var hasProgress: Bool { state.progress != nil || state.expired != nil }
  private var stuckWithPending: Bool { state.progress?.kind == .stuck && count > 0 }

  private var waitingReason: String? {
    if let reason = state.progress?.cause?.reason { return String(localized: reason) }
    return state.unsyncedCount == nil ? String(localized: .syncOfflineWhy) : nil
  }

  private var runningTitle: String {
    if count == 0, let removed = state.removed, removed > 0 {
      return String(localized: .syncRemovedWaitingBefore) + RecordWords.count(removed, .syncSyncing)
    }
    return RecordWords.count(count, .syncSyncing)
  }

  private var waitingTitle: String {
    if count == 0, let removed = state.removed, removed > 0 {
      return String(localized: .syncRemovedWaitingBefore)
        + RecordWords.count(removed, .syncWaitingTitle)
    }
    return stuckWithPending ? state.stuckTitle : RecordWords.count(count, .syncWaitingTitle)
  }

  /// Gives each sync state the same space above and between its content.
  private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: space(Tokens.Space.space3), content: content)
      .padding(.top, space(Tokens.Space.space3))
  }

  /// Separates the sync reasons that can be shown together.
  @ViewBuilder
  private func separator(if present: Bool) -> some View {
    if present {
      PaperRule()
        .padding(.top, space(Tokens.Space.space4))
    }
  }

  /// Draws a sync status with the same counter spacing in its title and note.
  private func summary(
    _ title: String, note: String?, icon: HonomeIconName? = nil,
    caution: Bool = false, running: Bool = false, titleID: String? = nil
  ) -> some View {
    NoticeRow(
      icon: icon, title: title, note: note, caution: caution,
      inline: true, waiting: running, freezesMotion: freezesMotion, titleID: titleID)
  }

  @ViewBuilder private var caution: some View {
    if count > 0 {
      NoticeRow(
        icon: .caution, title: String(localized: .syncCautionTitle),
        note: String(localized: .syncCautionBefore) + RecordWords.count(count, .syncCautionAfter),
        caution: true)
    }
  }

  @ViewBuilder private var prints: some View {
    if !pending.isEmpty {
      VStack(alignment: .leading, spacing: space(Tokens.Space.space2)) {
        Text(.syncWaiting).textStyle(Tokens.Typography.footnote).foregroundStyle(.inkSecondary)
        ScrollView(.horizontal) {
          let gap = Tokens.Layout.printGap
          let edge = max(1, (printWidth - gap * 4) / 4.5)
          LazyHStack(spacing: gap) {
            ForEach(pending) { print in
              RecordMealImage(print: print, pixels: 512)
                .frame(width: edge, height: edge)
                .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
            }
          }
        }
        .scrollIndicators(.hidden)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.width
        } action: {
          printWidth = $0
        }
        .accessibilityIdentifier("sync.settings.pending")
      }
    }
  }

  @State private var printWidth: CGFloat = 360
  /// Grows settings spacing with the reading size.
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
