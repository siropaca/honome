import { session } from '@honome/api'
import type { infer as Infer } from 'zod'
import type { Deps, Sql } from '../deps.ts'
import { fail } from '../errors.ts'
import { day, hex, minute, randomSecret, sha256, timeId } from './tokens.ts'

type SessionResponse = Infer<typeof session>
type SessionReason = 'signout' | 'reuse' | 'superseded' | 'operator'

/** Records a session and issues its first pair of opaque tokens. */
export async function createSession(
  sql: Sql,
  deps: Deps,
  options: {
    accountId: string
    identityId: string
    intent: 'welcome' | 'reauth'
    build: number
    clientId: string
    now: number
  },
): Promise<SessionResponse> {
  const id = timeId(options.now, deps.random)
  const now = new Date(options.now)
  await sql.query(
    `insert into sessions (id, account_id, identity_id, intent, platform, app_build, oauth_client_id,
       created_at, last_used_at, idle_expires_at)
     values ($1, $2, $3, $4, 'ios', $5, $6, $7, $7, $8)`,
    [
      id,
      options.accountId,
      options.identityId,
      options.intent,
      options.build,
      options.clientId,
      now,
      new Date(options.now + 365 * day),
    ],
  )
  return issueTokens(sql, deps, id, options.now)
}

/** Returns a new token pair while storing only its digests. */
async function issueTokens(
  sql: Sql,
  deps: Deps,
  id: string,
  now: number,
  parent?: Uint8Array,
): Promise<SessionResponse> {
  const accessToken = `hnm_at_${randomSecret(deps.random)}`
  const refreshToken = `hnm_rt_${randomSecret(deps.random)}`
  const accessExpiresAt = new Date(now + 60 * minute)
  const [accessHash, refreshHash] = await Promise.all([
    sha256(accessToken),
    sha256(refreshToken),
  ])
  await sql.query(
    'insert into refresh_tokens (token_hash, session_id, parent_hash, issued_at) values ($1, $2, $3, $4)',
    [refreshHash, id, parent ?? null, new Date(now)],
  )
  await sql.query(
    'insert into access_tokens (token_hash, session_id, expires_at) values ($1, $2, $3)',
    [accessHash, id, accessExpiresAt],
  )
  return {
    id,
    accessToken,
    accessTokenExpiresAt: accessExpiresAt.toISOString(),
    refreshToken,
  }
}

/** Revokes the session and its keys, acquiring the session lock first if needed. */
export async function revokeSession(
  sql: Sql,
  id: string,
  now: number,
  reason: SessionReason,
): Promise<void> {
  const [changed] = await sql.query(
    `update sessions set revoked_at = $2, revoke_reason = $3
     where id = $1 and revoked_at is null returning id`,
    [id, new Date(now), reason],
  )
  if (!changed) return
  await sql.query(
    'update refresh_tokens set revoked_at = $2 where session_id = $1 and revoked_at is null',
    [id, new Date(now)],
  )
  await sql.query('delete from access_tokens where session_id = $1', [id])
}

interface SessionState {
  id: string
  revoked_at: Date | null
  idle_expires_at: Date
}

/** Rotates a refresh token. A reuse decision is committed before its error is returned. */
export async function refresh(
  deps: Deps,
  token: string,
): Promise<SessionResponse> {
  const hash = await sha256(token)
  const outcome = await deps.db.transaction(async (sql) => {
    const [state] = await sql.query<SessionState>(
      `select id, revoked_at, idle_expires_at from sessions
       where id = (select session_id from refresh_tokens where token_hash = $1)
       for update`,
      [hash],
    )
    if (!state || state.revoked_at) return 'session_revoked' as const
    const now = deps.clock.now()
    if (state.idle_expires_at.getTime() <= now)
      return 'session_expired' as const

    // A new statement sees token changes committed by the preceding lock holder.
    const [key] = await sql.query<{
      used_at: Date | null
      revoked_at: Date | null
    }>('select used_at, revoked_at from refresh_tokens where token_hash = $1', [
      hash,
    ])
    if (!key) return 'session_revoked' as const
    if (!key.revoked_at) {
      const currentTime = new Date(now)
      const [changed] = key.used_at
        ? await sql.query(
            `update refresh_tokens set revoked_at = $2
          where parent_hash = $1 and used_at is null and revoked_at is null returning token_hash`,
            [hash, currentTime],
          )
        : await sql.query(
            'update refresh_tokens set used_at = $2 where token_hash = $1 returning token_hash',
            [hash, currentTime],
          )
      if (changed) {
        await sql.query(
          'update sessions set last_used_at = $2, idle_expires_at = $3 where id = $1',
          [state.id, currentTime, new Date(now + 365 * day)],
        )
        return issueTokens(sql, deps, state.id, now, hash)
      }
    }
    await revokeSession(sql, state.id, now, 'reuse')
    return 'session_revoked' as const
  })
  if (typeof outcome === 'string') fail(outcome)
  return outcome
}

/** Accepts any known refresh token in a family and revokes sessions in stable ID order. */
export async function revoke(deps: Deps, tokens: string[]): Promise<void> {
  const hashes = await Promise.all([...new Set(tokens)].map(sha256))
  await deps.db.transaction(async (sql) => {
    const sessions = await sql.query<{ session_id: string }>(
      'select distinct session_id from refresh_tokens where token_hash = any($1::bytea[]) order by session_id',
      [hashes.map((hash) => `\\x${hex(hash)}`)],
    )
    const now = deps.clock.now()
    for (const { session_id } of sessions)
      await revokeSession(sql, session_id, now, 'signout')
  })
}

export interface Access {
  accountId: string
  identityId: string
  email: string
  sessionId: string
}

/** Validates a bearer token without extending the session's idle expiration. */
export async function authenticate(
  deps: Pick<Deps, 'db' | 'clock'>,
  authorization: string | undefined,
  sql: Sql = deps.db,
  lock = false,
): Promise<Access> {
  const token = authorization?.match(/^Bearer (\S+)$/i)?.[1]
  if (!session.shape.accessToken.safeParse(token).success || !token)
    fail('access_token_invalid')
  const [access] = await sql.query<Access>(
    `select s.account_id as "accountId", s.id as "sessionId",
            s.identity_id as "identityId", i.email
     from access_tokens t join sessions s on s.id = t.session_id
     join account_identities i on i.id = s.identity_id
     where t.token_hash = $1 and t.expires_at > $2
     and s.revoked_at is null and s.idle_expires_at > $2
     ${lock ? 'for share of t, s' : ''}`,
    [await sha256(token), new Date(deps.clock.now())],
  )
  if (!access) fail('access_token_invalid')
  return access
}
