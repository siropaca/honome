import { routes } from '@honome/api'
import type { Deps, LogEntry } from './deps.ts'

/** Accepts an IPv4 or IPv6 literal from trusted request metadata. */
export function clientIp(value: string | null | undefined): string | undefined {
  if (!value || value.length > 45) return undefined
  if (/^(\d{1,3}\.){3}\d{1,3}$/.test(value)) {
    return value.split('.').every((part) => Number(part) <= 255)
      ? value
      : undefined
  }
  if (!value.includes(':') || !/^[0-9a-f:.]+$/i.test(value)) return undefined
  try {
    return new URL(`http://[${value}]`).hostname.slice(1, -1)
  } catch {
    return undefined
  }
}

const recordPaths = /^\/v1\/(?:records|photos|usage)\//

/** Identifies routes where account and client-chosen correlation IDs are private. */
export function isPrivateRecordPath(path: string): boolean {
  return recordPaths.test(path)
}

const rejectionPaths = new Set<string>([
  routes['records-commit'].path,
  routes['photos-prepare'].path,
  routes['photos-content'].path,
])

/** Emits only allowlisted metadata and prevents a log sink failure from changing the response. */
export function writeLog(deps: Pick<Deps, 'logger'>, entry: LogEntry): void {
  try {
    if (
      rejectionPaths.has(entry.route) &&
      entry.status >= 400 &&
      entry.status < 500 &&
      entry.status !== 412 &&
      entry.code
    ) {
      deps.logger({
        event: 'record_rejection',
        requestId: entry.requestId,
        build: entry.build,
        channel: entry.channel,
        time: entry.time,
        route: entry.route,
        status: entry.status,
        durationMs: entry.durationMs,
        code: entry.code,
      })
      return
    }
    deps.logger({
      event: entry.event,
      completed: entry.completed,
      time: entry.time,
      requestId: entry.requestId,
      route: entry.route,
      method: entry.method,
      status: entry.status,
      durationMs: entry.durationMs,
      code: entry.code,
      accountId: isPrivateRecordPath(entry.route) ? undefined : entry.accountId,
      platform: entry.platform,
      build: entry.build,
      channel: entry.channel,
      colo: entry.colo,
      ip: entry.ip,
    })
  } catch {
    // Logging must never cause a retry of committed work.
  }
}
