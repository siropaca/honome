import assert from 'node:assert/strict'
import { cp, mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { apiJsonSchema, type RouteName, routes } from '@honome/api'
import {
  assertReleasedProblem,
  assertReleasedResponse,
  checkReleasedContracts,
  type ReleasedBuild,
} from '@honome/api/released'
import { publishedWelcomeBundles } from '@honome/copy'
import { startPGlite } from '../scripts/pglite.ts'
import { decodeBase64url, sha256 } from '../src/auth/tokens.ts'
import {
  registerDocuments,
  welcomeStartBundleId,
} from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import { type Db, systemRandom } from '../src/deps.ts'
import { releasedRecordFixture } from './released-records.ts'
import {
  begin,
  expectProblem,
  fakeClock,
  harness,
  login,
  reset,
  send,
} from './support.ts'

/** Sends the saved body verbatim after preparing its fixture credentials on the server. */
async function sendExample(
  db: Db,
  name: RouteName,
  example: Parameters<typeof releasedRecordFixture>[1],
  build: number,
) {
  const clock = fakeClock()
  const route = routes[name]
  const { request: body, requestHeaders } = example
  const fixture = releasedRecordFixture(name, example, db, clock.now())
  const testApp = harness(
    db,
    undefined,
    fixture
      ? {
          photos: fixture.photos,
          random: { ...systemRandom, uuid: () => fixture.owner },
        }
      : {},
  )
  let bearer: string | undefined

  if (name === 'auth-google') {
    const request = routes['auth-google'].request.parse(body)
    await db.query(
      `insert into auth_attempts (id, secret_hash, nonce, intent, consent_bundle, agreed_at, platform,
         app_build, created_at, expires_at) values ($1, $2, $3, 'welcome', 'welcome-draft-1', $4, 'ios', $5, $4, $6)`,
      [
        request.attemptId,
        await sha256(decodeBase64url(request.attemptSecret)),
        'released-nonce',
        new Date(clock.now()),
        build,
        new Date(clock.now() + 900_000),
      ],
    )
    // Released examples carry placeholder JWTs. The rest of the path uses the real database.
    testApp.deps.google.verify = async (token) => {
      assert.equal(token, request.idToken)
      return {
        nonce: 'released-nonce',
        subject: 'released-sub',
        email: 'released@example.com',
        clientId: 'released.example.com',
      }
    }
  }
  if (
    route.auth === 'accessToken' ||
    name === 'auth-refresh' ||
    name === 'auth-revoke'
  ) {
    const { session } = await login(testApp)
    bearer = session.accessToken
    if (name === 'auth-refresh') {
      const { refreshToken } = routes[name].request.parse(body)
      await db.query(
        'update refresh_tokens set token_hash = $1 where token_hash = $2',
        [await sha256(refreshToken), await sha256(session.refreshToken)],
      )
    }
    if (name === 'auth-revoke') {
      const { refreshTokens } = routes[name].request.parse(body)
      const [token] = refreshTokens
      await db.query(
        'update refresh_tokens set token_hash = $1 where token_hash = $2',
        [await sha256(token), await sha256(session.refreshToken)],
      )
    }
  }
  const raw = await fixture?.prepare()
  return send(testApp.app, route.method, route.path, {
    build,
    body: body ?? undefined,
    raw,
    bearer,
    extraHeaders: requestHeaders ? { ...requestHeaders } : undefined,
  })
}

/** Replays all published request examples against the current app and all active readers. */
async function replay(
  db: Db,
  builds: readonly ReleasedBuild[],
  arrangementPending = false,
) {
  for (const release of builds) {
    for (const [name, saved] of release.routes) {
      for (const example of saved.examples) {
        await reset(db)
        const response = await sendExample(db, name, example, release.build)
        // Only the synthetic snapshot contains arrangements before store 3.
        if (arrangementPending && name === 'records-commit') {
          const request = routes[name].request.parse(example.request)
          if (request.operations.some(({ kind }) => kind === 'arrange')) {
            const problem = await expectProblem(response, 'invalid_request')
            assertReleasedProblem(builds, problem)
            const rows = await db.query(
              "select 1 from record_changes where account_id=$1 and kind='arrange'",
              [request.owner],
            )
            assert.equal(rows.length, 0)
            continue
          }
        }
        if (name === 'auth-attempts') {
          const request = routes[name].request.parse(example.request)
          if (
            request.intent === 'welcome' &&
            request.consent.bundle !== welcomeStartBundleId &&
            publishedWelcomeBundles.some(
              ({ id }) => id === request.consent.bundle,
            )
          ) {
            const problem = await expectProblem(response, 'client_too_old')
            assertReleasedProblem(builds, problem)
            continue
          }
        }
        assert.equal(
          response.status,
          routes[name].status,
          await response.clone().text(),
        )
        const body: unknown =
          routes[name].response === null ? null : await response.json()
        assertReleasedResponse(builds, name, body)
        if (name === 'records-commit')
          assert.deepEqual(
            routes[name].response
              .parse(body)
              .results.map((result) => result.result),
            routes[name].response
              .parse(example.response)
              .results.map((result) => result.result),
          )
        if (name === 'photos-prepare')
          assert.equal(
            routes[name].response.parse(body).state,
            routes[name].response.parse(example.response).state,
          )
        if (name === 'usage-events')
          assert.deepEqual(
            routes[name].response.parse(body),
            routes[name].response.parse(example.response),
          )
        if (name === 'photos-read') {
          for (const [header, value] of Object.entries(
            example.responseHeaders ?? {},
          ))
            assert.equal(response.headers.get(header), value)
          assert.equal(
            (await response.arrayBuffer()).byteLength,
            Number(example.responseHeaders?.['Content-Length']),
          )
        }
      }
    }
  }
}

test('active released API snapshots are replayed through the current server', async (context) => {
  const engine = await startPGlite()
  const folder = await mkdtemp(join(tmpdir(), 'honome-released-'))
  try {
    await migrate(engine.db)
    await registerDocuments(engine.db)
    const currentStatus = await send(
      harness(engine.db).app,
      'GET',
      '/v1/app/status',
    )
    const { minBuild } = routes['app-status'].response.parse(
      await currentStatus.json(),
    )
    const published = checkReleasedContracts(minBuild)
    await replay(engine.db, published)
    for (const { build } of published)
      context.diagnostic(`Replayed released build ${build}`)

    // Also exercise the current contract and an older consent prompt.
    const sample = join(folder, '478')
    await mkdir(sample)
    await writeFile(
      join(sample, 'contract.json'),
      JSON.stringify(apiJsonSchema()),
    )
    await cp(
      new URL('../../../packages/api/examples/', import.meta.url),
      join(sample, 'examples'),
      { recursive: true },
    )
    const builds = checkReleasedContracts(minBuild, pathToFileURL(`${folder}/`))
    assert.equal(builds.length, 1)
    await replay(engine.db, builds, true)
    const attemptsPath = join(sample, 'examples', 'auth-attempts.json')
    const currentExamples: unknown = JSON.parse(
      await readFile(attemptsPath, 'utf8'),
    )
    const oldExamples = JSON.stringify(currentExamples).replace(
      welcomeStartBundleId,
      'welcome-draft-1',
    )
    await writeFile(attemptsPath, oldExamples)
    await replay(
      engine.db,
      checkReleasedContracts(minBuild, pathToFileURL(`${folder}/`)),
      true,
    )
    assert.throws(() => assertReleasedResponse(builds, 'me', { account: null }))
    await reset(engine.db)
    const t = harness(engine.db)
    const missing = await begin(t, {}, crypto.randomUUID())
    const problem = await send(t.app, 'POST', '/v1/auth/google', {
      body: missing.request,
    })
    const response = await expectProblem(problem, 'account_not_found')
    assertReleasedProblem(builds, response)
  } finally {
    await engine.close()
    await rm(folder, { recursive: true, force: true })
  }
})
