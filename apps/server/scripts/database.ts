import pg from 'pg'
import { pgDb } from '../src/db/client.ts'
import type { Db } from '../src/deps.ts'

/** Opens a short-lived database pool without printing credentials or server details. */
export async function withDatabase<T>(
  connectionString: string,
  action: (db: Db) => Promise<T>,
): Promise<T> {
  const pool = new pg.Pool({
    connectionString,
    max: 1,
    connectionTimeoutMillis: 5_000,
  })
  pool.on('error', () => undefined)
  try {
    return await action(pgDb(pool))
  } finally {
    await pool.end()
  }
}

/** Runs the explicitly configured database command with redacted failure output. */
export async function databaseCommand(
  action: (db: Db) => Promise<void>,
  done: string,
): Promise<void> {
  const connectionString = process.env.DATABASE_URL
  if (!connectionString) {
    console.error('DATABASE_URL を指定してください。')
    process.exitCode = 1
    return
  }
  try {
    await withDatabase(connectionString, action)
    console.log(done)
  } catch {
    console.error('データベースの処理に失敗しました。')
    process.exitCode = 1
  }
}
