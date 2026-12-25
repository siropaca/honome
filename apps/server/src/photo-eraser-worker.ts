import pg from 'pg'
import { pgDb } from './db/client.ts'
import { systemClock } from './deps.ts'
import {
  type ErasureBucket,
  erasePhotos,
  erasureBudgetMs,
  erasureProgress,
} from './records/photo-erasure.ts'

interface Bindings {
  DATABASE: { connectionString: string }
  PHOTOS: ErasureBucket
}

export default {
  /** Runs only as a scheduled job and emits a single record of aggregate counts. */
  async scheduled(_event: unknown, env: Bindings): Promise<void> {
    const deadline = AbortSignal.timeout(erasureBudgetMs)
    const pool = new pg.Pool({
      connectionString: env.DATABASE?.connectionString,
      max: 1,
      connectionTimeoutMillis: 3_000,
      query_timeout: 5_000,
    })
    pool.on('error', () => undefined)
    let counts = erasureProgress()
    try {
      if (!env.DATABASE?.connectionString) counts.failedDb++
      if (!env.PHOTOS) counts.failedR2++
      if (env.DATABASE?.connectionString && env.PHOTOS)
        counts = await erasePhotos(
          pgDb(pool, deadline),
          env.PHOTOS,
          systemClock,
          deadline,
        )
    } finally {
      try {
        await pool.end()
      } catch {
        counts.completed = 0
        counts.failedDb++
      }
      console.log(JSON.stringify({ event: 'photo_erasure', ...counts }))
    }
  },
}
