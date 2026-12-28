import { AsyncLocalStorage } from 'node:async_hooks'
import { headers, routes, updateUrl } from '@honome/api'
import type { JSONWebKeySet } from 'jose'
import pg from 'pg'
import { createApp } from './app.ts'
import {
  clientIdList,
  developmentVerifier,
  googleVerifier,
} from './auth/google.ts'
import { cleanup } from './db/cleanup.ts'
import { pgDb } from './db/client.ts'
import { prepareDeadline } from './deadline.ts'
import {
  type Db,
  type Deps,
  type ServerConfig,
  systemClock,
  systemRandom,
} from './deps.ts'
import { fail, problemResponse, publicError } from './errors.ts'
import { writeLog } from './log.ts'
import { boundPhotoStore, type PhotoBinding } from './records/photo-binding.ts'
import { faultDelay } from './routes/dev.ts'
import { expireUsage, usageExpiryBudgetMs } from './usage/expiry.ts'

interface RateLimitBinding {
  /** Charges the native Cloudflare Rate Limiting binding. */
  limit(options: { key: string }): Promise<{ success: boolean }>
}

export interface Bindings {
  ENVIRONMENT?: string
  DATABASE?: { connectionString: string }
  PHOTO_WORKER?: PhotoBinding
  AUTH_LIMIT: RateLimitBinding
  DIAGNOSTICS_LIMIT: RateLimitBinding
  RECORD_READ_LIMIT?: RateLimitBinding
  RECORD_WRITE_LIMIT?: RateLimitBinding
  PHOTO_TRANSFER_LIMIT?: RateLimitBinding
  PHOTO_PREVIEW_LIMIT?: RateLimitBinding
  USAGE_LIMIT?: RateLimitBinding
  GOOGLE_CLIENT_IDS?: string
  UPDATE_URL?: string
  DEV_ADMIN_TOKEN?: string
  TEST_GOOGLE_JWKS?: string
  TEST_GOOGLE_CLIENT_IDS?: string
}

interface WorkerRequest extends Request {
  cf?: { colo?: string }
}

interface Runtime {
  development: boolean
  app: ReturnType<typeof createApp>
}

const logger: Deps['logger'] = (entry) => console.log(entry)
const runtimes = new WeakMap<Bindings, Runtime>()
const requestDeadline = new AsyncLocalStorage<AbortSignal>()

/** Uses a short-lived postgres client for each query or transaction through Hyperdrive. */
function workerDatabase(binding: Bindings['DATABASE']): Db {
  /** Keeps database I/O in its originating Worker request. */
  async function use<Result>(
    work: (db: Db) => Promise<Result>,
  ): Promise<Result> {
    const deadline = requestDeadline.getStore()
    if (deadline?.aborted || !binding?.connectionString) fail('unavailable')
    const pool = new pg.Pool({
      connectionString: binding.connectionString,
      max: 1,
      connectionTimeoutMillis: 3_000,
      query_timeout: deadline ? 5_000 : 10_000,
    })
    pool.on('error', () => undefined)
    try {
      return await work(pgDb(pool, deadline))
    } finally {
      await pool.end()
    }
  }
  return {
    query: (statement, parameters) =>
      use((db) => db.query(statement, parameters)),
    transaction: (work) => use((db) => db.transaction(work)),
  }
}

/** Assembles the Worker adapters; only completed cache values survive a request. */
export function createWorkerDeps(env: Bindings): Deps {
  const url = updateUrl.parse(env.UPDATE_URL ?? null)
  const config: ServerConfig =
    env.ENVIRONMENT === 'development'
      ? {
          environment: 'development',
          updateUrl: url,
          adminToken: env.DEV_ADMIN_TOKEN,
        }
      : { environment: 'production', updateUrl: url }
  const google = googleVerifier({
    clock: systemClock,
    clientIds: clientIdList(env.GOOGLE_CLIENT_IDS),
  })
  const deps: Deps = {
    db: workerDatabase(env.DATABASE),
    photos: env.PHOTO_WORKER
      ? boundPhotoStore(env.PHOTO_WORKER, () => requestDeadline.getStore())
      : undefined,
    clock: systemClock,
    random: systemRandom,
    config,
    google:
      config.environment === 'development' && env.TEST_GOOGLE_JWKS
        ? developmentVerifier(google, {
            clock: systemClock,
            clientIds: clientIdList(env.TEST_GOOGLE_CLIENT_IDS),
            jwks: JSON.parse(env.TEST_GOOGLE_JWKS) as JSONWebKeySet,
          })
        : google,
    logger,
    rateLimiter: {
      allow: async (bucket, key) => {
        const limiter = {
          auth: env.AUTH_LIMIT,
          diagnostics: env.DIAGNOSTICS_LIMIT,
          recordRead: env.RECORD_READ_LIMIT,
          recordWrite: env.RECORD_WRITE_LIMIT,
          photoTransfer: env.PHOTO_TRANSFER_LIMIT,
          photoPreview: env.PHOTO_PREVIEW_LIMIT,
          usage: env.USAGE_LIMIT,
        }[bucket]
        if (!limiter) fail('unavailable')
        try {
          return (await limiter.limit({ key })).success
        } catch {
          fail('unavailable')
        }
      },
    },
  }
  return deps
}

