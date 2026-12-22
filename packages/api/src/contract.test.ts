import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { test } from 'node:test'
import * as z from 'zod'
import { examplesDirectory, readExamples, routeNames } from './examples.ts'
import {
  apiJsonSchema,
  appStatusResponse,
  authAttemptsRequest,
  clientHeaders,
  diagnosticReport,
  diagnosticReportsRequest,
  errorStatuses,
  problem,
  remoteConfig,
  routes,
  welcomeAttemptRequest,
} from './index.ts'

const exported = apiJsonSchema()
const problemExamples: unknown[] = JSON.parse(
  readFileSync(new URL('problems.json', examplesDirectory), 'utf8'),
)

test('an example file exists for every public path', () => {
  assert.deepEqual(
    readdirSync(examplesDirectory).sort(),
    [...routeNames().map((name) => `${name}.json`), 'problems.json'].sort(),
  )
  assert.equal(
    new Set(
      Object.values(routes).map((route) => `${route.method} ${route.path}`),
    ).size,
    routeNames().length,
  )
})

for (const name of routeNames()) {
  const route = routes[name]
  const pair = exported.routes[name]
  const requestReader = pair.request ? z.fromJSONSchema(pair.request) : z.null()
  const responseReader = pair.response
    ? z.fromJSONSchema(pair.response)
    : z.null()
  for (const example of readExamples(examplesDirectory, name)) {
    test(`${route.method} ${route.path}: ${example.name}`, () => {
      const request = route.request ?? z.null()
      const response = route.response ?? z.null()
      request.parse(example.request)
      response.parse(example.response)
      requestReader.parse(example.request)
      responseReader.parse(example.response)
    })
  }
}

for (const example of problemExamples) {
  const { code, status } = problem.parse(example)
  test(`problem ${status}: ${code}`, () => {
    assert.equal(problem.parse(example).status, errorStatuses[code])
  })
}

test('all codes are represented in the problem examples', () => {
  assert.deepEqual(
    problemExamples.map((example) => problem.parse(example).code).sort(),
    Object.keys(errorStatuses).sort(),
  )
})

test('the problem code must agree with the status and type', () => {
  const example = problem.parse(problemExamples[0])
  assert.equal(problem.safeParse({ ...example, status: 401 }).success, false)
  assert.equal(
    problem.safeParse({ ...example, type: 'urn:honome:error:session_expired' })
      .success,
    false,
  )
})

test('known problem extensions cannot be omitted', () => {
  const old = problemExamples.find(
    (example) => problem.parse(example).code === 'client_too_old',
  )
  assert.equal(
    problem.safeParse({ ...problem.parse(old), updateUrl: undefined }).success,
    false,
  )
  const other = problemExamples.find(
    (example) => problem.parse(example).code === 'other_account',
  )
  assert.equal(
    problem.safeParse({ ...problem.parse(other), chosenEmail: null }).success,
    false,
  )
})

test('app status requires an explicit null when there is no update URL', () => {
  assert.equal(
    appStatusResponse.safeParse({ client: 'ok', minBuild: 470 }).success,
    false,
  )
  assert.equal(
    appStatusResponse.safeParse({
      client: 'ok',
      minBuild: 470,
      updateUrl: null,
    }).success,
    true,
  )
})

test('the attempts have disjoint required fields and offset-aware agreement times', () => {
  const [welcome, reauth] = readExamples(
    examplesDirectory,
    'auth-attempts',
  ).map(({ request }) => authAttemptsRequest.parse(request))
  assert.ok(welcome?.intent === 'welcome' && reauth?.intent === 'reauth')
  assert.equal(
    authAttemptsRequest.safeParse({
      ...welcome,
      expectedAccountId: reauth.expectedAccountId,
    }).success,
    false,
  )
  assert.equal(
    authAttemptsRequest.safeParse({ ...reauth, consent: welcome.consent })
      .success,
    false,
  )
  assert.equal(
    authAttemptsRequest.safeParse({
      ...welcome,
      consent: { ...welcome.consent, agreedAt: '2026-12-21T08:20:00' },
    }).success,
    false,
  )
  assert.equal(
    authAttemptsRequest.safeParse({
      ...welcome,
      attemptId: reauth.expectedAccountId,
    }).success,
    false,
  )
})

test('diagnostics enforce the field allowlist and ten-report limit', () => {
  const [example] = readExamples(examplesDirectory, 'diagnostics-reports')
  const { reports } = diagnosticReportsRequest.parse(example.request)
  const [report] = reports
  assert.equal(
    diagnosticReport.safeParse({ ...report, locale: 'ja' }).success,
    false,
  )
  assert.equal(
    diagnosticReport.safeParse({ ...report, kind: 'hang' }).success,
    false,
  )
  assert.equal(
    diagnosticReport.safeParse({
      ...report,
      threads: [
        {
          ...report.threads[0],
          frames: [{ ...report.threads[0].frames[0], address: '123' }],
        },
      ],
    }).success,
    false,
  )
  assert.equal(
    diagnosticReportsRequest.safeParse({ reports: Array(11).fill(report) })
      .success,
    false,
  )
})

