import { clientHeaders, developmentPaths, headers, routes } from '@honome/api'
import { Hono } from 'hono'
import * as z from 'zod'
import { configReader } from './config.ts'
import { withinDeadline } from './deadline.ts'
import type { Deps, LogEntry } from './deps.ts'
import { ApiError, fail, problemResponse, publicError } from './errors.ts'
import { clientIp, isPrivateRecordPath, writeLog } from './log.ts'
import { addAppStatus } from './routes/app.ts'
import { addAuth } from './routes/auth.ts'
import { addRecordCommit } from './routes/commit.ts'
import type { Environment } from './routes/context.ts'
import { addDevelopment, devFault } from './routes/dev.ts'
import { addDiagnostics } from './routes/diagnostics.ts'
import { addHealth } from './routes/health.ts'
import { addMe } from './routes/me.ts'
import { addPhotoRoutes } from './routes/photos.ts'
import { addQuestions } from './routes/questions.ts'
import { addRecordReads } from './routes/records.ts'
import { addUsage } from './routes/usage.ts'

const guid = z.guid()
const publicRoutes = new Map<string, (typeof routes)[keyof typeof routes]>(
  Object.values(routes).map((route) => [route.path, route]),
)
const devRoutes = new Set<string>(
  Object.values(developmentPaths).filter((path) => !path.includes('*')),
)

/** Builds a Web Request/Response app with no Cloudflare dependencies. */
export function createApp(deps: Deps) {
  const app = new Hono<Environment>()
  const config = configReader(deps)
  const development = deps.config.environment === 'development'
  const services = { deps, config }

  app.onError((error, c) => {
    const log = c.get('log')
    const { detail } = publicError(error)
    log.code = detail.code
    return problemResponse(detail, log.requestId ?? deps.random.uuid())
  })

  app.use('*', async (c, next) => {
    const started = deps.clock.now()
    const route = publicRoutes.get(c.req.path)
    const suppliedId =
      route && !isPrivateRecordPath(route.path)
        ? c.req.header(headers.requestId)
        : undefined
    const requestId =
      guid.safeParse(suppliedId).success && suppliedId
        ? suppliedId
        : deps.random.uuid()
    const isDevRoute = development && devRoutes.has(c.req.path)
    const ipLimit =
      c.req.path.startsWith('/v1/auth/') ||
      c.req.path === routes['app-status'].path
    const ip = ipLimit ? clientIp(c.env?.ip) : undefined
    const colo = c.env?.colo
    const log: LogEntry = {
      time: new Date(started).toISOString(),
      requestId,
      route: route?.path ?? (isDevRoute ? c.req.path : 'unmatched'),
      method: /^(GET|HEAD|POST|PUT|DELETE|PATCH|OPTIONS)$/.test(c.req.method)
        ? c.req.method
        : 'OTHER',
      status: 500,
      durationMs: 0,
      ip,
      colo: colo && /^[A-Z]{3}$/.test(colo) ? colo : undefined,
    }
    c.set('log', log)
    c.header(headers.requestId, requestId)
    c.header('Cache-Control', 'no-store')
    try {
      await withinDeadline(c.env?.deadline, async () => {
        const parsed = clientHeaders.safeParse({
          [headers.platform]: c.req.header(headers.platform),
          [headers.build]: c.req.header(headers.build),
          [headers.channel]: c.req.header(headers.channel),
          [headers.requestId]: requestId,
        })
        if (parsed.success) {
          log.platform = parsed.data[headers.platform]
          log.build = Number(parsed.data[headers.build])
          log.channel = parsed.data[headers.channel]
        }

        if (ipLimit && !(await deps.rateLimiter.allow('auth', ip ?? 'unknown')))
          fail('rate_limited')
        const needsBuild =
          route?.minimumBuild ??
          (c.req.path.startsWith('/v1/') && !c.req.path.startsWith('/v1/dev/'))
        if (
          (route && route.path !== routes.health.path) ||
          needsBuild ||
          isDevRoute
        ) {
          if (log.build === undefined) fail('invalid_request')
          if (
            log.channel === 'store' &&
            !storeUpdateConfigured(deps.config.updateUrl)
          )
            fail('unavailable')
          if (needsBuild) {
            const { minBuild } = await config.read()
            if (log.build < minBuild) {
              throw new ApiError({
                code: 'client_too_old',
                minBuild,
                updateUrl: deps.config.updateUrl,
              })
            }
          }
        }

        await next()
      })
    } catch (error) {
      const { detail } = publicError(error)
      log.code = detail.code
      c.res = problemResponse(detail, requestId)
    } finally {
      log.status = c.res.status
      log.durationMs = Math.max(0, deps.clock.now() - started)
      writeLog(deps, log)
    }
  })

  if (development) app.use('/v1/*', devFault(deps.clock))
  addHealth(app, services)
  addAppStatus(app, services)
  addAuth(app, services)
  addMe(app, services)
  addDiagnostics(app, services)
  if (development) {
    addRecordReads(app, services)
    addQuestions(app, services)
    addRecordCommit(app, services)
    addPhotoRoutes(app, services)
    addUsage(app, services)
    addDevelopment(app, services)
  }
  app.notFound((c) => c.body(null, 404))
  return app
}

/** Checks the App Store setting for a client distributed through the store. */
function storeUpdateConfigured(value: string | null): boolean {
  const url = value === null ? null : URL.parse(value)
  return url?.protocol === 'https:' && url.hostname === 'apps.apple.com'
}
