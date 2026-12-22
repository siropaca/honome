import assert from 'node:assert/strict'
import { after, before, test } from 'node:test'
import { headers } from '@honome/api'
import { systemClock } from '../../src/deps.ts'
import worker, { type Bindings } from '../../src/workers.ts'
import {
  attemptInput,
  expectProblem,
  idToken,
  jwks,
  localAudience,
} from '../support.ts'

import { postgresTestDatabase } from './database.ts'

const engine = postgresTestDatabase()
const limit = { limit: async () => ({ success: true }) }
const bindings = {
  DATABASE: { connectionString: engine.connectionString },
  AUTH_LIMIT: limit,
  DIAGNOSTICS_LIMIT: limit,
  DEV_ADMIN_TOKEN: 'worker-dev-test',
  TEST_GOOGLE_JWKS: JSON.stringify(jwks),
  TEST_GOOGLE_CLIENT_IDS: localAudience,
  GOOGLE_CLIENT_IDS: localAudience,
}

before(engine.start)
after(engine.close)

/** Sends a request using the exact Worker adapters used for deployed traffic. */
function send(
  env: Bindings,
  method: string,
  path: string,
  body?: unknown,
  fault?: string,
) {
  return worker.fetch(
    new Request(`http://localhost${path}`, {
      method,
      headers: {
        [headers.platform]: 'ios',
        [headers.build]: '478',
        [headers.channel]: 'direct',
        [headers.authorization]: 'Bearer worker-dev-test',
        ...(fault ? { [headers.developmentFault]: fault } : {}),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    }),
    env,
  )
}

for (const environment of [
  'production',
  undefined,
  'staging',
  'Development',
  'development',
]) {
  test(`Worker enables development capabilities only for its explicit environment (${environment})`, async () => {
    const env = { ...bindings, ENVIRONMENT: environment }
    const development = environment === 'development'
    const settings = await send(env, 'PUT', '/v1/dev/config/min_build.ios', {
      value: 1,
    })
    assert.equal(settings.status, development ? 204 : 404)
    const health = await send(
      env,
      'GET',
      '/v1/health',
      undefined,
      'unavailable',
    )
    if (development) await expectProblem(health, 'unavailable')
    else assert.equal(health.status, 200)
    const attempt = await attemptInput(systemClock)
    const response = await send(env, 'POST', '/v1/auth/attempts', attempt.body)
    assert.equal(response.status, 200)
    const { nonce } = await response.json()
    const reply = await send(env, 'POST', '/v1/auth/google', {
      attemptId: attempt.body.attemptId,
      attemptSecret: attempt.secret,
      idToken: await idToken(systemClock, {
        nonce,
        sub: 'worker-test-subject',
      }),
    })
    if (development) assert.equal(reply.status, 200)
    else await expectProblem(reply, 'google_token_invalid')
  })
}
