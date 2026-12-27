import {
  configuredBackupStorage,
  verifyWeeklyBackup,
} from './operations/backup.ts'
import { disposablePostgres } from './operations/disposable-postgres.ts'
import { atStage, failureStage } from './operations/failure.ts'

const event = 'backup_weekly'
try {
  const now = Date.now()
  const store = configuredBackupStorage(process.env)
  const counts = await atStage('postgres', () =>
    disposablePostgres((databases) =>
      verifyWeeklyBackup(
        store,
        now,
        databases,
        process.env.BACKUP_FIRST_WEEK === 'yes',
      ),
    ),
  )
  console.log(JSON.stringify({ event, completed: 1, ...counts }))
} catch (error) {
  console.error(
    JSON.stringify({
      event,
      completed: 0,
      failed: 1,
      signal: 'backup_weekly_failed',
      count: 1,
      code: '',
      stage: failureStage(error, 'configuration'),
    }),
  )
  process.exitCode = 1
}
