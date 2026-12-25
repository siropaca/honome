import { readFile } from 'node:fs/promises'
import { registerDocuments } from '../src/consent/bundles.ts'
import { migrate } from '../src/db/migrate.ts'
import type { Db } from '../src/deps.ts'

/** Applies the canonical table grants as their owner. */
export async function grantTables(db: Db): Promise<void> {
  const grants = await readFile(
    new URL('../../../infra/db/grants.sql', import.meta.url),
    'utf8',
  )
  await db.transaction(async (sql) => {
    await sql.query(grants)
  })
}

export const databaseSteps = [
  {
    stage: 'DB のマイグレーション',
    script: 'scripts/migrate.ts',
    run: migrate,
  },
  {
    stage: 'DB の表への権限付与',
    script: 'scripts/grant-database.ts',
    run: grantTables,
  },
  {
    stage: '同意文書の登録',
    script: 'scripts/register-documents.ts',
    run: registerDocuments,
  },
] as const
