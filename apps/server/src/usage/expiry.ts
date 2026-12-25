import type { Clock, Db } from '../deps.ts'

const batchSize = 500
export const usageExpiryBudgetMs = 10 * 60_000

/** Removes expired usage in separately committed batches under a dedicated lock. */
export async function expireUsage(
  db: Db,
  clock: Pick<Clock, 'now'>,
  signal?: AbortSignal,
) {
  const start = clock.now()
  const until = start + usageExpiryBudgetMs
  const report = { deleted: 0, completed: 0, interrupted: 0, failedDb: 0 }
  try {
    while (clock.now() < until && !signal?.aborted) {
      const count = await db.transaction(async (sql) => {
        const [{ held }] = await sql.query<{ held: boolean }>(
          'select pg_try_advisory_xact_lock(67260113) as held',
        )
        if (!held) return null
        const [{ deleted }] = await sql.query<{ deleted: number }>(
          `with removed as (
            delete from usage_events where (account_id, event_id) in (
              select account_id, event_id from usage_events where expires_at <= $1
              order by expires_at, account_id, event_id limit $2
            ) returning 1
          ) select count(*)::int as deleted from removed`,
          [new Date(start), batchSize],
        )
        return deleted
      })
      if (count === null) break
      report.deleted += count
      if (count < batchSize) {
        report.completed = 1
        return report
      }
    }
    report.interrupted = 1
  } catch {
    if (signal?.aborted) report.interrupted = 1
    else report.failedDb = 1
  }
  return report
}
