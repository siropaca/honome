import type {
  authAttemptsRequest,
  authGoogleRequest,
  authGoogleResponse,
} from '@honome/api'
import { welcomeConsentBundle } from '@honome/copy'
import type { infer as Infer } from 'zod'
import { findBundle } from '../consent/bundles.ts'
import { recordWelcome } from '../consent/record.ts'
import type { Deps, GoogleIdentity, Sql } from '../deps.ts'
import { ApiError, fail, systemErrorCode } from '../errors.ts'
import { createSession, revokeSession } from './sessions.ts'
import {
  attemptLifetime,
  decodeBase64url,
  equalDigests,
  randomSecret,
  sha256,
  timeId,
} from './tokens.ts'

type AttemptInput = Infer<typeof authAttemptsRequest>
type GoogleInput = Infer<typeof authGoogleRequest>
type GoogleResponse = Infer<typeof authGoogleResponse>

interface Attempt {
  nonce: string
  expires_at: Date
  secret_hash: Uint8Array
  intent: 'welcome' | 'reauth'
  expected_account_id: string | null
  consent_bundle: string | null
  app_build: number
  state: 'open' | 'completed' | 'other_account' | 'account_not_found'
  subject: string | null
  session_id: string | null
  created_account: boolean | null
}

type Identity = { id: string; account_id: string; subject: string }
type ReauthFailure = 'other_account' | 'account_not_found'

/** Creates an attempt or returns its original nonce if all its inputs match. */
export async function createAttempt(
  deps: Deps,
  input: AttemptInput,
  build: number,
  minBuild: number,
) {
  const secretHash = decodeBase64url(input.secretHash)
  const expected =
    input.intent === 'reauth' ? input.expectedAccountId.toLowerCase() : null
  const bundle = input.intent === 'welcome' ? input.consent.bundle : null
  const agreed = input.intent === 'welcome' ? input.consent.agreedAt : null

  return deps.db.transaction(async (sql) => {
    /** Reloads the row after a competing insert commits, comparing SQL timestamps exactly. */
    async function existing() {
      const [row] = await sql.query<Attempt & { agreed: boolean }>(
        `select *, agreed_at is not distinct from $2::timestamptz as agreed
         from auth_attempts where id = $1`,
        [input.attemptId, agreed],
      )
      return row
    }

    let row = await existing()
    if (!row) {
      if (bundle !== null) {
        if (!(await findBundle(sql, bundle))) fail('unknown_document')
        if (bundle !== welcomeConsentBundle.id)
          throw new ApiError({
            code: 'client_too_old',
            minBuild,
            updateUrl: deps.config.updateUrl,
          })
      }
      const now = deps.clock.now()
      const nonce = randomSecret(deps.random)
      const expiresAt = new Date(now + attemptLifetime)
      const [inserted] = await sql.query(
        `insert into auth_attempts
           (id, secret_hash, nonce, intent, expected_account_id, consent_bundle, agreed_at,
            platform, app_build, created_at, expires_at)
         values ($1, $2, $3, $4, $5, $6, $7, 'ios', $8, $9, $10)
         on conflict (id) do nothing returning id`,
        [
          input.attemptId,
          secretHash,
          nonce,
          input.intent,
          expected,
          bundle,
          agreed,
          build,
          new Date(now),
          expiresAt,
        ],
      )
      if (inserted) return { nonce, expiresAt: expiresAt.toISOString() }
      row = await existing()
    }
    if (
      !row ||
      !equalDigests(row.secret_hash, secretHash) ||
      row.intent !== input.intent ||
      row.expected_account_id !== expected ||
      row.consent_bundle !== bundle ||
      !row.agreed ||
      row.app_build !== build
    )
      fail('request_mismatch')
    if (row.expires_at.getTime() <= deps.clock.now()) fail('attempt_expired')
    return { nonce: row.nonce, expiresAt: row.expires_at.toISOString() }
  })
}

/** Completes sign-in, retrying only a race on the Google identity's unique key. */
export async function googleSignIn(
  deps: Deps,
  input: GoogleInput,
): Promise<GoogleResponse> {
  const [google, hash] = await Promise.all([
    deps.google.verify(input.idToken),
    sha256(decodeBase64url(input.attemptSecret)),
  ])
  let outcome: GoogleResponse | ReauthFailure
  try {
    outcome = await signInTransaction(deps, input.attemptId, hash, google)
  } catch (error) {
    if (
      systemErrorCode(error) !== '23505' ||
      typeof error !== 'object' ||
      error === null ||
      !('constraint' in error) ||
      error.constraint !== 'account_identities_provider_subject_key'
    )
      throw error
    outcome = await signInTransaction(deps, input.attemptId, hash, google)
  }

  if (outcome === 'other_account') {
    throw new ApiError({ code: outcome, chosenEmail: google.email })
  }
  if (outcome === 'account_not_found') fail(outcome)
  return outcome
}

