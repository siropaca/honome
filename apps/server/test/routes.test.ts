import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { after, before, beforeEach, test } from 'node:test'
import {
  appStatusResponse,
  diagnosticLimits,
  diagnosticReportsResponse,
  headers,
  meResponse,
} from '@honome/api'
import { welcomeConsentBundle } from '@honome/copy'
import { mainAccount } from '@honome/fixtures'
import { startPGlite } from '../scripts/pglite.ts'
import { minute } from '../src/auth/tokens.ts'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import {
  attemptInput,
  begin,
  count,
  crashReport,
  devAudience,
  expectProblem,
  finish,
  harness,
  idToken,
  login,
  prodAudience,
  reset,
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

const minBuildPath = '/v1/dev/config/min_build.ios'
const paidGatePath = '/v1/dev/config/paid_gate.enabled'
const reportsPath = '/v1/diagnostics/reports'

/** Writes an expiring override as the dev admin, including while the app is too old. */
async function devConfig(
  t: ReturnType<typeof harness>,
  path: string,
  value: number | boolean | null,
) {
  const reply = await send(t.app, 'PUT', path, {
    body: { value },
    bearer: 'test-admin',
  })
  assert.equal(reply.status, 204, await reply.text())
}

test('status bypasses the cache and the minimum build exempts health and dev routes', async () => {
  const updateUrl = 'https://apps.apple.com/jp/'
  const t = harness(db, {
    environment: 'development',
    updateUrl,
    adminToken: 'test-admin',
  })
  const { session } = await login(t)
  await devConfig(t, minBuildPath, 500)
  for (const channel of ['direct', 'store'] as const) {
    const reply = await send(t.app, 'GET', '/v1/me', {
      bearer: session.accessToken,
      channel,
    })
    const body = await expectProblem(reply, 'client_too_old')
    assert.equal(body.minBuild, 500)
    assert.equal(body.updateUrl, updateUrl)
  }
  assert.equal(
    (
      await send(t.app, 'POST', '/v1/dev/accounts/current/email', {
        body: { email: 'changed@example.com' },
        bearer: session.accessToken,
      })
    ).status,
    204,
  )
  const health = await t.app.fetch(new Request('http://localhost/v1/health'))
  assert.equal(health.status, 200)
  assert.deepEqual(await health.json(), { ok: true })
  await db.query(
    "update remote_config set value = '1' where key = 'development:min_build.ios'",
  )
  const status = await send(t.app, 'GET', '/v1/app/status')
  assert.deepEqual(appStatusResponse.parse(await status.json()), {
    minBuild: 1,
    client: 'ok',
    updateUrl,
  })
  await expectProblem(await send(t.app, 'GET', '/v1/removed'), 'client_too_old')
  t.clock.advance(minute)
  assert.equal(
    (await send(t.app, 'GET', '/v1/me', { bearer: session.accessToken }))
      .status,
    200,
  )
})

test('the override falls back to the original build after 15 minutes, including from the cache', async () => {
  const t = harness(db)
  await db.query(
    "insert into remote_config values ('min_build.ios', '470', null, now(), 'test')",
  )
  await devConfig(t, minBuildPath, 500)
  t.clock.advance(15 * minute - 1)
  const status = await send(t.app, 'GET', '/v1/app/status')
  assert.deepEqual(appStatusResponse.parse(await status.json()), {
    minBuild: 500,
    client: 'too_old',
    updateUrl: null,
  })
  await expectProblem(await send(t.app, 'GET', '/v1/me'), 'client_too_old')
  t.clock.advance(1)
  await expectProblem(
    await send(t.app, 'GET', '/v1/me'),
    'access_token_invalid',
  )
  const after = await send(t.app, 'GET', '/v1/app/status')
  assert.deepEqual(appStatusResponse.parse(await after.json()), {
    minBuild: 470,
    client: 'ok',
    updateUrl: null,
  })
  await devConfig(t, minBuildPath, 550)
  await devConfig(t, minBuildPath, null)
  assert.equal(
    await count(db, 'select count(*)::int from remote_config_history'),
    3,
  )
  assert.equal(await count(db, 'select count(*)::int from remote_config'), 1)
})

test('the entitlement check and /me reflect paid gate and require separate dev admin credentials', async () => {
  const t = harness(db)
  const { session } = await login(t)
  const bearer = session.accessToken
  await expectProblem(
    await send(t.app, 'PUT', paidGatePath, { body: { value: true }, bearer }),
    'access_token_invalid',
  )
  await expectProblem(
    await send(t.app, 'GET', '/v1/dev/gated', { bearer: 'test-admin' }),
    'access_token_invalid',
  )
  assert.equal(
    (await send(t.app, 'GET', '/v1/dev/gated', { bearer })).status,
    200,
  )
  await devConfig(t, paidGatePath, true)
  await expectProblem(
    await send(t.app, 'GET', '/v1/dev/gated', { bearer }),
    'entitlement_required',
  )
  const me = await send(t.app, 'GET', '/v1/me', { bearer })
  assert.deepEqual(meResponse.parse(await me.json()).features, {
    premium: false,
  })
  await devConfig(t, paidGatePath, false)
  assert.equal(
    (await send(t.app, 'GET', '/v1/dev/gated', { bearer })).status,
    200,
  )
})

test('revoke current affects the authenticated session alone', async () => {
  const t = harness(db)
  const first = await login(t)
  const second = await login(t)
  assert.equal(
    (
      await send(t.app, 'POST', '/v1/dev/sessions/current/revoke', {
        bearer: second.session.accessToken,
      })
    ).status,
    204,
  )
  await expectProblem(
    await send(t.app, 'GET', '/v1/me', { bearer: second.session.accessToken }),
    'access_token_invalid',
  )
  assert.equal(
    (await send(t.app, 'GET', '/v1/me', { bearer: first.session.accessToken }))
      .status,
    200,
  )
})

test('valid crash reports survive malformed items and the response identifies every rejected report', async () => {
  const t = harness(db)
  const { session } = await login(t)
  const report = await crashReport()
  const badReports = [
    { ...report, processId: 12 },
    { ...report, kind: 'hang' },
    { ...report, terminationReason: 'invalid\0text' },
    {
      ...report,
      threads: [
        {
          attributed: true,
          frames: [{ ...report.threads[0]?.frames[0], address: '103' }],
        },
      ],
    },
    { ...report, occurredAt: '2026-12-22T09:00:00+23:00' },
    { ...report, occurredAt: '0000-01-01T00:00:00Z' },
  ].map((item, index) => ({
    ...item,
    reportId: (index + 1).toString(16).repeat(64),
  }))
  const submit = (reports: unknown[]) =>
    send(t.app, 'POST', reportsPath, {
      bearer: session.accessToken,
      body: { reports },
    })
  const rejected = badReports.map(({ reportId }) => reportId)
  const response = await submit([...badReports, report])
  assert.equal(response.status, 200)
  assert.deepEqual(diagnosticReportsResponse.parse(await response.json()), {
    accepted: [report.reportId],
    duplicate: [],
    rejected,
  })
  const retry = await submit([report, badReports[0]])
  assert.deepEqual(diagnosticReportsResponse.parse(await retry.json()), {
    accepted: [],
    duplicate: [report.reportId],
    rejected: [rejected[0]],
  })
  for (const invalid of [{ ...report, reportId: 'invalid' }, null, {}]) {
    await expectProblem(await submit([report, invalid]), 'invalid_request')
  }
  assert.equal(
    await count(db, 'select count(*)::int from diagnostic_reports'),
    1,
  )
})

test('out-of-range approval dates are rejected as invalid requests before storage', async () => {
  const t = harness(db)
  for (const agreedAt of [
    '0000-01-01T00:00:00Z',
    '2026-12-22T09:00:00+23:00',
  ]) {
    const input = await attemptInput(t.clock)
    await expectProblem(
      await send(t.app, 'POST', '/v1/auth/attempts', {
        body: {
          ...input.body,
          consent: { bundle: welcomeConsentBundle.id, agreedAt },
        },
      }),
      'invalid_request',
    )
  }
  assert.equal(await count(db, 'select count(*)::int from auth_attempts'), 0)
})

test('signed Google identities with punctuation in the email can log in and read their account', async () => {
  const t = harness(db)
  for (const email of ['a..b@example.jp', 'ab.@example.jp', 'a/b@example.jp']) {
    const { account, session } = await login(t, { email })
    assert.equal(account.email, email)
    const response = await send(t.app, 'GET', '/v1/me', {
      bearer: session.accessToken,
    })
    assert.equal(meResponse.parse(await response.json()).account.email, email)
  }
})

test('the crash hash is canonical, excludes reportId and deduplicates per account', async () => {
  const t = harness(db)
  const one = await login(t)
  const two = await login(t, { sub: 'second-account' })
  const report = await crashReport()
  const { reportId, ...payload } = report
  const duplicateId = 'f'.repeat(64)
  const shuffled = Object.fromEntries(
    Object.entries({ ...payload, reportId: duplicateId }).reverse(),
  )

  const first = await send(t.app, 'POST', reportsPath, {
    bearer: one.session.accessToken,
    body: { reports: [report, shuffled] },
  })
  assert.equal(first.status, 200)
  assert.deepEqual(diagnosticReportsResponse.parse(await first.json()), {
    accepted: [reportId],
    duplicate: [duplicateId],
    rejected: [],
  })
  const second = await send(t.app, 'POST', reportsPath, {
    bearer: two.session.accessToken,
    body: { reports: [shuffled] },
  })
  assert.equal(second.status, 200)
  assert.deepEqual(diagnosticReportsResponse.parse(await second.json()), {
    accepted: [duplicateId],
    duplicate: [],
    rejected: [],
  })
  const canonical = `{"appBuild":478,"appVersion":"0.1","deviceModel":"iPhone17,1","exceptionCode":null,"exceptionType":"1","kind":"crash","occurredAt":"2026-12-21T08:20:01+09:00","osVersion":"27.0","signal":11,"terminationReason":null,"threads":[{"attributed":false,"frames":[{"architecture":"arm64","binaryName":"HONOME","binaryUUID":"9bc7a99e-8bdc-49ad-a4d6-777eb2a904a4","offset":"21"}]},{"attributed":true,"frames":[{"architecture":"arm64","binaryName":"HONOME","binaryUUID":"9bc7a99e-8bdc-49ad-a4d6-777eb2a904a4","offset":"18446744073709551615"}]}]}`
  const hash = createHash('sha256').update(canonical).digest('hex')
  const rows = await db.query<{ report_hash: string; payload: unknown }>(
    'select report_hash, payload from diagnostic_reports',
  )
  assert.equal(rows.length, 2)
  for (const row of rows) {
    assert.equal(row.report_hash, hash)
    assert.deepEqual(row.payload, payload)
  }
})

test('one crash over 512 KiB and an auth stream over 1 MiB are rejected by bytes', async () => {
  const t = harness(db)
  const { session } = await login(t)
  const report = await crashReport()
  const raw = JSON.stringify({
    reports: [
      {
        ...report,
        terminationReason: 'あ'.repeat(
          Math.floor(diagnosticLimits.bytesPerRequest / 3),
        ),
      },
    ],
  })
  assert.ok(raw.length < diagnosticLimits.bytesPerRequest)
  await expectProblem(
    await send(t.app, 'POST', reportsPath, {
      bearer: session.accessToken,
      raw,
    }),
    'invalid_request',
  )
  const stream = new ReadableStream<Uint8Array>({
    start: (controller) => {
      controller.enqueue(new Uint8Array(700_000).fill(32))
      controller.enqueue(new Uint8Array(400_000).fill(32))
      controller.close()
    },
  })
  await expectProblem(
    await send(t.app, 'POST', '/v1/auth/google', { raw: stream }),
    'invalid_request',
  )
})

test('rate limiting uses IP for status and auth, and account ID for diagnostics', async () => {
  const charged: Array<[string, string]> = []
  let rejectBucket: string | undefined
  const t = harness(db, undefined, {
    rateLimiter: {
      allow: async (bucket, key) => {
        charged.push([bucket, key])
        return bucket !== rejectBucket
      },
    },
  })
  const { account, session } = await login(t)
  rejectBucket = 'auth'
  for (const [method, path] of [
    ['GET', '/v1/app/status'],
    ['POST', '/v1/auth/refresh'],
  ]) {
    const limited = await send(t.app, method, path)
    assert.equal(limited.headers.get('Retry-After'), '60')
    await expectProblem(limited, 'rate_limited')
    assert.deepEqual(charged.at(-1), ['auth', '192.0.2.5'])
  }
  rejectBucket = 'diagnostics'
  const limited = await send(t.app, 'POST', reportsPath, {
    bearer: session.accessToken,
  })
  assert.equal(limited.headers.get('Retry-After'), '60')
  await expectProblem(limited, 'rate_limited')
  assert.deepEqual(charged.at(-1), ['diagnostics', account.id])
  const before = charged.length
  await expectProblem(
    await send(t.app, 'POST', reportsPath),
    'access_token_invalid',
  )
  assert.equal(charged.length, before)
})

test('request IDs are repaired and logs omit private values even when an exception contains them', async () => {
  const t = harness(db)
  const name = mainAccount.name
  const picture = 'https://example.com/private-photo.png'
  const attempt = await begin(t, { name, picture })
  const loggedIn = await finish(t, attempt.request)
  const original = crypto.randomUUID()
  const valid = await send(t.app, 'GET', '/v1/me?email=anything@example.com', {
    bearer: loggedIn.session.accessToken,
    extraHeaders: { [headers.requestId]: original },
  })
  assert.equal(valid.headers.get(headers.requestId), original)
  const sensitive = [
    name,
    picture,
    mainAccount.email,
    attempt.request.idToken,
    attempt.secret,
    loggedIn.session.accessToken,
    loggedIn.session.refreshToken,
  ]
  const broken = harness(db, undefined, {
    google: {
      verify: async () => {
        throw new Error(sensitive.join(' '))
      },
    },
  })
  const reply = await send(
    broken.app,
    'POST',
    '/v1/auth/google?token=query-secret',
    {
      body: attempt.request,
      extraHeaders: { [headers.requestId]: mainAccount.email },
    },
  )
  const generated = reply.headers.get(headers.requestId)
  assert.match(generated ?? '', /^[0-9a-f-]{36}$/)
  const wire = await reply.clone().text()
  await expectProblem(reply, 'server_error')
  assert.equal(t.logs.at(-1)?.ip, undefined)
  assert.equal(t.logs.at(-1)?.route, '/v1/me')
  assert.equal(t.logs.at(-1)?.accountId, loggedIn.account.id)
  assert.equal(broken.logs.at(-1)?.ip, '192.0.2.5')
  assert.equal(broken.logs.at(-1)?.requestId, generated)
  assert.equal(broken.logs.at(-1)?.code, 'server_error')
  const output = JSON.stringify([t.logs, broken.logs, wire])
  for (const secret of [...sensitive, 'query-secret', 'anything@example.com'])
    assert.ok(!output.includes(secret))
})

test('database outages give a sanitized 503 including from health', async () => {
  const unavailable = Object.assign(new Error('private database address'), {
    code: 'ECONNREFUSED',
  })
  const t = harness({
    query: async () => {
      throw unavailable
    },
    transaction: async () => {
      throw unavailable
    },
  })
  await expectProblem(await send(t.app, 'GET', '/v1/health'), 'unavailable')
  await expectProblem(await send(t.app, 'GET', '/v1/app/status'), 'unavailable')
  assert.ok(!JSON.stringify(t.logs).includes(unavailable.message))
})

test('production neither registers dev routes nor reads fault injection or the test issuer', async () => {
  const prod = harness(db, { environment: 'production', updateUrl: null })
  const dev = harness(db)
  for (const [method, path] of [
    ['PUT', minBuildPath],
    ['GET', '/v1/dev/gated'],
    ['POST', '/v1/dev/accounts/current/email'],
  ]) {
    assert.equal(
      (await send(prod.app, method, path, { bearer: 'test-admin' })).status,
      404,
    )
  }
  const attempt = await begin(prod, {
    aud: prodAudience,
    iss: 'accounts.google.com',
  })
  const legitimate = await send(prod.app, 'POST', '/v1/auth/google', {
    body: attempt.request,
    extraHeaders: { [headers.developmentFault]: 'google-rejected' },
  })
  assert.equal(legitimate.status, 200)
  await expectProblem(
    await send(prod.app, 'POST', '/v1/auth/google', {
      body: {
        ...attempt.request,
        idToken: await idToken(prod.clock, {
          nonce: attempt.nonce,
          aud: prodAudience,
        }),
      },
    }),
    'google_token_invalid',
  )
  await expectProblem(
    await send(prod.app, 'POST', '/v1/auth/google', {
      body: {
        ...attempt.request,
        idToken: await idToken(prod.clock, {
          nonce: attempt.nonce,
          aud: devAudience,
          iss: 'accounts.google.com',
        }),
      },
    }),
    'google_token_invalid',
  )
  await expectProblem(
    await send(dev.app, 'POST', '/v1/auth/google', { body: attempt.request }),
    'google_token_invalid',
  )
  await finish(
    dev,
    (await begin(dev, { aud: devAudience, iss: 'https://accounts.google.com' }))
      .request,
  )
})

test('development supports unavailable, slow and Google rejection faults', async () => {
  const t = harness(db)
  const { request } = await begin(t)
  for (const [fault, code] of [
    ['unavailable', 'unavailable'],
    ['google-rejected', 'google_token_invalid'],
  ] as const) {
    await expectProblem(
      await send(t.app, 'POST', '/v1/auth/google', {
        body: request,
        extraHeaders: { [headers.developmentFault]: fault },
      }),
      code,
    )
  }
  const before = t.clock.now()
  const reply = await send(t.app, 'POST', '/v1/auth/google', {
    body: request,
    extraHeaders: { [headers.developmentFault]: 'slow=20000' },
  })
  assert.equal(reply.status, 200)
  assert.equal(t.clock.now() - before, 20_000)
})

test('App Store clients require an App Store update destination', async () => {
  for (const updateUrl of [null, 'https://example.com/update']) {
    const t = harness(db, { environment: 'production', updateUrl })
    await expectProblem(
      await send(t.app, 'GET', '/v1/app/status', { channel: 'store' }),
      'unavailable',
    )
    assert.equal((await send(t.app, 'GET', '/v1/app/status')).status, 200)
  }
  const t = harness(db, {
    environment: 'production',
    updateUrl: 'https://apps.apple.com/jp/',
  })
  const response = await send(t.app, 'GET', '/v1/app/status', {
    channel: 'store',
  })
  assert.equal(response.status, 200)
  assert.equal(
    appStatusResponse.parse(await response.json()).updateUrl,
    'https://apps.apple.com/jp/',
  )
})
