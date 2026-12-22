import Foundation
import HONOMEDomain

/// The visible controls and notice come from one snapshot, including when a choice is cancelled.
public struct AccountPresentation: Equatable, Sendable {
  public let showsRetry: Bool
  public let otherEmail: String?
  public let waitingForServer: Bool
  public let notice: AccountNotice?
  public let strip: SignInNotice?

  public init(_ state: AccountState, dismissedNotice: UUID? = nil) {
    if case .tabs(let event) = state.underlyingPhase { strip = event } else { strip = nil }
    waitingForServer = state.signInProgress?.stage == .honome
    let outcome: SignInOutcome? =
      switch state.underlyingPhase {
      case .welcome(.signIn(let outcome)), .expired(let outcome?, _): outcome
      default: nil
      }
    showsRetry = outcome == .lostConnection || outcome == .serverDown
    if case .expired(.otherAccount, let chosen) = state.underlyingPhase, !waitingForServer {
      otherEmail = chosen
    } else {
      otherEmail = nil
    }
    notice = !waitingForServer && state.notice?.id != dismissedNotice ? state.notice : nil
  }
}
