import { routes } from '@honome/api'
import type { Hono } from 'hono'
import { createAttempt, googleSignIn } from '../auth/attempts.ts'
import { refresh, revoke } from '../auth/sessions.ts'
import { type Environment, parseBody, type Services } from './context.ts'

/** Registers login attempts, sign-in, rotation and revocation. */
export function addAuth(
  app: Hono<Environment>,
  { deps, config }: Services,
): void {
  const attempts = routes['auth-attempts']
  const google = routes['auth-google']
  const rotation = routes['auth-refresh']
  const revocation = routes['auth-revoke']
  app.post(attempts.path, async (c) => {
    const input = await parseBody(c, attempts.request)
    const build = c.get('log').build
    if (build === undefined) throw new Error('Client build required')
    const { minBuild } = await config.read()
    return c.json(await createAttempt(deps, input, build, minBuild))
  })
  app.post(google.path, async (c) =>
    c.json(await googleSignIn(deps, await parseBody(c, google.request))),
  )
  app.post(rotation.path, async (c) => {
    const { refreshToken } = await parseBody(c, rotation.request)
    return c.json(await refresh(deps, refreshToken))
  })
  app.post(revocation.path, async (c) => {
    const { refreshTokens } = await parseBody(c, revocation.request)
    await revoke(deps, refreshTokens)
    return c.body(null, 204)
  })
}
