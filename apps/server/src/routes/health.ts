import { routes } from '@honome/api'
import type { Hono } from 'hono'
import { fail } from '../errors.ts'
import type { Environment, Services } from './context.ts'

/** Answers an unauthenticated probe after testing database connectivity. */
export function addHealth(app: Hono<Environment>, { deps }: Services): void {
  app.get(routes.health.path, async (c) => {
    try {
      await deps.db.query('select 1')
    } catch {
      fail('unavailable')
    }
    return c.json({ ok: true } as const)
  })
}
