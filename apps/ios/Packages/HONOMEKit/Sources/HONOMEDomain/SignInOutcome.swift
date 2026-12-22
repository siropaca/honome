public enum SignInStage: String, Codable, Sendable {
  case beforeAttempt, attempt, google, googleExchange, honome, refresh
}

public enum GoogleResult: String, Codable, Sendable {
  case cancelledLogin, accessDenied, failed, otherAccount
}

public enum SignInEvent: Sendable {
  case preflight(connected: Bool?)
  case google(GoogleResult)
  case network(connected: Bool?, error: String)
  case http(status: Int, code: String?)
  case retry(idTokenRemainingMs: Double?, attemptRemainingMs: Double?, hasChosenAccount: Bool)
}

public enum SignInOutcome: String, Codable, Sendable {
  case `continue`, cancelled, failed, offline, lostConnection, serverDown, otherAccount, update
  case expired, welcome, refreshAccess, retryWithSameAttempt, retryWithLoginHint
  case retryWithAccountPicker
}

public func signInOutcome(stage: SignInStage, event: SignInEvent) -> SignInOutcome {
  switch event {
  case .preflight(let connected):
    return connected == false ? .offline : .continue
  case .google(let result):
    switch result {
    case .cancelledLogin, .accessDenied: return .cancelled
    case .otherAccount: return .otherAccount
    case .failed: return .failed
    }
  case .network(let connected, let error):
    let disconnected = [
      "notConnectedToInternet", "networkConnectionLost", "dataNotAllowed",
      "internationalRoamingOff",
    ]
    if connected == false || disconnected.contains(error) {
      return stage == .beforeAttempt || stage == .attempt ? .offline : .lostConnection
    }
    let unreachable = [
      "timedOut", "cannotConnectToHost", "cannotFindHost", "secureConnectionFailed",
      "badServerResponse",
    ]
    return unreachable.contains(error) ? .serverDown : .failed
  case .http(let status, let code):
    if stage == .googleExchange, (400..<500).contains(status) { return .failed }
    if status == 429 || (500...599).contains(status) { return .serverDown }
    switch (status, code) {
    case (403, "client_too_old"): return .update
    case (409, "other_account"): return .otherAccount
    case (404, "account_not_found"): return .welcome
    case (401, "session_revoked"), (401, "session_expired"):
      return stage == .refresh ? .expired : .failed
    case (401, "access_token_invalid"): return .refreshAccess
    default: return .failed
    }
  case .retry(let token, let attempt, let chosen):
    if stage == .honome, let token, let attempt, token > 120_000, attempt > 0 {
      return .retryWithSameAttempt
    }
    return chosen ? .retryWithLoginHint : .retryWithAccountPicker
  }
}
