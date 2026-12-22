import { createHash } from 'node:crypto'
import { readdir, readFile } from 'node:fs/promises'
import type { Db } from '../deps.ts'

const directory = new URL('../../migrations/', import.meta.url)

/** Reads ordered SQL files and checks them against the committed lock. */
export async function readMigrations(folder = directory) {
  const names = (await readdir(folder))
    .filter((name) => name.endsWith('.sql'))
    .sort()
  const migrations = await Promise.all(
    names.map(async (name) => {
      const match = /^(\d{4})_[a-z][a-z_0-9]*\.sql$/.exec(name)
      if (!match) throw new Error('Invalid migration filename')
      const bytes = await readFile(new URL(name, folder))
      return {
        version: match[1],
        sha256: createHash('sha256').update(bytes).digest('hex'),
        sql: bytes.toString('utf8'),
      }
    }),
  )
  const expected = migrations.map(({ version, sha256 }) => ({
    version,
    sha256,
  }))
  const lock: unknown = JSON.parse(
    await readFile(new URL('migrations.lock.json', folder), 'utf8'),
  )
  if (
    !migrations.length ||
    new Set(migrations.map(({ version }) => version)).size !==
      migrations.length ||
    JSON.stringify(lock) !== JSON.stringify(expected)
  ) {
    throw new Error('Migrations do not match migrations.lock.json')
  }
  return migrations
}

/** Applies only the missing suffix, atomically with its database ledger. */
export async function migrate(db: Db): Promise<void> {
  const pending = await readMigrations()
  await db.transaction(async (sql) => {
    // Serialize bootstrap too, before the ledger table exists.
    await sql.query('select pg_advisory_xact_lock(67260101)')
    await sql.query(`create table if not exists schema_migrations (
      version text primary key,
      sha256 text not null,
      applied_at timestamptz not null default now()
    )`)
    const applied = await sql.query<{ version: string; sha256: string }>(
      'select version, sha256 from schema_migrations order by version',
    )
    for (const [index, row] of applied.entries()) {
      const file = pending[index]
      if (!file || file.version !== row.version || file.sha256 !== row.sha256) {
        throw new Error('Database migration ledger differs from the SQL files')
      }
    }
    for (const file of pending.slice(applied.length)) {
      await sql.query(file.sql)
      await sql.query(
        'insert into schema_migrations (version, sha256) values ($1, $2)',
        [file.version, file.sha256],
      )
    }
  })
}
