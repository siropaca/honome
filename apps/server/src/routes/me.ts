import { routes } from '@honome/api'
import type { Hono, MiddlewareHandler } from 'hono'
import { readPrivacyConsent } from '../consent/privacy.ts'
import { fail } from '../errors.ts'
import { currentAccess, type Environment, type Services } from './context.ts'

/** Shares the same entitlement decision between feature discovery and authorization. */
async function available(
  { config }: Services,
  feature: 'premium',
): Promise<boolean> {
  const { paidGate } = await config.read()
  return feature === 'premium' && !paidGate
}

/** Gates a route by the entitlement model used by /me. */
export function requireFeature(
  services: Services,
  feature: 'premium',
): MiddlewareHandler<Environment> {
  return async (_c, next) => {
    if (!(await available(services, feature))) fail('entitlement_required')
    await next()
  }
}

/** Returns the account, session, feature availability and privacy consent. */
export function addMe(app: Hono<Environment>, services: Services): void {
  app.get(routes.me.path, async (c) => {
    const access = await currentAccess(c, services.deps)
    const [premium, privacy] = await Promise.all([
      available(services, 'premium'),
      readPrivacyConsent(services.deps.db, access.accountId),
    ])
    return c.json({
      account: { id: access.accountId, email: access.email },
      session: { id: access.sessionId },
      features: { premium },
      consents: { privacy },
    })
  })
}
