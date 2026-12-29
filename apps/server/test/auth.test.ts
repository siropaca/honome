import assert from 'node:assert/strict'
import { after, before, beforeEach, test } from 'node:test'
import {
  authAttemptsResponse,
  authGoogleResponse,
  meResponse,
  session,
} from '@honome/api'
import { legalDocuments, welcomeConsentBundle } from '@honome/copy'
import { effectiveConsent } from '@honome/domain'
import { otherAccount } from '@honome/fixtures'
import { startPGlite } from '../scripts/pglite.ts'
import {
  day,
  decodeBase64url,
  minute,
  randomSecret,
  sha256,
  timeId,
} from '../src/auth/tokens.ts'
import {
  findBundle,
  registerDocuments,
  welcomeStartBundleId,
} from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { systemRandom } from '../src/deps.ts'
import {
  attemptInput,
  begin,
  count,
  expectProblem,
  finish,
  harness,
  idToken,
  login,
  reset,
  rotate,
  send,
} from './support.ts'

const engine = await startPGlite()
const { db } = engine
before(async () => {
  await migrate(db)
  await registerDocuments(db)
})
beforeEach(() => reset(db))
after(() => engine.close())

const auth = '/v1/auth'
const unknown = `hnm_rt_${randomSecret(systemRandom)}`

test('new sign-ins agree to draft-3 while draft-2 is refused and sessions remain', async () => {
  const t = harness(db)
  const existing = await login(t)
  await registerDocuments(db)
  // The account that agreed before the documents changed.
  await db.query(
    "update consent_events set version = 'draft-2' where account_id = $1 and doc = 'privacy'",
    [existing.account.id],
  )
  const draft = await findBundle(db, 'welcome-draft-3')
  assert.equal(draft?.privacy_version, 'draft-3')
  assert.equal(draft?.terms_version, 'draft-2')
  assert.equal(draft?.prompt_version, 'draft-1')
  assert.equal(welcomeStartBundleId, 'welcome-draft-3')
  assert.equal(welcomeConsentBundle.id, welcomeStartBundleId)

  for (const build of [861, 862]) {
    const { body, secret } = await attemptInput(t.clock)
    const start = (bundle: string) =>
      send(t.app, 'POST', `${auth}/attempts`, {
        build,
        body: {
          ...body,
          consent: { bundle, agreedAt: new Date(t.clock.now()).toISOString() },
        },
      })
    await expectProblem(await start('welcome-draft-2'), 'client_too_old')
    const started = await start(welcomeStartBundleId)
    assert.equal(started.status, 200)
    const { nonce } = authAttemptsResponse.parse(await started.json())
    const signedIn = await send(t.app, 'POST', `${auth}/google`, {
      build,
      body: {
        attemptId: body.attemptId,
        attemptSecret: secret,
        idToken: await idToken(t.clock, { nonce, sub: crypto.randomUUID() }),
      },
    })
    assert.equal(signedIn.status, 200)
    const fresh = authGoogleResponse.parse(await signedIn.json())
    assert.equal(fresh.account.createdNow, true)
    const me = await send(t.app, 'GET', '/v1/me', {
      build,
      bearer: fresh.session.accessToken,
    })
    assert.equal(me.status, 200)
    assert.equal(
      meResponse.parse(await me.json()).consents?.privacy.confirmedOrdinal,
      legalDocuments.privacy.ordinal,
    )
  }

  const beforeUpdate = await send(t.app, 'GET', '/v1/me', {
    build: 861,
    bearer: existing.session.accessToken,
  })
  assert.equal(beforeUpdate.status, 200)
  const refreshed = await send(t.app, 'POST', `${auth}/refresh`, {
    build: 862,
    body: { refreshToken: existing.session.refreshToken },
  })
  assert.equal(refreshed.status, 200)
  const afterUpdate = await send(t.app, 'GET', '/v1/me', {
    build: 862,
    bearer: session.parse(await refreshed.json()).accessToken,
  })
  assert.equal(afterUpdate.status, 200)
  const state = meResponse.parse(await afterUpdate.json())
  assert.equal(state.account.id, existing.account.id)
  assert.equal(state.consents?.privacy.confirmedOrdinal, 2)
})

/** Sends the keys queued for logout. */
async function revoke(
  test: ReturnType<typeof harness>,
  ...refreshTokens: string[]
) {
  const response = await send(test.app, 'POST', `${auth}/revoke`, {
    body: { refreshTokens },
  })
  assert.equal(response.status, 204)
  assert.equal(await response.text(), '')
}

