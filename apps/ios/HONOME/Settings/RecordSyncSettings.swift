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
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var count: Int { state.unsyncedCount ?? pending.count }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(.syncSection)
        .textStyle(Tokens.Typography.name)
        .padding(.bottom, 6)
        .accessibilityIdentifier("sync.settings.section")
      Rectangle().fill(.ink).frame(height: Tokens.Line.ruleStrong)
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
            AccountAction(title: .syncNow, action: retry)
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
            AccountAction(title: .syncNow, action: retry)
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
            note: String(localized: .syncElsewhereNote), icon: .phone,
            titleID: "sync.settings.elsewhere")
          if elsewhere.muted != true, let mute {
            Button(action: mute) {
              HStack {
                Text(.syncElsewhereGone).textStyle(Tokens.Typography.body)
                Spacer()
                Image(systemName: "chevron.forward")
                  .font(.system(size: 13))
                  .foregroundStyle(.inkSecondary)
              }
              .frame(minHeight: 44)
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sync.settings.mute")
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
            AccountAction(title: .updateAppStore, action: update)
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

  private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: space(Tokens.Space.space3), content: content)
      .padding(.top, space(Tokens.Space.space3))
  }

  @ViewBuilder
  private func separator(if present: Bool) -> some View {
    if present {
      Rectangle().fill(.rule).frame(height: Tokens.Line.hairline)
        .padding(.top, space(Tokens.Space.space4))
    }
  }

  /// Draws a sync status with the same counter spacing in its title and note.
  private func summary(
    _ title: String, note: String?, icon: PaperNoticeIcon? = nil,
    caution: Bool = false, running: Bool = false, titleID: String? = nil
  ) -> some View {
    let body = Tokens.Typography.body
    let titleText = JapaneseCounter.display(title, pointSize: body.size * body.scale(at: textSize))
    let detail = Tokens.Typography.footnote
    return HStack(alignment: .top, spacing: space(Tokens.Space.space2)) {
      if let icon {
        icon.glyph(size: 15 * body.scale(at: textSize)).frame(width: 17)
          .foregroundStyle(caution ? Color.shu : .ink)
          .frame(height: body.lineHeight * body.scale(at: textSize))
      } else if running {
        spinner.frame(width: 20, height: body.lineHeight * body.scale(at: textSize))
      }
      VStack(alignment: .leading, spacing: space(Tokens.Space.space1)) {
        if let titleID {
          titleText.textStyle(body).fontWeight(.semibold)
            .accessibilityIdentifier(titleID)
        } else {
          titleText.textStyle(body).fontWeight(.semibold)
        }
        if let note {
          JapaneseCounter.display(note, pointSize: detail.size * detail.scale(at: textSize))
            .textStyle(detail).foregroundStyle(.inkSecondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder
  private var spinner: some View {
    if freezesMotion || reduceMotion {
      ZStack {
        ForEach(0..<8) { index in
          Capsule().fill(.inkSecondary)
            .frame(width: 2.2, height: 5.6)
            .opacity(1 - Double(index) / 8 * 0.75)
            .offset(y: -7)
            .rotationEffect(.degrees(Double(index) * 45))
        }
      }
    } else {
      ProgressView().controlSize(.small)
    }
  }

  @ViewBuilder private var caution: some View {
    if count > 0 {
      Caution(
        title: String(localized: .syncCautionTitle),
        note: String(localized: .syncCautionBefore) + RecordWords.count(count, .syncCautionAfter))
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
  private func space(_ value: CGFloat) -> CGFloat { Tokens.Space.scaled(value, at: textSize) }
}
