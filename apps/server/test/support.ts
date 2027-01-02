import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import {
  authAttemptsResponse,
  authGoogleResponse,
  type ErrorCode,
  errorStatuses,
  headers,
  problem,
  problemMediaType,
  session,
} from '@honome/api'
import {
  assertReleasedProblem,
  checkReleasedContracts,
} from '@honome/api/released'
import { mainAccount } from '@honome/fixtures'
import { exportJWK, generateKeyPair, type JWTPayload, SignJWT } from 'jose'
import { createApp } from '../src/app.ts'
import {
  developmentVerifier,
  googleVerifier,
  testIssuer,
} from '../src/auth/google.ts'
import { base64url, randomSecret, sha256, timeId } from '../src/auth/tokens.ts'
import { welcomeStartBundleId } from '../src/consent/bundles.ts'
import type { Clock, Db, Deps, LogEntry, ServerConfig } from '../src/deps.ts'
import { systemRandom } from '../src/deps.ts'
import type { Metadata } from '../src/routes/context.ts'

export const epoch = Date.parse('2026-12-22T00:00:00Z')
export const prodAudience = 'prod.example.com'
export const devAudience = 'dev.example.com'
export const localAudience = 'local.example.com'
const releases = checkReleasedContracts(1)

const keyPair = await generateKeyPair('RS256', { extractable: true })
export const jwk = {
  ...(await exportJWK(keyPair.publicKey)),
  kid: 'test-key',
  alg: 'RS256',
}
export const jwks = { keys: [jwk] }

/** Makes a mutable clock for testing input, cache and retention boundaries. */
export function fakeClock() {
  let time = epoch
  return {
    now: () => time,
    sleep: async (ms: number) => {
      time += ms
    },
    advance: (ms: number) => {
      time += ms
    },
  } satisfies Clock & { advance: (ms: number) => void }
}

/** Signs a token from the normal or test issuer without contacting Google. */
export async function idToken(
  clock: Clock,
  overrides: JWTPayload = {},
  kid = jwk.kid,
): Promise<string> {
  const seconds = Math.floor(clock.now() / 1000)
  return new SignJWT({
    sub: 'google-subject',
    email: mainAccount.email,
    email_verified: true,
    iss: testIssuer,
    aud: localAudience,
    iat: seconds,
    exp: seconds + 3600,
    ...overrides,
  })
    .setProtectedHeader({ alg: 'RS256', kid })
    .sign(keyPair.privateKey)
}

/** Makes an app harness, allowing tests to replace individual adapters. */
export function harness(
  db: Db,
  config: ServerConfig = {
    environment: 'development',
    updateUrl: null,
    adminToken: 'test-admin',
  },
  overrides: Partial<Deps> = {},
) {
  const clock = fakeClock()
  const logs: LogEntry[] = []
  const google = googleVerifier({
    clock,
    clientIds: [
      config.environment === 'development' ? devAudience : prodAudience,
    ],
    fetchKeys: async () => Response.json(jwks),
  })
  const deps: Deps = {
    db,
    clock,
    config,
    google:
      config.environment === 'development'
        ? developmentVerifier(google, {
            clock,
            clientIds: [localAudience],
            jwks,
          })
        : google,
    random: systemRandom,
    rateLimiter: { allow: async () => true },
    logger: (entry) => {
      logs.push(entry)
    },
    ...overrides,
  }
  const app = createApp(deps)
  return { app, deps, clock, logs }
}

type App = ReturnType<typeof createApp>
type TestApp = Pick<ReturnType<typeof harness>, 'app' | 'deps'>
interface Options {
  body?: unknown
  raw?: BodyInit
  bearer?: string
  build?: number
  channel?: 'direct' | 'store'
  metadata?: Metadata
  extraHeaders?: Record<string, string>
}

/** Sends a client request through the normal HTTP entry. */
export async function send(
  app: App,
  method: string,
  path: string,
  options: Options = {},
): Promise<Response> {
  const init: RequestInit & { duplex: 'half' } = {
    method,
    headers: {
      [headers.platform]: 'ios',
      [headers.build]: String(options.build ?? 478),
      [headers.channel]: options.channel ?? 'direct',
      ...(options.bearer ? { Authorization: `Bearer ${options.bearer}` } : {}),
      ...options.extraHeaders,
    },
    body:
      options.raw ??
      (options.body === undefined ? undefined : JSON.stringify(options.body)),
    duplex: 'half',
  }
  return app.fetch(
    new Request(`http://localhost${path}`, init),
    options.metadata ?? {
      ip: '192.0.2.5',
      colo: 'NRT',
    },
  )
}

