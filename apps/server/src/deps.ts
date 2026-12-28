import type { ErrorCode } from '@honome/api'
import type { PhotoStore } from './records/photo-store.ts'

export interface Sql {
  /** Runs a parameterized statement and returns its rows. */
  query<Row extends object = Record<string, never>>(
    statement: string,
    parameters?: readonly unknown[],
  ): Promise<Row[]>
}

export interface Db extends Sql {
  /** Commits on success and rolls back if the callback throws. */
  transaction<Result>(work: (sql: Sql) => Promise<Result>): Promise<Result>
}

export interface Clock {
  /** Returns the current wall clock in milliseconds. */
  now(): number
  /** Waits for the given duration. Used by development fault injection. */
  sleep(milliseconds: number): Promise<void>
}

export interface Random {
  /** Returns cryptographically random bytes. */
  bytes(length: number): Uint8Array<ArrayBuffer>
  /** Generates an account or request ID. */
  uuid(): string
}

export interface GoogleIdentity {
  subject: string
  email: string
  nonce: string
  clientId: string
}

export interface GoogleVerifier {
  /** Verifies the signature, issuer, audience and claims. */
  verify(token: string): Promise<GoogleIdentity>
}

export type ServerConfig = {
  updateUrl: string | null
} & (
  | { environment: 'production' }
  | { environment: 'development'; adminToken?: string }
)

export interface LogEntry {
  event?: 'record_rejection' | 'daily_cleanup'
  completed?: number
  time: string
  requestId?: string
  route: string
  method?: string
  status: number
  durationMs: number
  code?: ErrorCode
  accountId?: string
  platform?: 'ios'
  build?: number
  channel?: 'direct' | 'store'
  colo?: string
  ip?: string
}

export interface RateLimiter {
  /** Charges the selected rate limit budget. */
  allow(
    bucket:
      | 'auth'
      | 'diagnostics'
      | 'recordRead'
      | 'recordWrite'
      | 'photoTransfer'
      | 'photoPreview'
      | 'usage',
    key: string,
  ): Promise<boolean>
}

export interface Deps {
  db: Db
  photos?: PhotoStore
  clock: Clock
  random: Random
  config: ServerConfig
  google: GoogleVerifier
  logger: (entry: LogEntry) => void
  rateLimiter: RateLimiter
}

export const systemClock: Clock = {
  now: () => Date.now(),
  sleep: (milliseconds) =>
    new Promise((resolve) => setTimeout(resolve, milliseconds)),
}

export const systemRandom: Random = {
  bytes: (length) => crypto.getRandomValues(new Uint8Array(length)),
  uuid: () => crypto.randomUUID(),
}