test('diagnostics preserve which thread was attributed', () => {
  const [example] = readExamples(examplesDirectory, 'diagnostics-reports')
  const [report] = diagnosticReportsRequest.parse(example.request).reports
  const { threads, ...fields } = report
  assert.deepEqual(
    threads.map((thread) => thread.attributed),
    [false, true],
  )
  const { frames } = threads[1]
  assert.equal(diagnosticReport.safeParse({ ...fields, frames }).success, false)
  assert.equal(
    diagnosticReport.safeParse({ ...fields, threads: [{ frames }] }).success,
    false,
  )
  assert.equal(
    diagnosticReport.safeParse({
      ...fields,
      threads: [{ ...threads[1], threadId: 1 }],
    }).success,
    false,
  )
})

test('diagnostic offsets preserve all 64 bits as decimal text', () => {
  const [example] = readExamples(examplesDirectory, 'diagnostics-reports')
  const [report] = diagnosticReportsRequest.parse(example.request).reports
  const [thread] = report.threads.filter((thread) => thread.attributed)
  const [frame] = thread.frames
  assert.equal(frame.offset, '18446744073709551615')
  assert.equal(
    diagnosticReport.safeParse({
      ...report,
      threads: [
        { ...thread, frames: [{ ...frame, offset: '18446744073709551616' }] },
      ],
    }).success,
    false,
  )
  assert.equal(
    diagnosticReport.safeParse({
      ...report,
      threads: [{ ...thread, frames: [{ ...frame, offset: 100 }] }],
    }).success,
    false,
  )
})

test('configuration values are typed per key', () => {
  assert.equal(remoteConfig['min_build.ios'].safeParse(470).success, true)
  assert.equal(remoteConfig['min_build.ios'].safeParse('470').success, false)
  assert.equal(remoteConfig['min_build.ios'].safeParse(470.5).success, false)
  assert.equal(remoteConfig['paid_gate.enabled'].safeParse(true).success, true)
  assert.equal(remoteConfig['paid_gate.enabled'].safeParse(1).success, false)
})

test('the shared headers require platform, channel, build and UUID', () => {
  const input = {
    'X-HONOME-Platform': 'ios',
    'X-HONOME-Build': '478',
    'X-HONOME-Channel': 'direct',
    'X-Request-Id': '9bc7a99e-8bdc-49ad-a4d6-777eb2a904a4',
  }
  assert.equal(clientHeaders.safeParse(input).success, true)
  assert.equal(
    clientHeaders.safeParse({ ...input, 'X-HONOME-Build': '0' }).success,
    false,
  )
  assert.equal(
    clientHeaders.safeParse({ ...input, 'X-Request-Id': 'invalid' }).success,
    false,
  )
})

test('verified addresses keep punctuation in the local part within the wire bounds', () => {
  const [example] = readExamples(examplesDirectory, 'me')
  const me = routes.me.response.parse(example.response)
  for (const email of ['a..b@example.jp', 'ab.@example.jp', 'a/b@example.jp']) {
    assert.ok(
      routes.me.response.safeParse({ ...me, account: { ...me.account, email } })
        .success,
    )
  }
  for (const email of [
    '',
    'no-at',
    '@example.jp',
    `${'too-long'.repeat(40)}@example.jp`,
    'a\0b@example.jp',
  ]) {
    assert.equal(
      routes.me.response.safeParse({ ...me, account: { ...me.account, email } })
        .success,
      false,
    )
  }
})

test('timestamps accepted on the wire fit the supported Postgres years and UTC offsets', () => {
  const [example] = readExamples(examplesDirectory, 'auth-attempts')
  const request = welcomeAttemptRequest.parse(example.request)
  for (const agreedAt of [
    '0001-01-01T00:00:00Z',
    '9999-12-31T23:59:59Z',
    '2026-01-01T09:00:00+14:00',
    '2026-01-01T09:00:00-14:00',
  ]) {
    assert.ok(
      welcomeAttemptRequest.safeParse({
        ...request,
        consent: { ...request.consent, agreedAt },
      }).success,
    )
  }
  for (const agreedAt of [
    '0000-01-01T00:00:00Z',
    '2026-01-01T09:00:00+23:00',
    '2026-01-01T09:00:00-14:01',
  ]) {
    assert.equal(
      welcomeAttemptRequest.safeParse({
        ...request,
        consent: { ...request.consent, agreedAt },
      }).success,
      false,
    )
  }
})

test('timestamps keep the date-time format in the exported contract', () => {
  const response = JSON.stringify(exported.routes['auth-attempts'].response)
  assert.match(response, /"expiresAt":\{"type":"string","format":"date-time"/)
})