/** Asserts a current and released problem response and returns its extension fields. */
export async function expectProblem(response: Response, code: ErrorCode) {
  const body = problem.parse(await response.json())
  assert.equal(response.status, errorStatuses[code], JSON.stringify(body))
  assert.equal(body.code, code)
  assert.equal(response.headers.get('content-type'), problemMediaType)
  assertReleasedProblem(releases, body)
  return body
}

/** Creates the client-held secret and the public request for an attempt. */
export async function attemptInput(clock: Clock, expectedAccountId?: string) {
  const secret = randomSecret(systemRandom)
  const base = {
    attemptId: timeId(clock.now(), systemRandom),
    secretHash: base64url(
      await sha256(Uint8Array.from(Buffer.from(secret, 'base64url'))),
    ),
  }
  const body = expectedAccountId
    ? { ...base, intent: 'reauth' as const, expectedAccountId }
    : {
        ...base,
        intent: 'welcome' as const,
        consent: {
          bundle: welcomeStartBundleId,
          agreedAt: new Date(clock.now()).toISOString(),
        },
      }
  return { secret, body }
}

/** Creates a real attempt and prepares its signed Google request. */
export async function begin(
  test: TestApp,
  claims: JWTPayload = {},
  expectedAccountId?: string,
) {
  const input = await attemptInput(test.deps.clock, expectedAccountId)
  const response = await send(test.app, 'POST', '/v1/auth/attempts', {
    body: input.body,
  })
  assert.equal(response.status, 200)
  const attempt = authAttemptsResponse.parse(await response.json())
  const request = {
    attemptId: input.body.attemptId,
    attemptSecret: input.secret,
    idToken: await idToken(test.deps.clock, {
      nonce: attempt.nonce,
      ...claims,
    }),
  }
  return { ...input, ...attempt, request }
}

/** Completes a welcome or reauth request and decodes its response. */
export async function finish(test: TestApp, request: object) {
  const response = await send(test.app, 'POST', '/v1/auth/google', {
    body: request,
  })
  assert.equal(response.status, 200, await response.clone().text())
  return authGoogleResponse.parse(await response.json())
}

/** Signs in through both public endpoints. */
export async function login(
  test: TestApp,
  claims: JWTPayload = {},
  expectedAccountId?: string,
) {
  const attempt = await begin(test, claims, expectedAccountId)
  return finish(test, attempt.request)
}

/** Rotates through the real HTTP route and decodes its response. */
export async function rotate(test: TestApp, refreshToken: string) {
  const response = await send(test.app, 'POST', '/v1/auth/refresh', {
    body: { refreshToken },
  })
  assert.equal(response.status, 200, await response.clone().text())
  return session.parse(await response.json())
}

/** Reads a single numeric count from Postgres. */
export async function count(db: Db, query: string): Promise<number> {
  const [{ count }] = await db.query<{ count: number }>(query)
  return count
}

/** Clears only per-user data from the dedicated test database. */
export async function reset(db: Db): Promise<void> {
  await db.query(`truncate accounts, account_identities, auth_attempts, sessions, refresh_tokens,
    access_tokens, consent_events, diagnostic_reports, remote_config, remote_config_history, sync_heads, record_changes, photo_objects, items, photos, item_photos, photo_sources, photo_locations, removed_items, meals, memberships, item_locations, shops, place_decisions, roll_results, usage_events, meal_questions`)
}

/** Reads the crash example already maintained by the shared API. */
export async function crashReport() {
  const { routes } = await import('@honome/api')
  const [sample] = JSON.parse(
    await readFile(
      new URL(
        '../../../packages/api/examples/diagnostics-reports.json',
        import.meta.url,
      ),
      'utf8',
    ),
  ) as { request: unknown }[]
  return routes['diagnostics-reports'].request.parse(sample.request).reports[0]
}