/** Asserts the account and consent counts after a rejected sign-in. */
async function userCounts(
  accounts: number,
  sessions: number,
  consents: number,
) {
  assert.equal(await count(db, 'select count(*)::int from accounts'), accounts)
  assert.equal(await count(db, 'select count(*)::int from sessions'), sessions)
  assert.equal(
    await count(db, 'select count(*)::int from consent_events'),
    consents,
  )
}

test('attempt resend preserves nonce and compares the secret, intent, approval and build', async () => {
  const t = harness(db)
  const attempt = await begin(t)
  const sent = await send(t.app, 'POST', `${auth}/attempts`, {
    body: attempt.body,
  })
  assert.deepEqual(authAttemptsResponse.parse(await sent.json()), {
    nonce: attempt.nonce,
    expiresAt: attempt.expiresAt,
  })
  const changed = await attemptInput(t.clock)
  for (const options of [
    { body: { ...attempt.body, secretHash: changed.body.secretHash } },
    {
      body: {
        ...attempt.body,
        consent: {
          bundle: welcomeStartBundleId,
          agreedAt: new Date(t.clock.now() + 1000).toISOString(),
        },
      },
    },
    {
      body: {
        ...attempt.body,
        consent: {
          bundle: 'unknown',
          agreedAt: new Date(t.clock.now()).toISOString(),
        },
      },
    },
    {
      body: {
        ...attempt.body,
        intent: 'reauth',
        consent: undefined,
        expectedAccountId: systemRandom.uuid(),
      },
    },
    { body: attempt.body, build: 479 },
  ])
    await expectProblem(
      await send(t.app, 'POST', `${auth}/attempts`, options),
      'request_mismatch',
    )
})

test('successful Google resend retains account, consent and createdNow, and supersedes the prior session', async () => {
  const t = harness(db)
  const attempt = await begin(t)
  const first = await finish(t, attempt.request)
  const next = await finish(t, attempt.request)
  assert.deepEqual(next.account, first.account)
  assert.equal(next.account.createdNow, true)
  assert.notEqual(next.session.id, first.session.id)
  assert.notEqual(next.session.refreshToken, first.session.refreshToken)
  await userCounts(1, 2, 4)
  assert.deepEqual(
    await db.query('select revoke_reason from sessions where id = $1', [
      first.session.id,
    ]),
    [{ revoke_reason: 'superseded' }],
  )
  assert.equal(
    await count(
      db,
      'select count(*)::int from sessions where revoked_at is null',
    ),
    1,
  )
  await expectProblem(
    await send(t.app, 'GET', '/v1/me', { bearer: first.session.accessToken }),
    'access_token_invalid',
  )
  assert.equal(
    (await send(t.app, 'GET', '/v1/me', { bearer: next.session.accessToken }))
      .status,
    200,
  )
})

test('the 15-minute deadline also applies to both types of resend', async () => {
  const t = harness(db)
  const done = await begin(t)
  await finish(t, done.request)
  const open = await begin(t, { sub: 'open-subject' })
  t.clock.advance(15 * minute)
  for (const attempt of [done, open]) {
    await expectProblem(
      await send(t.app, 'POST', `${auth}/google`, { body: attempt.request }),
      'attempt_expired',
    )
    await expectProblem(
      await send(t.app, 'POST', `${auth}/attempts`, { body: attempt.body }),
      'attempt_expired',
    )
  }
  await userCounts(1, 1, 4)
})

test('unknown attempt and mismatched secret return the same problem', async () => {
  const t = harness(db)
  const { request } = await begin(t)
  await expectProblem(
    await send(t.app, 'POST', `${auth}/google`, {
      body: { ...request, attemptId: timeId(t.clock.now(), systemRandom) },
    }),
    'attempt_unknown',
  )
  await expectProblem(
    await send(t.app, 'POST', `${auth}/google`, {
      body: { ...request, attemptSecret: randomSecret(systemRandom) },
    }),
    'attempt_unknown',
  )
  await userCounts(0, 0, 0)
})

test('a signed token with the wrong nonce cannot consume the attempt', async () => {
  const t = harness(db)
  const { request, nonce } = await begin(t)
  await expectProblem(
    await send(t.app, 'POST', `${auth}/google`, {
      body: {
        ...request,
        idToken: await idToken(t.clock, { nonce: `${nonce}0` }),
      },
    }),
    'google_token_invalid',
  )
  await userCounts(0, 0, 0)
  await finish(t, request)
})