/** Locks attempt, account, then any superseded session in that order. */
async function signInTransaction(
  deps: Deps,
  attemptId: string,
  hash: Uint8Array,
  google: GoogleIdentity,
): Promise<GoogleResponse | ReauthFailure> {
  return deps.db.transaction(async (sql) => {
    const [attempt] = await sql.query<Attempt>(
      'select * from auth_attempts where id = $1 for update',
      [attemptId],
    )
    if (!attempt || !equalDigests(attempt.secret_hash, hash))
      fail('attempt_unknown')
    const now = deps.clock.now()
    if (attempt.expires_at.getTime() <= now) fail('attempt_expired')
    if (attempt.nonce !== google.nonce) fail('google_token_invalid')

    if (attempt.state !== 'open' && attempt.subject !== google.subject)
      fail('request_mismatch')
    if (
      attempt.state === 'other_account' ||
      attempt.state === 'account_not_found'
    )
      return attempt.state

    let identity: Identity | undefined
    let createdNow = attempt.created_account ?? false
    if (attempt.state === 'completed') {
      const [found] = await sql.query<Identity>(
        `select i.id, i.account_id, i.subject from sessions s
         join account_identities i on i.id = s.identity_id where s.id = $1`,
        [attempt.session_id],
      )
      identity = found
      if (!identity || !attempt.session_id) fail('server_error')
    } else if (attempt.intent === 'reauth') {
      const [found] = await sql.query<Identity>(
        `select id, account_id, subject from account_identities
         where provider = 'google' and account_id = $1`,
        [attempt.expected_account_id],
      )
      identity = found
      if (!identity)
        return closeAttempt(sql, attemptId, google.subject, 'account_not_found')
      if (identity.subject !== google.subject)
        return closeAttempt(sql, attemptId, google.subject, 'other_account')
    } else {
      const [found] = await sql.query<Identity>(
        `select id, account_id, subject from account_identities
         where provider = 'google' and subject = $1`,
        [google.subject],
      )
      identity = found
      if (!identity) {
        identity = await createIdentity(sql, deps, google, now)
        createdNow = true
      }
    }

    await sql.query('select id from accounts where id = $1 for update', [
      identity.account_id,
    ])
    if (attempt.state === 'completed' && attempt.session_id) {
      await revokeSession(sql, attempt.session_id, now, 'superseded')
    }
    if (attempt.state === 'open' && attempt.consent_bundle !== null) {
      const bundle = await findBundle(sql, attempt.consent_bundle)
      if (!bundle) fail('unknown_document')
      await recordWelcome(
        sql,
        deps.random,
        identity.account_id,
        attemptId,
        bundle,
        now,
      )
    }
    await sql.query(
      'update account_identities set email = $2, updated_at = $3 where id = $1 and email <> $2',
      [identity.id, google.email, new Date(now)],
    )
    const session = await createSession(sql, deps, {
      accountId: identity.account_id,
      identityId: identity.id,
      intent: attempt.intent,
      build: attempt.app_build,
      clientId: google.clientId,
      now,
    })
    await sql.query(
      `update auth_attempts set state = 'completed', subject = $2,
       session_id = $3, created_account = $4 where id = $1`,
      [attemptId, google.subject, session.id, createdNow],
    )
    return {
      account: { id: identity.account_id, email: google.email, createdNow },
      session,
    }
  })
}

/** Persists a terminal reauthentication decision without changing any account or session. */
async function closeAttempt(
  sql: Sql,
  id: string,
  subject: string,
  state: ReauthFailure,
): Promise<ReauthFailure> {
  await sql.query(
    'update auth_attempts set state = $2, subject = $3 where id = $1',
    [id, state, subject],
  )
  return state
}

/** Creates the account and Google identity in the caller's transaction. */
async function createIdentity(
  sql: Sql,
  deps: Deps,
  google: GoogleIdentity,
  now: number,
): Promise<Identity> {
  const accountId = deps.random.uuid()
  const identityId = timeId(now, deps.random)
  const time = new Date(now)
  await sql.query('insert into accounts (id, created_at) values ($1, $2)', [
    accountId,
    time,
  ])
  await sql.query(
    `insert into account_identities
       (id, account_id, provider, subject, email, email_verified, created_at, updated_at)
     values ($1, $2, 'google', $3, $4, true, $5, $5)`,
    [identityId, accountId, google.subject, google.email, time],
  )
  return { id: identityId, account_id: accountId, subject: google.subject }
}
