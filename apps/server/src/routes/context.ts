import { headers } from '@honome/api'
import type { Context } from 'hono'
import type { ZodType } from 'zod'
import { type Access, authenticate } from '../auth/sessions.ts'
import type { ConfigReader } from '../config.ts'
import type { Deps, LogEntry } from '../deps.ts'
import { fail } from '../errors.ts'

export interface Metadata {
  ip?: string
  colo?: string
  deadline?: AbortSignal
  runWithDeadline?: <T>(
    signal: AbortSignal,
    work: () => Promise<T>,
  ) => Promise<T>
  extendForPhotoReread?: () => void
}

export type Environment = {
  Bindings: Metadata
  Variables: {
    log: LogEntry
  }
}

export type RequestContext = Context<Environment>

export interface Services {
  deps: Deps
  config: ConfigReader
}

/** Reads a bounded UTF-8 JSON body, including requests without a Content-Length header. */
export async function parseBody<Body>(
  c: RequestContext,
  schema: ZodType<Body>,
  limit = 1024 * 1024,
  checkText = true,
): Promise<Body> {
  const request = c.req.raw
  const length = request.headers.get('Content-Length')
  if (
    !request.body ||
    (length !== null && (!/^\d+$/.test(length) || Number(length) > limit))
  ) {
    fail('invalid_request')
  }
  const reader = request.body.getReader()
  let size = 0
  const decoder = new TextDecoder('utf-8', { fatal: true })
  let body = ''
  try {
    for (;;) {
      const { done, value } = await reader.read()
      if (done) break
      size += value.byteLength
      if (size > limit) fail('invalid_request')
      body += decoder.decode(value, { stream: true })
    }
    body += decoder.decode()
    const parsed: unknown = JSON.parse(body, (_key, value: unknown) => {
      // PostgreSQL JSON and text cannot represent these strings.
      if (
        checkText &&
        typeof value === 'string' &&
        (!value.isWellFormed() || value.includes('\0'))
      ) {
        fail('invalid_request')
      }
      return value
    })
    const result = schema.safeParse(parsed)
    if (!result.success) fail('invalid_request')
    return result.data
  } catch {
    void reader.cancel().catch(() => undefined)
    fail('invalid_request')
  } finally {
    reader.releaseLock()
  }
}

/** Authenticates the current session and allows its account ID in the log. */
export async function currentAccess(
  c: RequestContext,
  deps: Deps,
): Promise<Access> {
  const access = await authenticate(deps, c.req.header(headers.authorization))
  c.get('log').accountId = access.accountId
  return access
}
