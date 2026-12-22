import type { Pool, PoolClient } from 'pg'
import type { Db, Sql } from '../deps.ts'
import { ApiError, publicError } from '../errors.ts'

/** Wraps node-postgres without leaking driver types into handlers. */
export function pgDb(pool: Pool): Db {
  return {
    query: async (statement, parameters) => {
      const client = await connect(pool)
      try {
        return await executor(client).query(statement, parameters)
      } finally {
        client.release()
      }
    },
    transaction: async (work) => {
      const client = await connect(pool)
      let discard = false
      try {
        await client.query('BEGIN')
        const result = await work(executor(client))
        await client.query('COMMIT')
        return result
      } catch (error) {
        try {
          await client.query('ROLLBACK')
        } catch {
          discard = true
        }
        throw error
      } finally {
        client.release(discard)
      }
    },
  }
}

/** Keeps connection errors, including the driver's untyped timeout, out of responses. */
async function connect(pool: Pool): Promise<PoolClient> {
  try {
    return await pool.connect()
  } catch {
    throw new ApiError({ code: 'unavailable' })
  }
}

/** Preserves constraint errors for the caller's transaction retry. */
function executor(connection: PoolClient): Sql {
  return {
    query: async <Row extends object>(
      statement: string,
      parameters?: readonly unknown[],
    ) => {
      try {
        const result = await connection.query<Row>(
          statement,
          parameters && [...parameters],
        )
        return result.rows ?? []
      } catch (error) {
        const mapped = publicError(error)
        if (mapped.detail.code === 'unavailable') throw mapped
        // pg's client-side query timeout has no SQLSTATE.
        if (error instanceof Error && error.message === 'Query read timeout') {
          throw new ApiError({ code: 'unavailable' })
        }
        throw error
      }
    },
  }
}
