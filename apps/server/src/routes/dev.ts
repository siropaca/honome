import { developmentPaths, email, headers, remoteConfig } from '@honome/api'
import type { Hono, MiddlewareHandler } from 'hono'
import * as z from 'zod'
import { revokeSession } from '../auth/sessions.ts'
import { equalDigests, sha256 } from '../auth/tokens.ts'
import { overrideConfig } from '../config.ts'
import type { Clock } from '../deps.ts'
import { fail } from '../errors.ts'
import {
  currentAccess,
  type Environment,
  parseBody,
  type Services,
} from './context.ts'
import { requireFeature } from './me.ts'

/** Reads the explicit delay for the development client's timeout test. */
export function faultDelay(fault: string | null | undefined): number {
  const delay = /^slow=([1-9][0-9]{0,4})$/.exec(fault ?? '')
  const ms = Number(delay?.[1])
  return ms <= 20_000 ? ms : 0
}

/** Applies development fault injection before route logic can commit a write. */
export function devFault(clock: Clock): MiddlewareHandler<Environment> {
  return async (c, next) => {
    const fault = c.req.header(headers.developmentFault)
    if (fault === 'unavailable') fail('unavailable')
    if (fault === 'google-rejected' && c.req.path === '/v1/auth/google')
      fail('google_token_invalid')
    const delay = faultDelay(fault)
    if (delay) await clock.sleep(delay)
    await next()
  }
}

const devEmail = z.strictObject({ email })

/** Registers development-only config and authenticated account tooling. */
export function addDevelopment(
  app: Hono<Environment>,
  services: Services,
): void {
  const { deps, config } = services
  if (deps.config.environment !== 'development') return
  const adminHash = deps.config.adminToken
    ? sha256(deps.config.adminToken)
    : undefined
  app.use(developmentPaths.config, async (c, next) => {
    const token = c.req
      .header(headers.authorization)
      ?.match(/^Bearer (\S+)$/i)?.[1]
    if (
      !adminHash ||
      !token ||
      !equalDigests(await adminHash, await sha256(token))
    ) {
      fail('access_token_invalid')
    }
    await next()
  })

  for (const key of ['min_build.ios', 'paid_gate.enabled'] as const) {
    const path =
      key === 'min_build.ios'
        ? developmentPaths.minBuild
        : developmentPaths.paidGate
    const schema = z.strictObject({ value: remoteConfig[key].nullable() })
    app.put(path, async (c) => {
      const { value } = await parseBody(c, schema)
      await overrideConfig(deps, key, value)
      config.invalidate()
      return c.body(null, 204)
    })
  }

  app.get(
    developmentPaths.gated,
    async (c, next) => {
      await currentAccess(c, deps)
      await next()
    },
    requireFeature(services, 'premium'),
    (c) => c.json({ ok: true }),
  )

  app.post(developmentPaths.revokeCurrentSession, async (c) => {
    const { sessionId } = await currentAccess(c, deps)
    await deps.db.transaction((sql) =>
      revokeSession(sql, sessionId, deps.clock.now(), 'operator'),
    )
    return c.body(null, 204)
  })
  app.post(developmentPaths.currentEmail, async (c) => {
    const { identityId } = await currentAccess(c, deps)
    const input = await parseBody(c, devEmail)
    await deps.db.query(
      'update account_identities set email = $2, updated_at = $3 where id = $1',
      [identityId, input.email, new Date(deps.clock.now())],
    )
    return c.body(null, 204)
  })
}
