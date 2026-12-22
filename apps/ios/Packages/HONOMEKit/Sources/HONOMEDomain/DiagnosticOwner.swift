import Foundation

public struct SignInPeriod: Sendable {
  public let accountId: String
  public let startedAt: Date
  public let endedAt: Date?

  public init(accountId: String, startedAt: Date, endedAt: Date?) {
    self.accountId = accountId
    self.startedAt = startedAt
    self.endedAt = endedAt
  }
}

public struct DiagnosticOccurrence: Sendable {
  public let occurredAt: Date?
  public let startedAt: Date
  public let endedAt: Date

  public init(occurredAt: Date?, startedAt: Date, endedAt: Date) {
    self.occurredAt = occurredAt
    self.startedAt = startedAt
    self.endedAt = endedAt
  }
}

/// Attributes the report only if its full range belongs to one sign-in period.
public func diagnosticOwner(periods: [SignInPeriod], occurrence: DiagnosticOccurrence) -> String? {
  let start = occurrence.occurredAt ?? occurrence.startedAt
  let end = occurrence.occurredAt ?? occurrence.endedAt
  guard start <= end else { return nil }

  var first: SignInPeriod?
  var owner: String?
  for period in periods {
    let signIn = period.startedAt
    let signOut = period.endedAt ?? .distantFuture
    guard signIn <= signOut else { return nil }
    if first.map({ signIn < $0.startedAt }) ?? true { first = period }
    let intersects =
      start == end
      ? start >= signIn && start < signOut : start < signOut && end > signIn && signIn < signOut
    guard intersects else { continue }
    guard owner == nil, start >= signIn, end <= signOut else { return nil }
    owner = period.accountId
  }
  if let first, end < first.startedAt { return first.accountId }
  return owner
}
