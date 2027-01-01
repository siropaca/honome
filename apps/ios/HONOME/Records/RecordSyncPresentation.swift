import HONOMEAccount
import HONOMEDesign
import SwiftUI

/// Display-only state. The store adapter supplies counts and reasons when it is connected.
nonisolated struct RecordSyncPresentation: Decodable, Equatable, Sendable {
  enum Cause: String, Decodable, Sendable {
    case offline, down, unknown

    /// Maps the sync worker’s failure reason to the visible explanation.
    init(_ reason: RecordSyncFailureReason) {
      switch reason {
      case .offline: self = .offline
      case .service: self = .down
      case .unknown: self = .unknown
      }
    }

    var reason: LocalizedStringResource {
      switch self {
      case .offline: .syncOfflineWhy
      case .down: .syncDownWhy
      case .unknown: .syncUnknownWhy
      }
    }
  }

  struct Progress: Decodable, Equatable, Sendable {
    enum Kind: String, Decodable, Sendable {
      case restoring, done, running, waiting, stuck

      /// Maps the policy’s progress to the display state.
      init(_ progress: RecordSyncDisplayPolicy.Progress) {
        switch progress {
        case .restoring: self = .restoring
        case .done: self = .done
        case .running: self = .running
        case .waiting: self = .waiting
        case .stuck: self = .stuck
        }
      }
    }
    var kind: Kind
    var cause: Cause?
    var days: Int?
  }

  struct Expired: Decodable, Equatable, Sendable { let days: Int }
  struct Elsewhere: Decodable, Equatable, Sendable {
    let count: Int
    var muted: Bool?
    var visibleCount: Int?
  }

  let total: Int
  var progress: Progress?
  var expired: Expired?
  var removed: Int?
  var elsewhere: Elsewhere?
  var incompatible: Int?
  var listDelay: Cause?
  var unsavedLost: Bool?
  var asksElsewhere: Bool?
  var canChangePhone: Bool?
  var unsyncedCount: Int?
  var allowsRetry: Bool?
  var liveNotice: RecordSyncDisplayPolicy.Notice? = nil
  var saysSyncLater: Bool? = nil

  private enum CodingKeys: String, CodingKey {
    case total, progress, expired, removed, elsewhere, incompatible, listDelay, unsavedLost
    case asksElsewhere, canChangePhone, unsyncedCount, allowsRetry
  }

  struct Notice: Equatable, Sendable {
    enum Destination: Equatable, Sendable { case signIn, settings, update }
    let icon: HonomeIconName
    let title: String
    let note: String
    var caution = false
    var destination: Destination?
  }

  /// Formats the active sync notice for the day list.
  func notice(pending: Int, photoDelay: DaysPhoto.State?) -> Notice? {
    let pending = unsyncedCount ?? pending
    let selection =
      unsyncedCount != nil ? liveNotice : exampleNotice(pending: pending, photoDelay: photoDelay)
    switch selection {
    case .expired(let caution):
      return Notice(
        icon: .person, title: String(localized: .expiredTitle), note: expiredNote(pending),
        caution: caution, destination: .signIn)
    case .stalled:
      return Notice(
        icon: .caution, title: stuckTitle, note: RecordWords.count(pending, .syncOnlyHere),
        caution: true, destination: .settings)
    case .update:
      return Notice(
        icon: .info, title: String(localized: .syncUpdateTitle),
        note: RecordWords.count(incompatible ?? 0, .syncUpdateNote), destination: .update)
    case .photoDelay:
      return Self.photoNotice(photoDelay)
    case .otherPhone:
      return Notice(
        icon: .iphone,
        title: RecordWords.count(elsewhere?.visibleCount ?? elsewhere?.count ?? 0, .syncElsewhere),
        note: String(localized: .syncElsewhereShort), destination: .settings)
    case nil:
      return nil
    }
  }

  /// Selects the notice for a fixed route with no live policy.
  private func exampleNotice(
    pending: Int, photoDelay: DaysPhoto.State?
  ) -> RecordSyncDisplayPolicy.Notice? {
    if expired != nil { return .expired(caution: expiredLate(pending)) }
    if progress?.kind == .stuck, pending > 0 { return .stalled }
    if let incompatible, incompatible > 0 { return .update }
    if photoDelay?.explainsDelay == true { return .photoDelay }
    if let elsewhere, elsewhere.count > 0, elsewhere.muted != true {
      return .otherPhone
    }
    return nil
  }

  /// Explains a photo delay when the current reason can be shown.
  static func photoNotice(_ delay: DaysPhoto.State?) -> Notice? {
    guard let delay, delay.explainsDelay else { return nil }
    return Notice(
      icon: delay == .offline ? .wifiOff : .info, title: String(localized: .syncPhotosTitle),
      note: String(localized: delay == .offline ? .syncPhotosOffline : .syncPhotosDown))
  }

  /// Chooses the strip’s sync copy for the current recording state.
  func bandStatus(question: Bool) -> LocalizedStringResource {
    guard !question, expired == nil else { return .mealUnsent }
    let later =
      saysSyncLater
      ?? (progress?.kind == .waiting
        && (progress?.cause == .offline || progress?.cause == .down))
    return later ? .syncLater : .mealUnsent
  }

  /// Checks whether an expired session calls for the stronger notice.
  func expiredLate(_ pending: Int) -> Bool {
    if case .expired(let caution) = liveNotice { return caution }
    return (expired?.days ?? 0) >= 3 && pending > 0
  }

  /// Describes what remains to sync while the session is expired.
  func expiredNote(_ pending: Int) -> String {
    guard pending > 0 else { return String(localized: .syncExpiredNote) }
    if expiredLate(pending) { return RecordWords.count(pending, .syncOnlyHere) }
    return String(localized: .syncExpiredWaitingBefore)
      + RecordWords.count(pending, .syncExpiredWaitingAfter)
  }

  var stuckTitle: String {
    let days = progress?.days ?? 0
    let count: Int
    let unit: LocalizedStringResource
    if days >= 60 {
      (count, unit) = (days / 30, .syncMonths)
    } else if days >= 7 {
      (count, unit) = (days / 7, .syncWeeks)
    } else {
      (count, unit) = (days, .syncDays)
    }
    return RecordWords.count(count, unit) + String(localized: .syncStuck)
  }
}

/// The dismissible update for partially readable records.
struct RecordPartialUpdate: View {
  let close: () -> Void
  let update: (() -> Void)?
  let version: String

  var body: some View {
    AccountCover {
      CoverHeading(title: .updateTitle, message: .updateBody)
    } details: { _ in
      EmptyView()
    } near: { _ in
      VStack(alignment: .leading, spacing: 2) {
        Text(.updateCurrent)
          .textStyle(Tokens.Typography.footnote)
          .foregroundStyle(.inkSecondary)
        Text(verbatim: version)
          .textStyle(Tokens.Typography.body)
          .monospacedDigit()
      }
    } actions: {
      if let update {
        WideButton(title: Text(.updateAppStore), action: update)
          .accessibilityIdentifier("sync.update.open")
      }
    } after: {
      EmptyView()
    }
    .overlay(alignment: .topTrailing) {
      RoundGlassButton(icon: .close, role: .close, action: close)
        .padding(.horizontal, Tokens.Layout.screenMargin)
        .padding(.top, Tokens.Space.space1)
        .accessibilityIdentifier("sync.update.close")
    }
  }
}
