import pg from 'pg'
import { pgDb } from '../src/db/client.ts'
import type { Db } from '../src/deps.ts'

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
  const pool = new pg.Pool({
    connectionString,
    max: 1,
    connectionTimeoutMillis: 5_000,
  })
  pool.on('error', () => undefined)
  try {
    await action(pgDb(pool))
    console.log(done)
  } catch {
    console.error('データベースの処理に失敗しました。')
    process.exitCode = 1
  } finally {
    await pool.end()
  }
}
