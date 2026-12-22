import { routes } from '@honome/api'
import type { Hono } from 'hono'
import type { Environment, Services } from './context.ts'

/** Exposes a fresh minimum build without changing the normal request cache. */
export function addAppStatus(
  app: Hono<Environment>,
  { deps, config }: Services,
): void {
  app.get(routes['app-status'].path, async (c) => {
    const { minBuild } = await config.read(true)
    const build = c.get('log').build
    return c.json({
      client: build !== undefined && build < minBuild ? 'too_old' : 'ok',
      minBuild,
      updateUrl: deps.config.updateUrl,
    })
  })
}
