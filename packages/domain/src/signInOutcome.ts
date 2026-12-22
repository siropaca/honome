export type SignInStage =
  | 'beforeAttempt'
  | 'attempt'
  | 'google'
  | 'googleExchange'
  | 'honome'
  | 'refresh'

export type SignInEvent =
  | { readonly kind: 'preflight'; readonly connected: boolean | null }
  | {
      readonly kind: 'google'
      readonly result:
        | 'cancelledLogin'
        | 'accessDenied'
        | 'failed'
        | 'otherAccount'
    }
  | {
      readonly kind: 'network'
      readonly connected: boolean | null
      readonly error: string
    }
  | { readonly kind: 'http'; readonly status: number; readonly code?: string }
  | {
      readonly kind: 'retry'
      readonly idTokenRemainingMs: number | null
      readonly attemptRemainingMs: number | null
      readonly hasChosenAccount: boolean
    }

export type SignInOutcome =
  | 'continue'
  | 'cancelled'
  | 'failed'
  | 'offline'
  | 'lostConnection'
  | 'serverDown'
  | 'otherAccount'
  | 'update'
  | 'expired'
  | 'welcome'
  | 'refreshAccess'
  | 'retryWithSameAttempt'
  | 'retryWithLoginHint'
  | 'retryWithAccountPicker'

const disconnected = new Set([
  'notConnectedToInternet',
  'networkConnectionLost',
  'dataNotAllowed',
  'internationalRoamingOff',
])

const unreachable = new Set([
  'timedOut',
  'cannotConnectToHost',
  'cannotFindHost',
  'secureConnectionFailed',
  'badServerResponse',
])

/**
 * Maps a sign-in failure or retry to its next action. The caller retains the previous screen
 * for cancellations and supplies the Network framework's reachability and remaining lifetimes.
 * The preflight check must precede creating an attempt and presenting the Google sheet.
 */
export function signInOutcome(
  stage: SignInStage,
  event: SignInEvent,
): SignInOutcome {
  switch (event.kind) {
    case 'preflight':
      return event.connected === false ? 'offline' : 'continue'
    case 'google':
      if (event.result === 'cancelledLogin' || event.result === 'accessDenied')
        return 'cancelled'
      return event.result === 'otherAccount' ? 'otherAccount' : 'failed'
    case 'network':
      if (event.connected === false || disconnected.has(event.error)) {
        return stage === 'beforeAttempt' || stage === 'attempt'
          ? 'offline'
          : 'lostConnection'
      }
      return unreachable.has(event.error) ? 'serverDown' : 'failed'
    case 'http':
      if (
        stage === 'googleExchange' &&
        event.status >= 400 &&
        event.status < 500
      )
        return 'failed'
      if (event.status === 429 || (event.status >= 500 && event.status <= 599))
        return 'serverDown'
      if (event.status === 403 && event.code === 'client_too_old')
        return 'update'
      if (event.status === 409 && event.code === 'other_account')
        return 'otherAccount'
      if (event.status === 404 && event.code === 'account_not_found')
        return 'welcome'
      if (event.status === 401) {
        if (
          stage === 'refresh' &&
          (event.code === 'session_revoked' || event.code === 'session_expired')
        ) {
          return 'expired'
        }
        if (event.code === 'access_token_invalid') return 'refreshAccess'
      }
      return 'failed'
    case 'retry':
      if (
        stage === 'honome' &&
        event.idTokenRemainingMs !== null &&
        event.idTokenRemainingMs > 120_000 &&
        event.attemptRemainingMs !== null &&
        event.attemptRemainingMs > 0
      ) {
        return 'retryWithSameAttempt'
      }
      return event.hasChosenAccount
        ? 'retryWithLoginHint'
        : 'retryWithAccountPicker'
  }
}