/** Reuses per-isolate caches while keeping each database lease in its request. */
function runtime(env: Bindings): Runtime {
  const current = runtimes.get(env)
  if (current) return current
  const deps = createWorkerDeps(env)
  const value = {
    development: deps.config.environment === 'development',
    app: createApp(deps),
  }
  runtimes.set(env, value)
  return value
}

export default {
  fetch: async (request: WorkerRequest, env: Bindings): Promise<Response> => {
    const start = systemClock.now()
    try {
      const { app, development } = runtime(env)
      const pathname = new URL(request.url).pathname
      const transfer =
        pathname === routes['photos-content'].path ||
        pathname === routes['photos-read'].path
      const limit = transfer
        ? 600_000
        : pathname === routes['app-status'].path
          ? 8_000
          : 12_000
      // The explicit slow fault must still be able to exercise the client's timeout.
      const injected = development
        ? faultDelay(request.headers.get(headers.developmentFault))
        : 0
      const prepare =
        request.method === 'POST' && pathname === routes['photos-prepare'].path
          ? prepareDeadline(request.signal, injected)
          : undefined
      const deadline =
        prepare?.signal ??
        AbortSignal.any([request.signal, AbortSignal.timeout(limit + injected)])
      try {
        return await requestDeadline.run(deadline, () =>
          app.fetch(request, {
            ip: request.headers.get('CF-Connecting-IP') ?? undefined,
            colo: request.cf?.colo,
            deadline,
            runWithDeadline: (signal, work) =>
              requestDeadline.run(signal, work),
            extendForPhotoReread: prepare?.extendForReread,
          }),
        )
      } finally {
        prepare?.close()
      }
    } catch (error) {
      const requestId = systemRandom.uuid()
      const { detail } = publicError(error)
      const response = problemResponse(detail, requestId)
      writeLog(
        { logger },
        {
          time: new Date(start).toISOString(),
          requestId,
          route: 'unmatched',
          durationMs: systemClock.now() - start,
          status: response.status,
          code: detail.code,
        },
      )
      return response
    }
  },
  /** Runs the two daily cleanup jobs independently with their own transactions and reports. */
  scheduled: async (_event: unknown, env: Bindings): Promise<void> => {
    const db = workerDatabase(env.DATABASE)
    const deadline = AbortSignal.timeout(usageExpiryBudgetMs)
    await Promise.all([
      scheduledCleanup(db, systemClock.now()),
      requestDeadline.run(deadline, async () => {
        const counts = await expireUsage(db, systemClock, deadline)
        console.log({ event: 'usage_expiry', ...counts })
      }),
    ])
  },
}

/** Keeps the existing cleanup result separate from the usage expiry result. */
async function scheduledCleanup(db: Db, start: number): Promise<void> {
  let code: 'server_error' | 'unavailable' | undefined
  try {
    await cleanup(db, start)
  } catch (error) {
    code =
      publicError(error).detail.code === 'unavailable'
        ? 'unavailable'
        : 'server_error'
  }
  writeLog(
    { logger },
    {
      time: new Date(start).toISOString(),
      event: 'daily_cleanup',
      completed: code ? 0 : 1,
      route: 'cron:cleanup',
      durationMs: systemClock.now() - start,
      status: code === 'unavailable' ? 503 : code ? 500 : 200,
      code,
    },
  )
}
