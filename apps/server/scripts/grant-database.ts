import { readFile } from 'node:fs/promises'
import { databaseCommand } from './database.ts'

await databaseCommand(async (db) => {
  const grants = await readFile(
    new URL('../../../infra/db/grants.sql', import.meta.url),
    'utf8',
  )
  await db.transaction(async (sql) => {
    await sql.query(grants)
  })
}, '表の権限を確認しました。')