test('the completed attempt cannot be used with another subject', async () => {
  const t = harness(db)
  const { request, nonce } = await begin(t)
  await finish(t, request)
  await expectProblem(
    await send(t.app, 'POST', `${auth}/google`, {
      body: {
        ...request,
        idToken: await idToken(t.clock, { nonce, sub: 'changed' }),
      },
    }),
    'request_mismatch',
  )
  await userCounts(1, 1, 4)
})

test('reauth for a different existing subject only closes the attempt, including a resend', async () => {
  const t = harness(db)
  const saved = await login(t)
  await login(t, { sub: 'other-subject', email: otherAccount.email })
  const attempt = await begin(
    t,
    { sub: 'other-subject', email: otherAccount.email },
    saved.account.id,
  )
  const previous = await db.query(
    'select * from account_identities order by id',
  )
  for (let retry = 0; retry < 2; retry++) {
    const failure = await expectProblem(
      await send(t.app, 'POST', `${auth}/google`, { body: attempt.request }),
      'other_account',
    )
    assert.equal(failure.chosenEmail, otherAccount.email)
  }
  assert.deepEqual(
    await db.query('select * from account_identities order by id'),
    previous,
  )
  assert.deepEqual(
    await db.query(
      'select state, subject, session_id from auth_attempts where id = $1',
      [attempt.body.attemptId],
    ),
    [{ state: 'other_account', subject: 'other-subject', session_id: null }],
  )
  await userCounts(2, 2, 8)
  await expectProblem(
    await send(t.app, 'POST', `${auth}/google`, {
      body: {
        ...attempt.request,
        idToken: await idToken(t.clock, { nonce: attempt.nonce }),
      },
    }),
    'request_mismatch',
  )
  const reauth = await login(t, {}, saved.account.id)
  assert.equal(reauth.account.id, saved.account.id)
  assert.equal(reauth.account.createdNow, false)
  await userCounts(2, 3, 8)
})

test('reauth after restore keeps account_not_found stable and never creates the account', async () => {
  const t = harness(db)
  const attempt = await begin(t, {}, systemRandom.uuid())
  for (let retry = 0; retry < 2; retry++) {
    await expectProblem(
      await send(t.app, 'POST', `${auth}/google`, { body: attempt.request }),
      'account_not_found',
    )
  }
  assert.deepEqual(await db.query('select state, subject from auth_attempts'), [
    { state: 'account_not_found', subject: 'google-subject' },
  ])
  await userCounts(0, 0, 0)
})

test('Google email changes without changing the account or using email as an identity key', async () => {
  const t = harness(db)
  const first = await login(t)
  const second = await login(t, { email: 'updated@example.com' })
  assert.equal(first.account.id, second.account.id)
  assert.equal(second.account.createdNow, false)
  const me = await send(t.app, 'GET', '/v1/me', {
    bearer: first.session.accessToken,
  })
  assert.deepEqual(meResponse.parse(await me.json()), {
    account: { id: first.account.id, email: 'updated@example.com' },
    session: { id: first.session.id },
    features: { premium: true },
    consents: {
      privacy: {
        allowed: true,
        confirmedOrdinal: legalDocuments.privacy.ordinal,
      },
    },
  })
  const third = await login(t, {
    sub: 'third-subject',
    email: 'updated@example.com',
  })
  assert.notEqual(third.account.id, first.account.id)
  await userCounts(2, 3, 12)
})

