import assert from 'node:assert/strict'
import { test } from 'node:test'
import { routes } from '@honome/api'
import { runRecordSmoke } from '../scripts/record-smoke.ts'

for (const removalFails of [false, true]) {
  test(
    removalFails
      ? 'smoke revokes both sessions after a failed removal and preserves the original failure'
      : 'smoke retires the saved item and revokes both sessions after a failed receipt',
    async () => {
      let saveRequests = 0
      let removals = 0
      let retired = 0
      let revoked = 0
      await assert.rejects(
        runRecordSmoke(false, (dispatch) => async (request) => {
          const path = new URL(request.url).pathname
          if (path === routes['records-commit'].path) {
            const { operations } = routes['records-commit'].request.parse(
              await request.clone().json(),
            )
            if (operations[0].kind === 'save' && ++saveRequests === 2) {
              return new Response(null, { status: 503 })
            }
            if (operations[0].kind === 'remove') {
              removals++
              if (removalFails) return new Response(null, { status: 503 })
              const response = await dispatch(request)
              const received = routes['records-commit'].response.parse(
                await response.clone().json(),
              )
              if (received.results[0]?.entry?.kind === 'remove') retired++
              return response
            }
          }
          if (path === routes['auth-revoke'].path) {
            const { refreshTokens } = routes['auth-revoke'].request.parse(
              await request.clone().json(),
            )
            const response = await dispatch(request)
            if (response.status === 204) revoked += refreshTokens.length
            return response
          }
          return dispatch(request)
        }),
        { message: '確定 HTTP 503' },
      )
      assert.equal(saveRequests, 2)
      assert.equal(removals, 1)
      assert.equal(retired, removalFails ? 0 : 1)
      assert.equal(revoked, 2)
    },
  )
}
