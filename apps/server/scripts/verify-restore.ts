import { withDatabase } from './database.ts'
import { validateRestoreTargets } from './db-restore.ts'
import { atStage, failureStage } from './operations/failure.ts'
import { verifiedNodeConnection } from './operations/postgres-tools.ts'
import { verifySnapshot } from './operations/restore-checks.ts'

try {
  const { RESTORE_DATABASE_URL: target, RESTORE_PRODUCTION_URL: production } =
    process.env
  if (!target || !production || process.env.RESTORE_CONFIRM_ISOLATED !== 'yes')
    throw new Error('Isolated destination required')
  await atStage('configuration', () =>
    validateRestoreTargets({ admin: target, target, production }),
  )
  const counts = await withDatabase(
    verifiedNodeConnection(target),
    async (db) => {
      await atStage('connect', () => db.query('select 1'))
      return atStage('verify', () =>
        db.transaction(async (sql) => {
          await sql.query('set local role migrator')
          return verifySnapshot(sql, true)
        }),
      )
    },
  )
  console.log(JSON.stringify({ event: 'verify_restore', ...counts }))
} catch (error) {
  console.error(
    JSON.stringify({
      event: 'verify_restore',
      failed: 1,
      stage: failureStage(error, 'configuration'),
    }),
  )
  process.exitCode = 1
}