test('obsolete welcome requires an update, but a previously opened attempt can complete and retry', async () => {
  const t = harness(db)
  const { body, secret } = await attemptInput(t.clock)
  const legacy = {
    ...body,
    consent: {
      bundle: 'welcome-draft-1',
      agreedAt: new Date(t.clock.now()).toISOString(),
    },
  }
  await expectProblem(
    await send(t.app, 'POST', `${auth}/attempts`, { body: legacy }),
    'client_too_old',
  )
  assert.equal(await count(db, 'select count(*)::int from auth_attempts'), 0)

  // Seed the row as written by the preceding deployment, before its reply arrived.
  const nonce = 'previous-deployment-nonce'
  const expiresAt = new Date(t.clock.now() + 15 * minute).toISOString()
  await db.query(
    `insert into auth_attempts
      (id, secret_hash, nonce, intent, consent_bundle, agreed_at, platform,
        app_build, created_at, expires_at)
      values ($1, $2, $3, 'welcome', $4, $5, 'ios', 478, $5, $6)`,
    [
      legacy.attemptId,
      await sha256(decodeBase64url(secret)),
      nonce,
      legacy.consent.bundle,
      legacy.consent.agreedAt,
      expiresAt,
    ],
  )
  await registerDocuments(db)
  const retry = await send(t.app, 'POST', `${auth}/attempts`, { body: legacy })
  assert.equal(retry.status, 200)
  assert.deepEqual(authAttemptsResponse.parse(await retry.json()), {
    nonce,
    expiresAt,
  })
  const request = {
    attemptId: legacy.attemptId,
    attemptSecret: secret,
    idToken: await idToken(t.clock, { nonce }),
  }
  const first = await finish(t, request)
  const second = await finish(t, request)
  assert.equal(first.account.id, second.account.id)
  assert.notEqual(first.session.id, second.session.id)
  assert.deepEqual(
    await db.query(
      `select d.version, d.ordinal, e.bundle_id from consent_events e
       join legal_documents d on (d.doc, d.version)=(e.doc, e.version)
       where e.account_id=$1 order by e.seq`,
      [first.account.id],
    ),
    Array.from({ length: 4 }, () => ({
      version: 'draft-1',
      ordinal: 1,
      bundle_id: 'welcome-draft-1',
    })),
  )
})

test('unknown consent bundle is rejected and no attempt is saved', async () => {
  const t = harness(db)
  const { body } = await attemptInput(t.clock)
  await expectProblem(
    await send(t.app, 'POST', `${auth}/attempts`, {
      body: {
        ...body,
        consent: {
          bundle: 'unpublished',
          agreedAt: new Date(t.clock.now()).toISOString(),
        },
      },
    }),
    'unknown_document',
  )
  assert.equal(await count(db, 'select count(*)::int from auth_attempts'), 0)
})

test('welcome appends four linked documents in order and preserves a settings withdrawal', async () => {
  const t = harness(db)
  const first = await begin(t)
  const { account } = await finish(t, first.request)
  const events = await db.query<{
    seq: string
    doc: string
    version: string
    purpose: string
    request_id: string
    device_time: Date
  }>(
    'select seq, doc, version, purpose, request_id, device_time from consent_events order by seq',
  )
  assert.deepEqual(
    events.map((event) => [event.seq, event.doc, event.version, event.purpose]),
    [
      ['1', 'terms', 'draft-2', 'terms'],
      ['2', 'privacy', 'draft-3', 'privacy'],
      ['3', 'welcome_consent', 'draft-1', 'photo_ai'],
      ['4', 'welcome_consent', 'draft-1', 'improve'],
    ],
  )
  for (const event of events) {
    assert.equal(event.request_id, first.body.attemptId)
    assert.equal(event.device_time.getTime(), t.clock.now())
  }
  await db.query('update accounts set consent_seq = 5 where id = $1', [
    account.id,
  ])
  await db.query(
    `insert into consent_events (id, account_id, seq, purpose, action, source, doc, version, request_id, device_time)
    values ($1, $2, 5, 'photo_ai', 'withdraw', 'settings', 'welcome_consent', 'draft-1', $3, $4)`,
    [
      timeId(t.clock.now(), systemRandom),
      account.id,
      timeId(t.clock.now(), systemRandom),
      new Date(t.clock.now()),
    ],
  )
  await login(t)
  const stored = await db.query<{
    seq: string
    ordinal: number
    source: 'settings' | 'welcome'
  }>(
    `select seq, ordinal, source from consent_events e join legal_documents d on (e.doc, e.version) = (d.doc, d.version)
     where purpose = 'photo_ai' order by seq`,
  )
  assert.deepEqual(
    stored.map(({ seq }) => seq),
    ['3', '5', '8'],
  )
  assert.deepEqual(
    effectiveConsent(
      'photo_ai',
      stored.map(({ seq, ordinal, source }) => ({
        purpose: 'photo_ai',
        seq: Number(seq),
        ordinal,
        ...(source === 'settings'
          ? ({ source, action: 'withdraw' } as const)
          : ({ source, action: 'agree' } as const)),
      })),
    ),
    { allowed: false, confirmedOrdinal: 1 },
  )
})

