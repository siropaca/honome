import assert from 'node:assert/strict'
import { test } from 'node:test'
import { headers } from '@honome/api'
import worker from '../src/workers.ts'
import { expectProblem } from './support.ts'

test('the whole Worker request returns 503 before the sign-in client gives up', async (t) => {
  // Drive the deadline by hand: real seconds stretch when the machine is busy or asleep.
  const deadline = new AbortController()
  const limits: number[] = []
  t.mock.method(AbortSignal, 'timeout', (milliseconds: number) => {
    limits.push(milliseconds)
    return deadline.signal
  })
  const env = {
    ENVIRONMENT: 'production',
    DIAGNOSTICS_LIMIT: { limit: async () => ({ success: true }) },
    AUTH_LIMIT: {
      limit: async () => {
        deadline.abort(
          new DOMException('The operation timed out.', 'TimeoutError'),
        )
        return new Promise<{ success: boolean }>(() => {})
      },
    },
  }
  const request = new Request('http://localhost/v1/auth/attempts', {
    method: 'POST',
    headers: {
      [headers.platform]: 'ios',
      [headers.build]: '478',
      [headers.channel]: 'direct',
    },
  })
  await expectProblem(await worker.fetch(request, env), 'unavailable')
  assert.equal(limits.length, 1)
  assert.ok(limits.every((limit) => limit < 15_000))
})
