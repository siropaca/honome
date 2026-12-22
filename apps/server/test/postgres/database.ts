import assert from 'node:assert/strict'
import pg from 'pg'
import { registerDocuments } from '../../src/consent/bundles.ts'
import { pgDb } from '../../src/db/client.ts'
import { migrate } from '../../src/db/migrate.ts'

/** Gives a Postgres test file a dedicated schema in the disposable test database. */
export function postgresTestDatabase() {
  const target = process.env.HONOME_TEST_DATABASE_URL
  assert.ok(
    target,
    'Set HONOME_TEST_DATABASE_URL to the isolated test Postgres',
  )
  const schema = `honome_test_${crypto.randomUUID().replaceAll('-', '')}`
  const url = new URL(target)
  url.searchParams.set('options', `-c search_path=${schema}`)
  const pool = new pg.Pool({ connectionString: url.href, max: 1 })
  pool.on('error', () => undefined)
  const db = pgDb(pool)
  return {
    db,
    connectionString: url.href,
    start: async () => {
      await pool.query(`create schema ${schema}`)
      await migrate(db)
      await registerDocuments(db)
    },
    close: async () => {
      try {
        await pool.query(`drop schema if exists ${schema} cascade`)
      } finally {
        await pool.end()
      }
    },
  }
}
