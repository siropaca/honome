import type { Pool, PoolClient } from 'pg'
import { withinDeadline } from '../deadline.ts'
import type { Db, Sql } from '../deps.ts'
import { ApiError, publicError } from '../errors.ts'

/** Wraps node-postgres and discards interrupted connections, including uncertain commits. */
export function pgDb(pool: Pool, deadline?: AbortSignal): Db {
  return {
    query: (statement, parameters) =>
      withClient(pool, deadline, (sql) => sql.query(statement, parameters)),
    transaction: (work) =>
      withClient(pool, deadline, async (sql, usable, discard) => {
        await sql.query('BEGIN')
        try {
          const result = await work(sql)
          await sql.query('COMMIT')
          return result
        } catch (error) {
          if (usable()) {
            try {
              await sql.query('ROLLBACK')
            } catch {
              discard()
            }
          }
          throw error
        }
      }),
  }
}

/** Attaches the error listener within checkout and releases each client exactly once. */
async function withClient<T>(
  pool: Pool,
  deadline: AbortSignal | undefined,
  work: (sql: Sql, usable: () => boolean, discard: () => void) => Promise<T>,
): Promise<T> {
  let client: PoolClient | undefined
  let reusable = true
  const disconnected = new AbortController()
  const signal = deadline
    ? AbortSignal.any([deadline, disconnected.signal])
    : disconnected.signal
  const onError = () => disconnected.abort()
  const usable = () => reusable && !signal.aborted
  const discard = () => {
    reusable = false
  }

  try {
    return await withinDeadline(signal, async () => {
      const lease = await new Promise<PoolClient>((resolve, reject) => {
        pool.connect((error, acquired) => {
          if (error || !acquired) {
            reject(new ApiError({ code: 'unavailable' }))
            return
          }
          acquired.on('error', onError)
          if (signal.aborted) {
            acquired.release(true)
            acquired.off('error', onError)
            reject(new ApiError({ code: 'unavailable' }))
            return
          }
          client = acquired
          resolve(acquired)
        })
      })
      const sql: Sql = {
        query: async <Row extends object>(
          statement: string,
          parameters?: readonly unknown[],
        ) => {
          if (!usable()) throw new ApiError({ code: 'unavailable' })
          try {
            const result = await lease.query<Row>(
              statement,
              parameters && [...parameters],
            )
            return result.rows ?? []
          } catch (error) {
            const mapped = publicError(error)
            if (mapped.detail.code === 'unavailable') {
              discard()
              throw mapped
            }
            // Preserve constraint errors so sign-in can retry an identity race.
            throw error
          }
        },
      }
      return work(sql, usable, discard)
    })
  } finally {
    if (client) {
      client.release(!usable())
      client.off('error', onError)
    }
    // A callback resuming after the lease was returned cannot issue more SQL.
    discard()
  }
}