test('normal refresh rotates both opaque tokens, extending idle time without /me writes', async () => {
  const t = harness(db)
  const { session } = await login(t)
  t.clock.advance(30 * minute)
  assert.equal(
    (await send(t.app, 'GET', '/v1/me', { bearer: session.accessToken }))
      .status,
    200,
  )
  const [beforeRefresh] = await db.query<{ last_used_at: Date }>(
    'select last_used_at from sessions',
  )
  assert.equal(
    beforeRefresh.last_used_at.getTime(),
    t.clock.now() - 30 * minute,
  )
  const next = await rotate(t, session.refreshToken)
  assert.equal(next.id, session.id)
  assert.notEqual(next.accessToken, session.accessToken)
  assert.notEqual(next.refreshToken, session.refreshToken)
  const [afterRefresh] = await db.query<{
    last_used_at: Date
    idle_expires_at: Date
  }>('select last_used_at, idle_expires_at from sessions')
  assert.equal(afterRefresh.last_used_at.getTime(), t.clock.now())
  assert.equal(
    afterRefresh.idle_expires_at.getTime(),
    t.clock.now() + 365 * day,
  )
})

for (const hours of [0, 9]) {
  test(`a lost refresh response can be replaced after ${hours} hours`, async () => {
    const t = harness(db)
    const { session } = await login(t)
    const first = await rotate(t, session.refreshToken)
    t.clock.advance(hours * 60 * minute)
    const latest = await rotate(t, session.refreshToken)
    assert.notEqual(first.refreshToken, latest.refreshToken)
    assert.notEqual(first.accessToken, latest.accessToken)
    assert.equal(
      await count(
        db,
        'select count(*)::int from refresh_tokens where revoked_at is null and used_at is null',
      ),
      1,
    )
    await rotate(t, latest.refreshToken)
  })
}

for (const reused of ['used parent', 'revoked child'] as const) {
  test(`${reused} replay invalidates the entire session and its access tokens`, async () => {
    const t = harness(db)
    const { session } = await login(t)
    const first = await rotate(t, session.refreshToken)
    const latest = await rotate(
      t,
      reused === 'used parent' ? first.refreshToken : session.refreshToken,
    )
    const replay =
      reused === 'used parent' ? session.refreshToken : first.refreshToken
    await expectProblem(
      await send(t.app, 'POST', `${auth}/refresh`, {
        body: { refreshToken: replay },
      }),
      'session_revoked',
    )
    await expectProblem(
      await send(t.app, 'POST', `${auth}/refresh`, {
        body: { refreshToken: latest.refreshToken },
      }),
      'session_revoked',
    )
    await expectProblem(
      await send(t.app, 'GET', '/v1/me', { bearer: latest.accessToken }),
      'access_token_invalid',
    )
    assert.deepEqual(await db.query('select revoke_reason from sessions'), [
      { revoke_reason: 'reuse' },
    ])
    assert.equal(
      await count(
        db,
        'select count(*)::int from refresh_tokens where revoked_at is null',
      ),
      0,
    )
  })
}

test('expired access and a session idle for 365 days have different problems', async () => {
  const t = harness(db)
  const { session } = await login(t)
  t.clock.advance(60 * minute)
  await expectProblem(
    await send(t.app, 'GET', '/v1/me', { bearer: session.accessToken }),
    'access_token_invalid',
  )
  t.clock.advance(365 * day - 60 * minute)
  await expectProblem(
    await send(t.app, 'POST', `${auth}/refresh`, {
      body: { refreshToken: session.refreshToken },
    }),
    'session_expired',
  )
})

test('revoke is idempotent for current, previous, unknown and already revoked keys', async () => {
  const t = harness(db)
  const one = await login(t)
  const two = await login(t)
  const next = await rotate(t, two.session.refreshToken)
  await revoke(t, one.session.refreshToken, unknown, one.session.refreshToken)
  assert.equal(
    (await send(t.app, 'GET', '/v1/me', { bearer: next.accessToken })).status,
    200,
  )
  await revoke(t, two.session.refreshToken)
  await revoke(t, one.session.refreshToken, two.session.refreshToken, unknown)
  await expectProblem(
    await send(t.app, 'GET', '/v1/me', { bearer: next.accessToken }),
    'access_token_invalid',
  )
  await expectProblem(
    await send(t.app, 'POST', `${auth}/refresh`, {
      body: { refreshToken: unknown },
    }),
    'session_revoked',
  )
  assert.deepEqual(
    await db.query('select revoke_reason from sessions order by id'),
    [{ revoke_reason: 'signout' }, { revoke_reason: 'signout' }],
  )
})
