/** The three fields that tie a remembered account to a keychain session. */
export interface SessionOwner {
  readonly accountId: string
  readonly sessionId: string
  readonly generation: number
}

export type LaunchDatabase =
  | { readonly state: 'missing' }
  | { readonly state: 'unreadable' }
  | {
      readonly state: 'ready'
      readonly account: SessionOwner | null
      readonly status: {
        readonly build: number
        readonly verdict: 'ok' | 'too_old'
      } | null
    }

export interface LaunchInput {
  readonly protectedDataAvailable: boolean
  readonly build: number
  readonly database: LaunchDatabase
  readonly session: SessionOwner | null
}

export interface LaunchDecision {
  readonly phase: 'launching' | 'welcome' | 'update' | 'tabs' | 'expired'
  readonly database:
    | 'keep'
    | 'create'
    | 'quarantineAndCreate'
    | 'quarantineAndRestoreAccount'
  readonly keychain: 'keep' | 'clearAll' | 'queueRevocation'
}

/** Decides what to show at launch and which local repairs may be performed, in table order. */
export function launchDecision(input: LaunchInput): LaunchDecision {
  const { protectedDataAvailable, database, build, session } = input
  if (!protectedDataAvailable) {
    return { phase: 'launching', database: 'keep', keychain: 'keep' }
  }
  if (database.state === 'missing') {
    return { phase: 'welcome', database: 'create', keychain: 'clearAll' }
  }
  if (database.state === 'unreadable') {
    return session
      ? {
          phase: 'tabs',
          database: 'quarantineAndRestoreAccount',
          keychain: 'keep',
        }
      : { phase: 'welcome', database: 'quarantineAndCreate', keychain: 'keep' }
  }

  const { account, status } = database
  if (status?.verdict === 'too_old' && status.build === build) {
    return { phase: 'update', database: 'keep', keychain: 'keep' }
  }
  if (
    account &&
    session &&
    account.accountId === session.accountId &&
    account.sessionId === session.sessionId &&
    account.generation === session.generation
  ) {
    return { phase: 'tabs', database: 'keep', keychain: 'keep' }
  }
  return {
    phase: account ? 'expired' : 'welcome',
    database: 'keep',
    keychain: session ? 'queueRevocation' : 'keep',
  }
}
