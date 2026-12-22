import {
  diagnosticLimits,
  diagnosticReport,
  diagnosticReportsEnvelope,
  routes,
} from '@honome/api'
import type { Hono } from 'hono'
import { sha256Hex, timeId } from '../auth/tokens.ts'
import { fail } from '../errors.ts'
import {
  currentAccess,
  type Environment,
  parseBody,
  type Services,
} from './context.ts'

/** Sorts object keys recursively, retaining the order of stack frames. */
function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`
  if (value !== null && typeof value === 'object') {
    return `{${Object.entries(value)
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
      .map(([key, child]) => `${JSON.stringify(key)}:${canonicalJson(child)}`)
      .join(',')}}`
  }
  return JSON.stringify(value)
}

/** Accepts bounded crash data, using canonical payloads for account-scoped deduplication. */
export function addDiagnostics(
  app: Hono<Environment>,
  { deps }: Services,
): void {
  const route = routes['diagnostics-reports']
  app.post(route.path, async (c) => {
    const { accountId } = await currentAccess(c, deps)
    if (!(await deps.rateLimiter.allow('diagnostics', accountId)))
      fail('rate_limited')
    const { reports } = await parseBody(
      c,
      diagnosticReportsEnvelope,
      diagnosticLimits.bytesPerRequest,
      false,
    )
    const rejected: string[] = []
    const valid = reports.flatMap((item) => {
      const parsed = diagnosticReport.safeParse(item)
      if (parsed.success) return [parsed.data]
      rejected.push(item.reportId)
      return []
    })
    if (!valid.length) return c.json({ accepted: [], duplicate: [], rejected })

    const payloads = await Promise.all(
      valid.map(async ({ reportId, ...report }) => {
        const payload = canonicalJson(report)
        return { reportId, report, payload, hash: await sha256Hex(payload) }
      }),
    )

    const result = await deps.db.transaction(async (sql) => {
      const accepted: string[] = []
      const duplicate: string[] = []
      const now = deps.clock.now()
      // Consistent hash order avoids deadlocks with another batch for the same account.
      for (const { reportId, report, payload, hash } of payloads.sort((a, b) =>
        a.hash.localeCompare(b.hash),
      )) {
        const [inserted] = await sql.query(
          `insert into diagnostic_reports
             (id, account_id, report_hash, kind, app_version, app_build, os_version,
              device_model, occurred_at, payload, received_at)
           values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
           on conflict (account_id, report_hash) do nothing returning id`,
          [
            timeId(now, deps.random),
            accountId,
            hash,
            report.kind,
            report.appVersion,
            report.appBuild,
            report.osVersion,
            report.deviceModel,
            report.occurredAt,
            payload,
            new Date(now),
          ],
        )
        const destination = inserted ? accepted : duplicate
        destination.push(reportId)
      }
      return { accepted, duplicate, rejected }
    })
    return c.json(result)
  })
}
