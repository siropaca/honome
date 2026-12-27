import {
  configuredBackupStorage,
  verifyDailyBackup,
  writeBackup,
} from './operations/backup.ts'
import { failureStage } from './operations/failure.ts'

const mode = process.argv[2]
const event = mode === 'write' ? 'backup_uploaded' : 'backup_daily'
try {
  const now = Date.now()
  const store = configuredBackupStorage(process.env)
  if (mode === 'write' && process.env.BACKUP_DATABASE_URL) {
    console.log(
      JSON.stringify({
        event,
        ...(await writeBackup(process.env.BACKUP_DATABASE_URL, store, now)),
      }),
    )
  } else if (mode === 'check') {
    console.log(
      JSON.stringify({
        event,
        ...(await verifyDailyBackup(
          store,
          now,
          process.env.BACKUP_FIRST_COPY === 'yes',
        )),
      }),
    )
  } else throw new Error('Backup job configuration is missing')
} catch (error) {
  console.error(
    JSON.stringify({
      event,
      completed: 0,
      failed: 1,
      stage: failureStage(error, 'configuration'),
    }),
  )
  process.exitCode = 1
}
