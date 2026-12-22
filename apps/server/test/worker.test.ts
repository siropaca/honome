import assert from 'node:assert/strict'
import { test } from 'node:test'
import { headers } from '@honome/api'
import worker from '../src/workers.ts'
import { expectProblem } from './support.ts'

test('the whole Worker request returns 503 before the sign-in client gives up', async () => {
  const env = {
    ENVIRONMENT: 'production',
    DIAGNOSTICS_LIMIT: { limit: async () => ({ success: true }) },
    AUTH_LIMIT: {
      limit: async () => {
        await new Promise<void>((resolve) => setTimeout(resolve, 15_100))
        return { success: true }
      },
    },
  }
  const start = performance.now()
  const request = new Request('http://localhost/v1/auth/attempts', {
    method: 'POST',
    headers: {
      [headers.platform]: 'ios',
      [headers.build]: '478',
      [headers.channel]: 'direct',
    },
  })
  await expectProblem(await worker.fetch(request, env), 'unavailable')
  assert.ok(performance.now() - start < 15_000)
})
