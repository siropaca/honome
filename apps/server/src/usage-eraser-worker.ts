import pg from 'pg'
import { pgDb } from './db/client.ts'
import { systemClock } from './deps.ts'
import { expireUsage, usageExpiryBudgetMs } from './usage/expiry.ts'

interface Bindings {
  DATABASE?: { connectionString: string }
}

export default {
  /** Runs the daily expiry with a restricted database login and numeric telemetry. */
  async scheduled(_event: unknown, env: Bindings): Promise<void> {
    let report = { deleted: 0, completed: 0, interrupted: 0, failedDb: 0 }
    const connectionString = env.DATABASE?.connectionString
    if (connectionString) {
      const signal = AbortSignal.timeout(usageExpiryBudgetMs)
      const pool = new pg.Pool({
        connectionString,
        max: 1,
        connectionTimeoutMillis: 3_000,
        query_timeout: 5_000,
      })
      pool.on('error', () => undefined)
      try {
        report = await expireUsage(pgDb(pool, signal), systemClock, signal)
      } finally {
        try {
          await pool.end()
        } catch {
          report.failedDb = 1
          report.completed = 0
        }
      }
    } else {
      report.failedDb = 1
    }
    console.log(JSON.stringify({ event: 'usage_expiry', ...report }))
  },
}
