import HONOMEDesign
import SwiftUI

/// Display-only state. The store adapter supplies counts and reasons when it is connected.
nonisolated struct RecordSyncPresentation: Decodable, Equatable, Sendable {
  enum Cause: String, Decodable, Sendable {
    case offline, down, unknown

    var reason: LocalizedStringResource {
      switch self {
      case .offline: .syncOfflineWhy
      case .down: .syncDownWhy
      case .unknown: .syncUnknownWhy
      }
    }
  }

  struct Progress: Decodable, Equatable, Sendable {
    enum Kind: String, Decodable, Sendable { case done, running, waiting, stuck }
    var kind: Kind
    var cause: Cause?
    var days: Int?
  }

  struct Expired: Decodable, Equatable, Sendable { let days: Int }
  struct Elsewhere: Decodable, Equatable, Sendable {
    let count: Int
    var muted: Bool?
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

  struct Notice: Equatable, Sendable {
    enum Destination: Equatable, Sendable { case signIn, settings, update }
    let icon: PaperNoticeIcon
    let title: String
    let note: String
    var caution = false
    var destination: Destination?
  }

  func notice(pending: Int, photoDelay: DaysPhoto.State?) -> Notice? {
    if expired != nil {
      return Notice(
        icon: .person, title: String(localized: .expiredTitle), note: expiredNote(pending),
        caution: expiredLate(pending), destination: .signIn)
    }
    if progress?.kind == .stuck, pending > 0 {
      return Notice(
        icon: .caution, title: stuckTitle, note: "\(pending)" + String(localized: .syncOnlyHere),
        caution: true, destination: .settings)
    }
    if let incompatible, incompatible > 0 {
      return Notice(
        icon: .info, title: String(localized: .syncUpdateTitle),
        note: "\(incompatible)" + String(localized: .syncUpdateNote), destination: .update)
    }
    if let photos = Self.photoNotice(photoDelay) { return photos }
    if let elsewhere, elsewhere.count > 0, elsewhere.muted != true {
      return Notice(
        icon: .phone, title: "\(elsewhere.count)" + String(localized: .syncElsewhere),
        note: String(localized: .syncElsewhereShort), destination: .settings)
    }
    return nil
  }

  static func photoNotice(_ delay: DaysPhoto.State?) -> Notice? {
    guard let delay, delay.explainsDelay else { return nil }
    return Notice(
      icon: delay == .offline ? .offline : .info, title: String(localized: .syncPhotosTitle),
      note: String(localized: delay == .offline ? .syncPhotosOffline : .syncPhotosDown))
  }

  func bandStatus(question: Bool) -> LocalizedStringResource {
    if !question, expired == nil, progress?.kind == .waiting,
      progress?.cause == .offline || progress?.cause == .down
    {
      return .syncLater
    }
    return .mealUnsent
  }

  func expiredLate(_ pending: Int) -> Bool { (expired?.days ?? 0) >= 3 && pending > 0 }

  func expiredNote(_ pending: Int) -> String {
    guard pending > 0 else { return String(localized: .syncExpiredNote) }
    if expiredLate(pending) { return "\(pending)" + String(localized: .syncOnlyHere) }
    return String(localized: .syncExpiredWaitingBefore) + "\(pending)"
      + String(localized: .syncExpiredWaitingAfter)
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
    return "\(count)" + String(localized: unit) + String(localized: .syncStuck)
  }
}

/// The dismissible update for partially readable records.
struct RecordPartialUpdate: View {
  let close: () -> Void
  let update: () -> Void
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
      AccountAction(title: .updateAppStore, action: update)
        .accessibilityIdentifier("sync.update.open")
    } after: {
      EmptyView()
    }
    .overlay(alignment: .topTrailing) {
      Button(role: .close, action: close) {
        Image(.cameraCloseGlyph).renderingMode(.template).resizable()
          .frame(width: 20, height: 20)
          .frame(width: 44, height: 44)
          .foregroundStyle(.ink)
          .recordGlass()
      }
      .buttonStyle(.plain)
      .padding(.horizontal, Tokens.Layout.screenMargin)
      .padding(.top, Tokens.Space.space1)
      .accessibilityIdentifier("sync.update.close")
    }
  }
}
